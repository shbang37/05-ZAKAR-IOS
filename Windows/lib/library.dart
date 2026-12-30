import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'native.dart';
import 'photo.dart';
import 'similarity.dart';
import 'undo.dart';

class Album {
  Album(this.id, this.name, this.photoIds);
  final int id;
  String name;
  final Set<String> photoIds;
}

class EmptyResult {
  int recycled = 0, noRecycleBin = 0, cloudOnly = 0, changed = 0, failed = 0;
  int get kept => noRecycleBin + cloudOnly + changed + failed;
}

/// 사용자가 고른 폴더의 사진과 정리 상태.
/// 즐겨찾기·앨범·휴지통은 이 PC의 기록일 뿐이고, 파일은 휴지통을 비울 때만 건드린다.
class Library extends ChangeNotifier {
  Library({Directory? store}) : _store = store ?? _defaultStore();

  static Directory _defaultStore() =>
      Directory(p.join(Platform.environment['APPDATA'] ?? Directory.systemTemp.path, 'ZAKAR'));

  final Directory _store;
  final undo = UndoStack();

  List<String> folders = [], missingFolders = [];
  List<Photo> photos = [];
  Map<String, int> _index = {};
  Set<String> favorites = {};
  List<Album> albums = [];

  /// 휴지통에 넣은 순서대로: id → [크기, 고친 시각]. 같은 이름의 다른 파일을 지우지 않기 위해 함께 적는다.
  Map<String, List<int>> _trash = {};
  List<List<Photo>> groups = [];
  List<String> _unread = [];
  bool guideShown = false, isLoaded = false, loadFailed = false, isScanning = false, isAnalyzing = false;
  int scannedCount = 0;
  DateTime scannedAt = DateTime(0);
  bool _isEmptying = false;

  /// 저장하지 못했을 때 화면에 알릴 말
  void Function(String)? onProblem;

  List<Map<String, num>> _kept = [];
  final _features = <String, (DateTime, Features?)>{};
  int _generation = 0;

  Photo? photo(String? id) => _index[id] == null ? null : photos[_index[id]!];
  int indexOf(String? id) => _index[id] ?? -1;
  bool isTrashed(String id) => _trash.containsKey(id);
  bool isFavorite(String id) => favorites.contains(id);
  List<Photo> get trash => [for (final id in _trash.keys) ?photo(id)];
  int get trashCount => _trash.keys.where(_index.containsKey).length;
  List<Photo> get favoritePhotos => [for (final photo in photos) if (favorites.contains(photo.id)) photo];
  List<Photo> albumPhotos(Album album) => [for (final photo in photos) if (album.photoIds.contains(photo.id)) photo];
  int albumCount(Album album) => album.photoIds.where(_index.containsKey).length;
  int get cloudOnlyCount => photos.where((photo) => photo.cloudOnly).length;
  Features? features(String id) => _features[id]?.$2;

  // ── 저장 ─────────────────────────────────────────

  File get _file => File(p.join(_store.path, 'library.json'));
  File get _dates => File(p.join(_store.path, 'dates.json'));

  Future<void> load() async {
    if (isLoaded) return;
    String? text;
    // 백신·백업이 잠깐 잡고 있을 수 있다. 끝내 못 읽으면 저장도 하지 않아 원래 기록을 지킨다.
    for (var i = 0; ; i++) {
      try {
        text = await _file.exists() ? await _file.readAsString() : null;
        break;
      } on FileSystemException {
        if (i == 5) return _failLoad();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      } on FormatException {
        text = ''; // 글자가 깨진 기록
        break;
      }
    }
    try {
      if (text != null) {
        final json = jsonDecode(text) as Map<String, dynamic>;
        folders = [...json['folders'] as List];
        favorites = {...json['favorites'] as List};
        albums = [for (final a in json['albums'] as List) Album(a['id'], a['name'], {...a['photos'] as List})];
        _trash = {for (final e in (json['trash'] as Map<String, dynamic>).entries) e.key: [...e.value as List]};
        _kept = [for (final k in json['kept'] as List) {...(k as Map).cast<String, num>()}];
        guideShown = json['guideShown'] as bool;
      }
    } catch (_) {
      // 깨진 기록은 버리지 않고 옆에 남겨 둔 채 새로 시작한다. 사진 파일은 그대로다.
      try {
        await _file.rename('${_file.path}.broken-${DateTime.now().millisecondsSinceEpoch}');
      } on FileSystemException {
        return _failLoad();
      }
      folders = [];
      favorites = {};
      albums = [];
      _trash = {};
      _kept = [];
      onProblem?.call('정리 기록을 읽지 못해 새로 시작합니다. 사진 파일은 그대로 있습니다.');
    }
    isLoaded = true;
    loadFailed = false;
    notifyListeners();
    if (folders.isNotEmpty) await scan();
  }

  void _failLoad() {
    loadFailed = true;
    notifyListeners();
  }

  Future<void>? _writing;
  bool _dirty = false;

  /// 화면은 바로 바꾸고 파일은 뒤에서 쓴다. 쓰는 동안 바뀐 것은 모아서 한 번에 쓴다.
  void _save() {
    notifyListeners();
    if (!isLoaded) return; // 읽기 전의 빈 상태로 덮어쓰지 않는다
    _dirty = true;
    _writing ??= _write().whenComplete(() => _writing = null);
  }

  /// 저장이 끝나기를 기다린다. 앱을 끄거나 파일을 지우기 전에 부른다.
  Future<void> flush() async {
    while (_writing != null) {
      await _writing;
    }
  }

  Future<void> _write() async {
    await Future<void>.value(); // 이어지는 변경을 한 번에 모은다
    for (var tries = 0; _dirty;) {
      _dirty = false;
      final text = jsonEncode({
        'folders': folders, 'favorites': [...favorites],
        'albums': [for (final a in albums) {'id': a.id, 'name': a.name, 'photos': [...a.photoIds]}],
        'trash': _trash, 'kept': _kept, 'guideShown': guideShown,
      });
      try {
        await _store.create(recursive: true);
        // 쓰다가 꺼져도 예전 기록이 남도록 새 파일을 다 쓴 뒤 바꾼다.
        final next = await File('${_file.path}.new').writeAsString(text, flush: true);
        await next.rename(_file.path);
        tries = 0;
      } on FileSystemException {
        if (++tries == 5) return onProblem?.call('정리한 내용을 저장하지 못했습니다. 디스크 공간을 확인해 주세요.');
        _dirty = true;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }

  void markGuideShown() {
    guideShown = true;
    _save();
  }

  // ── 폴더 ─────────────────────────────────────────

  /// 더하지 못하면 이유를 돌려준다.
  String? addFolder(String path) {
    if (!isLoaded) return '정리 기록을 읽는 중입니다. 잠시 뒤 다시 해 주세요.';
    final id = realPath(path); // 바로 가기로 이어진 같은 폴더를 두 번 넣지 않게
    bool contains(String outer, String inner) => p.equals(outer, inner) || p.isWithin(outer, inner);
    for (final name in const ['SystemRoot', 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramData']) {
      final system = Platform.environment[name];
      if (system != null && (contains(system, path) || contains(path, system))) {
        return 'Windows가 쓰는 파일이 섞인 곳입니다. 사진이 든 폴더를 골라 주세요.';
      }
    }
    if (folders.any((f) => contains(realPath(f), id))) return '이미 들어 있는 폴더입니다.';
    folders = [for (final f in folders) if (!contains(id, realPath(f))) f, path];
    _save();
    unawaited(scan());
    return null;
  }

  void removeFolder(String path) {
    folders = [...folders]..remove(path);
    _save();
    unawaited(scan());
  }

  Future<void> scan() async {
    if (!isLoaded || _isEmptying) return; // 비우기가 끝나면 다시 읽는다
    final generation = ++_generation;
    isScanning = true;
    scannedCount = 0;
    notifyListeners();
    var known = <String, List<int>>{};
    try {
      if (await _dates.exists()) {
        known = {for (final e in (jsonDecode(await _dates.readAsString()) as Map<String, dynamic>).entries) e.key: [...e.value as List]};
      }
    } catch (_) {
      // 다시 읽으면 되는 기록이다
    }
    final ScanResult result;
    try {
      result = await scanPhotos(folders, known, (count) {
        if (generation != _generation) return;
        scannedCount = count;
        notifyListeners();
      });
    } catch (_) {
      if (generation != _generation) return;
      isScanning = false;
      notifyListeners();
      onProblem?.call('사진을 읽지 못했습니다. F5를 눌러 다시 읽어 주세요.');
      return;
    }
    if (generation != _generation) return;
    isScanning = false;
    scannedAt = DateTime.now();
    missingFolders = result.missing;
    _unread = result.unread;
    Object key(Photo x) => (x.id, x.modified, x.taken, x.size, x.raw, x.cloudOnly);
    final same = listEquals([...photos.map(key)], [...result.photos.map(key)]);
    if (!same) {
      _setPhotos(result.photos);
      isAnalyzing = true; // 분석을 시작하기 전에 "묶음이 없습니다"가 잠깐 보이지 않게
    }
    _dropStaleTrash();
    _save();
    try {
      await _dates.writeAsString(jsonEncode(result.taken));
    } on FileSystemException {
      // 없어도 다음에 다시 읽는다
    }
    if (generation == _generation && isAnalyzing) await _analyze(generation);
  }

  void _setPhotos(List<Photo> next) {
    photos = next;
    _index = {for (final (i, photo) in next.indexed) photo.id: i};
  }

  /// 밖에서 지웠거나 같은 이름의 다른 파일로 바뀐 사진은 휴지통 표시를 없앤다.
  /// 연결이 끊긴 폴더의 표시는 다시 연결할 때를 위해 남긴다.
  void _dropStaleTrash() {
    final present = folders.where((f) => !missingFolders.contains(f)).map(photoId).toList(), unread = _unread.map(photoId).toList();
    _trash.removeWhere((id, stamp) {
      final now = photo(id);
      if (now != null) return !listEquals(stamp, _stamp(now));
      return present.any((f) => p.isWithin(f, id)) && !unread.any((f) => p.isWithin(f, id));
    });
  }

  static List<int> _stamp(Photo photo) => [photo.size, photo.modified.millisecondsSinceEpoch];

  // ── 유사 분석 ───────────────────────────────────────

  Future<void> _analyze(int generation) async {
    isAnalyzing = true;
    // 처음이면 찾는 대로 보여 주고, 다시 읽은 것이면 보던 그룹이 사라지지 않게 끝난 뒤 바꾼다.
    final progressive = groups.isEmpty, next = <List<Photo>>[];
    if (progressive) groups = next;
    notifyListeners();
    _features.removeWhere((id, _) => !_index.containsKey(id));
    for (final batch in timeGroups([for (final photo in photos) if (!photo.cloudOnly) photo])) {
      final waiting = [...batch.where((photo) => _features[photo.id]?.$1 != photo.modified)].reversed.toList();
      await Future.wait([
        for (var worker = 0; worker < 3; worker++)
          () async {
            while (waiting.isNotEmpty && generation == _generation) {
              final photo = waiting.removeLast();
              final found = await readFeatures(photo);
              _features[photo.id] = (photo.modified, found);
            }
          }(),
      ]);
      if (generation != _generation) return;
      final found = clusters([for (final photo in batch) features(photo.id)]);
      if (found.isEmpty) continue;
      next.addAll([for (final cluster in found) [for (final i in cluster) batch[i]]]);
      if (progressive) notifyListeners();
    }
    groups = next;
    isAnalyzing = false;
    notifyListeners();
  }

  /// ① 즐겨찾기 → ② 품질 0.7 + 취향 0.3 (고른 기록이 10번 이상일 때만 취향을 본다)
  Photo best(List<Photo> group) {
    final favorite = group.where((photo) => isFavorite(photo.id)).firstOrNull;
    if (favorite != null) return favorite;
    double score(Photo photo) {
      final quality = features(photo.id)?.sharpness ?? 0;
      return _kept.length >= 10 ? quality * 0.7 + _taste(photo) * 0.3 : quality;
    }

    var winner = group.first, top = score(winner);
    for (final photo in group.skip(1)) {
      final value = score(photo);
      if (value > top) (winner, top) = (photo, value);
    }
    return winner;
  }

  Map<String, num> _traits(Photo photo) {
    final f = features(photo.id);
    return {
      'size': photo.size, 'pixels': (f?.width ?? 0) * (f?.height ?? 0),
      'wide': (f?.width ?? 0) > (f?.height ?? 0) ? 1 : 0, 'hour': photo.taken.hour,
    };
  }

  double _taste(Photo photo) {
    final mine = _traits(photo);
    double average(String key) => _kept.fold(0.0, (sum, k) => sum + k[key]!) / _kept.length;
    double near(String key) => average(key) == 0 ? 0 : (1 - (mine[key]! - average(key)).abs() / average(key)).clamp(0.0, 1.0);
    return near('size') * 0.4 + near('pixels') * 0.3 +
        (mine['wide'] == (average('wide') > 0.5 ? 1 : 0) ? 0.2 : 0) +
        (_kept.any((k) => k['hour'] == mine['hour']) ? 0.1 : 0);
  }

  void rememberChoice(Photo kept) {
    _kept = [..._kept, _traits(kept)];
    if (_kept.length > 100) _kept = _kept.sublist(_kept.length - 100);
  }

  // ── 휴지통 (되돌리기는 부르는 쪽이 undo.run으로 감싼다) ─────────

  /// 휴지통에 넣고 뺀다. 이전 상태로 되돌리는 함수를 돌려준다.
  VoidCallback changeTrash({Iterable<Photo> add = const [], Iterable<Photo> remove = const []}) {
    final out = {for (final photo in remove) photo.id};
    final added = {for (final photo in add) if (!isTrashed(photo.id)) photo.id: photo};
    final removed = [if (out.isNotEmpty) for (final (i, e) in _trash.entries.indexed) if (out.contains(e.key)) (i, e)];
    for (final (_, e) in removed) {
      _trash.remove(e.key);
    }
    for (final photo in added.values) {
      _trash[photo.id] = _stamp(photo);
    }
    _save();
    return () {
      final now = [..._trash.entries]..removeWhere((e) => added.containsKey(e.key));
      for (final (i, e) in removed) {
        now.insert(i.clamp(0, now.length), e);
      }
      _trash = Map.fromEntries(now);
      _save();
    };
  }

  void moveToTrash(List<Photo> targets) {
    late VoidCallback revert;
    undo.run('휴지통으로 보내기', () => revert = changeTrash(add: targets), () => revert());
  }

  void restore(List<Photo> targets, {String name = '복원'}) {
    late VoidCallback revert;
    undo.run(name, () => revert = changeTrash(remove: targets), () => revert());
  }

  /// 파일을 Windows 휴지통으로 보낸다. 표시한 뒤 바뀐 파일은 건드리지 않는다.
  Future<EmptyResult> emptyTrash(List<Photo> targets, void Function(int) onProgress) async {
    final result = EmptyResult(), gone = <String>{};
    ++_generation; // 지우는 동안 분석이 파일을 열고 있지 않게 멈춘다
    _isEmptying = true;
    try {
      await flush();
      for (final (i, target) in targets.indexed) {
        onProgress(i);
        try {
          if (await _recycle(target, result)) gone.add(target.id);
        } catch (_) {
          result.failed++;
        }
      }
    } finally {
      _isEmptying = false;
    }
    _setPhotos([for (final photo in photos) if (!gone.contains(photo.id)) photo]);
    _trash.removeWhere((id, _) => gone.contains(id));
    favorites.removeAll(gone);
    for (final album in albums) {
      album.photoIds.removeAll(gone);
    }
    groups = [
      for (final group in groups)
        if ([for (final photo in group) if (!gone.contains(photo.id)) photo] case final rest when rest.length > 1) rest,
    ];
    undo.clear(); // 없어진 파일로 되돌릴 수 없다
    _save();
    if (isAnalyzing || isScanning || result.kept > 0) unawaited(scan());
    return result;
  }

  Future<bool> _recycle(Photo target, EmptyResult result) async {
    final stats = [for (final file in target.files) await file.stat()];
    if (stats.first.type == FileSystemEntityType.notFound) {
      if (await target.files.first.parent.exists()) return true; // 밖에서 이미 지웠다
      result.failed++; // 외장하드가 빠졌을 수 있다. 정리 기록을 지우지 않는다
      return false;
    }
    final size = stats.fold(0, (sum, s) => sum + (s.type == FileSystemEntityType.notFound ? 0 : s.size));
    if (target.cloudOnly) {
      result.cloudOnly++; // 이 PC에 원본이 없어 Windows 휴지통에서 되찾을 수 없다
      return false;
    }
    // 표시할 때 적어 둔 크기·시각과도 같아야 한다
    if (stats.first.modified != target.modified || size != target.size || !listEquals(_trash[target.id], _stamp(target))) {
      result.changed++;
      return false;
    }
    // RAW부터 보낸다. 중간에 막히면 사진은 그대로 남는다.
    for (final file in target.files.reversed) {
      switch (await Native.instance.recycle(file.path)) {
        case RecycleResult.recycled:
          // 사진이 막혀 RAW만 갔을 때도 휴지통 표시가 남게 한다
          if (file.path == target.raw) _trash[target.id] = [stats.first.size, target.modified.millisecondsSinceEpoch];
          continue;
        case RecycleResult.noRecycleBin: result.noRecycleBin++;
        case RecycleResult.failed: result.failed++;
      }
      return false;
    }
    result.recycled++;
    return true;
  }

  // ── 즐겨찾기 · 앨범 ───────────────────────────────────

  void setFavorite(Photo photo, bool value) => setFavorites([photo], value);

  void setFavorites(List<Photo> targets, bool value) {
    final ids = {for (final photo in targets) if (isFavorite(photo.id) != value) photo.id};
    void set(bool on) {
      on ? favorites.addAll(ids) : favorites.removeAll(ids);
      _save();
    }

    if (ids.isNotEmpty) undo.run(value ? '즐겨찾기' : '즐겨찾기 해제', () => set(value), () => set(!value));
  }

  Album? album(int id) => albums.where((a) => a.id == id).firstOrNull;

  String? checkAlbumName(String name, {Album? except}) {
    if (name.trim().isEmpty) return '앨범 이름을 입력해 주세요.';
    return albums.any((a) => a != except && a.name == name.trim()) ? '같은 이름의 앨범이 이미 있습니다.' : null;
  }

  Album createAlbum(String name) {
    final id = albums.fold(0, (top, a) => a.id > top ? a.id : top) + 1;
    final album = Album(id, name.trim(), {});
    undo.run('앨범 만들기', () => _setAlbums([...albums, album]), () => _setAlbums([...albums]..remove(album)));
    return album;
  }

  void renameAlbum(Album album, String name) {
    final before = album.name, after = name.trim();
    void set(String value) {
      album.name = value;
      _save();
    }

    undo.run('앨범 이름 바꾸기', () => set(after), () => set(before));
  }

  void deleteAlbum(Album album) {
    final before = albums;
    undo.run('앨범 지우기', () => _setAlbums([...albums]..remove(album)), () => _setAlbums(before));
  }

  void _setAlbums(List<Album> next) {
    albums = next;
    _save();
  }

  /// 되돌리면 이번에 새로 들어간 사진만 뺀다. 원래 있던 사진은 그대로 둔다.
  void addToAlbum(Album album, List<Photo> targets, {VoidCallback? onUndo}) {
    final ids = {for (final photo in targets) if (!album.photoIds.contains(photo.id)) photo.id};
    undo.run('‘${album.name}’ 앨범에 넣기', () {
      album.photoIds.addAll(ids);
      _save();
    }, () {
      album.photoIds.removeAll(ids);
      _save();
      onUndo?.call();
    });
  }

  void removeFromAlbum(Album album, List<Photo> targets) {
    final ids = {for (final photo in targets) if (album.photoIds.contains(photo.id)) photo.id};
    undo.run('‘${album.name}’ 앨범에서 빼기', () {
      album.photoIds.removeAll(ids);
      _save();
    }, () {
      album.photoIds.addAll(ids);
      _save();
    });
  }
}
