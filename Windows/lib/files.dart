import 'dart:io';
import 'dart:typed_data';

import 'package:exif/exif.dart';
import 'package:path/path.dart' as p;

/// 서버(Backend/functions/src/api.js)가 받는 형식만 담는다. 여기 없는 확장자는 올리지 않는다.
const _types = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp',
  'bmp': 'image/bmp', 'tif': 'image/tiff', 'tiff': 'image/tiff', 'heic': 'image/heic', 'heif': 'image/heif',
  'psd': 'image/vnd.adobe.photoshop', 'dng': 'image/x-adobe-dng', 'cr2': 'image/x-canon-cr2', 'cr3': 'image/x-canon-cr3',
  'nef': 'image/x-nikon-nef', 'arw': 'image/x-sony-arw', 'raf': 'image/x-fuji-raf', 'orf': 'image/x-olympus-orf',
  'rw2': 'image/x-panasonic-rw2',
  'mp4': 'video/mp4', 'mov': 'video/quicktime', 'm4v': 'video/x-m4v', 'avi': 'video/x-msvideo', 'mkv': 'video/x-matroska',
  'wmv': 'video/x-ms-wmv', 'webm': 'video/webm', 'mts': 'video/mp2t', 'm2ts': 'video/mp2t', '3gp': 'video/3gpp',
  'mpg': 'video/mpeg', 'mpeg': 'video/mpeg',
  'pdf': 'application/pdf', 'txt': 'text/plain', 'zip': 'application/zip',
  'hwp': 'application/x-hwp', 'hwpx': 'application/vnd.hancom.hwpx',
  'doc': 'application/msword', 'xls': 'application/vnd.ms-excel', 'ppt': 'application/vnd.ms-powerpoint',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

String _extension(String path) => p.extension(path).replaceFirst('.', '').toLowerCase();
bool isSupported(String path) => _types.containsKey(_extension(path));
String contentTypeOf(String path) => _types[_extension(path)] ?? 'application/octet-stream';

/// 고르거나 끌어온 파일·폴더를 풀어 실제로 올릴 것만 모은 결과
class FileSelection {
  final List<File> files = [];
  int skipped = 0;
  int? year;

  static Future<FileSelection> collect(List<String> paths) async {
    final result = FileSelection();
    final seen = <String>{};
    Future<void> add(File file) async {
      final name = p.basename(file.path);
      // 숨김 파일과 Windows·macOS·Office가 만든 부속 파일은 세지 않는다.
      if (name.startsWith('.') || name.startsWith('~\$') || const ['thumbs.db', 'desktop.ini'].contains(name.toLowerCase())) return;
      if (!seen.add(p.canonicalize(file.path))) return;
      if (isSupported(file.path) && await file.length() > 0) {
        result.files.add(file);
      } else {
        result.skipped++;
      }
    }

    Future<void> walk(Directory folder) async {
      try {
        await for (final item in folder.list(followLinks: false)) {
          if (item is File) await add(item);
          if (item is Directory && !p.basename(item.path).startsWith('.')) await walk(item);
        }
      } on FileSystemException {
        result.skipped++; // 읽을 권한이 없는 폴더
      }
    }

    for (final path in paths) {
      switch (await FileSystemEntity.type(path)) {
        case FileSystemEntityType.directory: await walk(Directory(path));
        case FileSystemEntityType.file: await add(File(path));
        default: result.skipped++;
      }
    }
    result.files.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));

    // 가장 먼저 찍은 사진의 연도. 시계가 초기화된 카메라의 날짜는 믿지 않는다.
    for (final file in result.files) {
      final year = (await takenDate(file))?.year;
      if (year != null && year > 2000 && year < (result.year ?? 9999)) result.year = year;
    }
    return result;
  }
}

/// 사진·영상 파일 안에 적힌 촬영 시각. 문서이거나 기록이 없으면 null.
Future<DateTime?> takenDate(File file) async {
  final type = contentTypeOf(file.path);
  try {
    if (type.startsWith('image/')) {
      final text = (await readExifFromFile(file, details: false))['EXIF DateTimeOriginal']?.printable;
      final m = RegExp(r'^(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)').firstMatch(text ?? '');
      if (m == null) return null;
      final n = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
      return n[0] == 0 ? null : DateTime(n[0], n[1], n[2], n[3], n[4], n[5]);
    }
    if (const ['video/mp4', 'video/quicktime', 'video/x-m4v'].contains(type)) return await _movieDate(file);
  } catch (_) {
    // 깨진 정보가 있어도 업로드는 막지 않는다.
  }
  return null;
}

/// MP4·MOV의 moov/mvhd에 적힌 만든 시각 (1904년부터 센 초)
Future<DateTime?> _movieDate(File file) async {
  final raf = await file.open();
  try {
    var offset = 0, end = await raf.length();
    while (offset + 8 <= end) {
      await raf.setPosition(offset);
      final head = ByteData.sublistView(await raf.read(16));
      if (head.lengthInBytes < 8) return null;
      var size = head.getUint32(0), header = 8;
      final name = String.fromCharCodes(head.buffer.asUint8List(4, 4));
      if (size == 1 && head.lengthInBytes == 16) {
        size = head.getUint64(8);
        header = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < header) return null;
      if (name == 'moov') {
        end = offset + size;
        offset += header;
      } else if (name == 'mvhd') {
        await raf.setPosition(offset + header);
        final body = ByteData.sublistView(await raf.read(12));
        final seconds = body.getUint8(0) == 1 ? body.getUint64(4) : body.getUint32(4);
        return seconds == 0 ? null : DateTime.utc(1904).add(Duration(seconds: seconds)).toLocal();
      } else {
        offset += size;
      }
    }
    return null;
  } finally {
    await raf.close();
  }
}

/// 드라이브의 이름을 Windows에서 쓸 수 있는 파일 이름으로 바꾼다. 다른 폴더로 빠져나갈 수도 없다.
String safeFileName(String name) {
  var safe = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '-').replaceAll(RegExp(r'[. ]+$'), '').trim();
  if (safe.isEmpty) safe = '이름 없음';
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false).hasMatch(safe)) safe = '_$safe';
  return safe;
}

/// 덮어쓰지 않도록 빈 이름을 찾는다.
Future<String> freePath(Directory folder, String name) async {
  final base = p.basenameWithoutExtension(name), ext = p.extension(name);
  var path = p.join(folder.path, name);
  for (var i = 2; await FileSystemEntity.type(path) != FileSystemEntityType.notFound; i++) {
    path = p.join(folder.path, '$base ($i)$ext');
  }
  return path;
}
