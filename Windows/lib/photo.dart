import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'files.dart';
import 'native.dart';

/// 앱이 직접 그리는 형식. 나머지는 Windows 탐색기 미리보기를 빌려 쓴다.
const _drawable = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};
const _shellOnly = {'heic', 'heif', 'tif', 'tiff'};
const _raw = {'dng', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'};

String _ext(String path) => p.extension(path).replaceFirst('.', '').toLowerCase();

/// 같은 파일이면 같은 값. Windows는 대소문자를 가리지 않는다.
String photoId(String path) {
  final normal = p.normalize(path);
  return Platform.isWindows ? normal.toLowerCase() : normal;
}

/// 바로 가기·연결 폴더를 풀어낸 실제 위치. 연결이 끊긴 폴더면 적힌 그대로.
String realPath(String path) {
  try {
    return photoId(Directory(path).resolveSymbolicLinksSync());
  } on FileSystemException {
    return photoId(path);
  }
}

class Photo {
  Photo({required this.path, required this.size, required this.modified, required this.taken, this.cloudOnly = false, this.raw});
  final String path;
  final int size;
  final DateTime modified, taken;

  /// OneDrive에만 있고 이 PC에는 내려받지 않은 사진. 읽으면 내려받기가 시작되므로 분석하지 않는다.
  final bool cloudOnly;

  /// 카메라가 함께 만든 같은 이름의 RAW 파일. 사진 한 장으로 다룬다.
  final String? raw;

  late final String id = photoId(path);
  String get name => p.basename(path);
  bool get isDrawable => _drawable.contains(_ext(path));
  List<File> get files => [File(path), if (raw != null) File(raw!)];
}

class ScanResult {
  ScanResult(this.photos, this.missing, this.unread, this.taken);
  final List<Photo> photos;

  /// 연결이 끊긴 폴더와, 권한 등으로 읽지 못한 안쪽 폴더
  final List<String> missing, unread;

  /// 다음에 빨리 읽도록 적어 두는 촬영일: id → [크기, 고친 시각, 촬영 시각]
  final Map<String, List<int>> taken;
}

/// 폴더의 사진을 최신순으로 읽는다. 화면이 멈추지 않게 따로 돌린다.
Future<ScanResult> scanPhotos(List<String> folders, Map<String, List<int>> known, void Function(int) onProgress) async {
  final port = ReceivePort();
  port.listen((count) => onProgress(count as int));
  try {
    return await Isolate.run(_scanJob(folders, known, port.sendPort));
  } finally {
    port.close();
  }
}

/// 넘길 것만 담은 함수를 따로 만든다. 위에서 바로 만들면 onProgress가 붙잡은 화면 상태까지 딸려 간다.
Future<ScanResult> Function() _scanJob(List<String> folders, Map<String, List<int>> known, SendPort progress) =>
    () => _scan(folders, known, progress);

Future<ScanResult> _scan(List<String> folders, Map<String, List<int>> known, SendPort progress) async {
  final attributes = fileAttributes();
  final found = <String, File>{}, missing = <String>[], unread = <String>[], roots = <String>[];

  Future<void> walk(Directory folder) async {
    try {
      await for (final item in folder.list(followLinks: false)) {
        final name = p.basename(item.path);
        if (name.startsWith('.') || name.startsWith(r'$')) continue;
        // OneDrive 파일도 Link로 나올 수 있다. 진짜 바로 가기만 건너뛴다.
        final link = item is Link ? cloudLink(item.path) : null;
        if (item is Link && link == null) continue;
        if (item is Directory || (link?.folder ?? false)) {
          if (!attributes(item.path).hidden) await walk(Directory(item.path));
        } else {
          final ext = _ext(name);
          if (_drawable.contains(ext) || _shellOnly.contains(ext) || _raw.contains(ext)) found[photoId(item.path)] = File(item.path);
        }
      }
    } on FileSystemException {
      unread.add(folder.path); // 읽을 권한이 없는 폴더는 건너뛴다
    }
  }

  for (final path in folders) {
    final folder = Directory(path);
    if (!await folder.exists()) {
      missing.add(path);
      continue;
    }
    // 같은 폴더가 두 경로로 들어 있으면 한 번만 읽는다. 같은 파일을 닮은 사진으로 묶으면 원본을 버리게 된다.
    final real = realPath(path);
    if (roots.any((root) => p.equals(root, real) || p.isWithin(root, real))) continue;
    roots.add(real);
    await walk(folder);
  }

  // 같은 이름의 JPG·HEIC가 있는 RAW는 그 사진에 붙인다.
  final companions = <String, String>{}, byName = {for (final id in found.keys) id.toLowerCase(): id};
  for (final entry in found.entries.toList()) {
    if (!_raw.contains(_ext(entry.key))) continue;
    final stem = p.withoutExtension(entry.key).toLowerCase();
    final main = [for (final e in ['jpg', 'jpeg', 'heic', 'heif']) ?byName['$stem.$e']].firstOrNull;
    if (main == null || companions.containsKey(main)) continue;
    companions[main] = entry.value.path;
    found.remove(entry.key);
  }

  final photos = <Photo>[], taken = <String, List<int>>{};
  for (final MapEntry(key: id, value: file) in found.entries) {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size == 0) continue;
    final flags = attributes(file.path);
    if (flags.hidden) continue;
    final stamp = stat.modified.millisecondsSinceEpoch, before = known[id];
    final int at;
    if (before != null && before.length == 3 && before[0] == stat.size && before[1] == stamp) {
      at = before[2];
    } else {
      final date = flags.cloudOnly ? null : await takenDate(file);
      at = (date != null && date.year > 1990 ? date : stat.modified).millisecondsSinceEpoch;
    }
    if (!flags.cloudOnly) taken[id] = [stat.size, stamp, at];
    final raw = companions[id];
    photos.add(Photo(
      path: file.path, size: stat.size + (raw == null ? 0 : (await File(raw).stat()).size), modified: stat.modified,
      taken: DateTime.fromMillisecondsSinceEpoch(at), cloudOnly: flags.cloudOnly, raw: raw,
    ));
    if (photos.length % 100 == 0) progress.send(photos.length);
  }
  photos.sort((a, b) {
    final order = b.taken.compareTo(a.taken);
    return order != 0 ? order : a.id.compareTo(b.id);
  });
  return ScanResult(photos, missing, unread, taken);
}

/// 원본 비율 그대로, 짧은 쪽이 side(채우기) 또는 긴 쪽이 side(맞추기)가 되게 줄여 읽는다.
Future<ui.Codec> openPhoto(Photo photo, int side, {bool cover = false, void Function(int, int)? onSize}) async {
  // 아직 내려받지 않은 OneDrive 사진은 작은 그림만 필요할 때 탐색기 미리보기를 쓴다.
  if (!photo.isDrawable || photo.cloudOnly && cover) {
    final pixels = await Native.instance.thumbnail(photo.path, side);
    if (pixels == null) throw const FormatException('미리보기 없음');
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels.bgra);
    final descriptor = ui.ImageDescriptor.raw(buffer, width: pixels.width, height: pixels.height, pixelFormat: ui.PixelFormat.bgra8888);
    return descriptor.instantiateCodec();
  }
  final buffer = await ui.ImmutableBuffer.fromFilePath(photo.path);
  return ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
    onSize?.call(w, h);
    final scale = side / (cover == (w < h) ? w : h);
    return scale >= 1 ? ui.TargetImageSize(width: w, height: h) : ui.TargetImageSize(width: (w * scale).ceil(), height: (h * scale).ceil());
  });
}

@immutable
class PhotoImage extends ImageProvider<PhotoImage> {
  const PhotoImage(this.photo, this.side, {this.cover = false});
  final Photo photo;
  final int side;
  final bool cover;

  @override
  Future<PhotoImage> obtainKey(ImageConfiguration configuration) => Future.value(this);

  @override
  ImageStreamCompleter loadImage(PhotoImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: openPhoto(photo, side, cover: cover), scale: 1, debugLabel: photo.name);

  @override
  bool operator ==(Object other) =>
      other is PhotoImage && other.photo.id == photo.id && other.photo.modified == photo.modified && other.side == side && other.cover == cover;
  @override
  int get hashCode => Object.hash(photo.id, photo.modified, side, cover);
}
