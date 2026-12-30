import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zakar_windows/compare_session.dart';
import 'package:zakar_windows/library.dart';
import 'package:zakar_windows/native.dart';
import 'package:zakar_windows/photo.dart';
import 'package:zakar_windows/similarity.dart';

import 'logic_test.dart' show jpeg;
import 'pictures.dart';

void main() {
  late Directory store, dir;
  late Library library;
  late FakeNative native;

  Future<void> ready([Library? which]) async {
    final wait = which ?? library;
    for (var i = 0; i < 1000 && (wait.isScanning || wait.isAnalyzing || !wait.isLoaded); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect((wait.isScanning, wait.isAnalyzing), (false, false));
  }

  Future<void> open({bool reopen = false}) async {
    if (reopen) await library.flush();
    library = Library(store: store);
    await library.load();
    if (library.folders.isEmpty) library.addFolder(dir.path);
    await ready();
  }

  Photo named(String name) => library.photos.firstWhere((photo) => photo.name == name);

  setUp(() {
    store = Directory.systemTemp.createTempSync('zakar-store');
    dir = Directory.systemTemp.createTempSync('zakar-pics');
    Native.instance = native = FakeNative();
  });
  tearDown(() {
    store.deleteSync(recursive: true);
    dir.deleteSync(recursive: true);
  });

  test('폴더를 읽어 최신순으로 놓고 닮은 사진만 묶는다', () async {
    await makeAlbum(dir);
    File(p.join(dir.path, '메모.txt')).writeAsStringSync('x');
    File(p.join(dir.path, '.숨김.png')).writeAsBytesSync([1]);
    await open();
    expect(library.photos.length, 10);
    expect(library.photos.first.name, '찬양 3.png');
    expect([for (final g in library.groups) g.length], [4, 2]);
    // 같은 장면에서 가장 또렷한 사진이 대표
    expect(library.best(library.groups.first).name, '찬양 2.png');
    library.setFavorite(named('찬양 0.png'), true);
    expect(library.best(library.groups.first).name, '찬양 0.png');
  });

  test('7초 안에 찍었어도 다른 장면이면 묶지 않고, 7초를 넘으면 닮아도 묶지 않는다', () async {
    final at = DateTime(2026, 5, 1, 10);
    await picture(dir, 'a.png', 3, at);
    await picture(dir, 'b.png', 90, at.add(const Duration(seconds: 2)));
    await picture(dir, 'c.png', 90, at.add(const Duration(seconds: 10)));
    await open();
    expect(library.groups, isEmpty);
    expect(timeGroups(library.photos).single.length, 2);
  });

  test('촬영일은 사진 안의 기록을 먼저 믿고, RAW는 같은 이름의 사진에 붙인다', () async {
    for (final name in ['IMG_1.JPG', 'IMG_1.CR2', 'IMG_2.CR2']) {
      File(p.join(dir.path, name)).writeAsBytesSync(name.endsWith('JPG') ? jpeg('2025:05:06 07:08:09') : [1, 2, 3]);
    }
    await open();
    expect(library.photos.length, 2);
    expect(named('IMG_1.JPG').taken, DateTime(2025, 5, 6, 7, 8, 9));
    expect(p.basename(named('IMG_1.JPG').raw!), 'IMG_1.CR2');
    library.moveToTrash([named('IMG_1.JPG')]);
    await library.emptyTrash(library.trash, (_) {});
    expect(native.recycled, ['IMG_1.CR2', 'IMG_1.JPG']);
    expect(File(p.join(dir.path, 'IMG_2.CR2')).existsSync(), true);
  });

  test('껐다 켜도 정리한 내용이 남고, 깨진 기록은 따로 남긴다', () async {
    await makeAlbum(dir);
    await open();
    final album = library.createAlbum(' 수련회 ');
    library.addToAlbum(album, library.photos.take(3).toList());
    library.setFavorite(library.photos[4], true);
    library.moveToTrash([library.photos[5]]);
    await open(reopen: true);
    expect(library.albums.single.name, '수련회');
    expect(library.albumPhotos(library.albums.single).length, 3);
    expect(library.favoritePhotos.single.id, library.photos[4].id);
    expect(library.trash.single.id, library.photos[5].id);
    expect(library.checkAlbumName('수련회'), isNotNull);

    await library.flush();
    File(p.join(store.path, 'library.json')).writeAsStringSync('{깨짐');
    library = Library(store: store);
    await library.load();
    expect(library.folders, isEmpty);
    expect(store.listSync().where((f) => f.path.contains('.broken-')).length, 1);
  });

  test('되돌리기와 다시 실행이 휴지통 순서까지 지킨다', () async {
    await makeAlbum(dir);
    await open();
    List<String> trash() => [for (final photo in library.trash) photo.name];
    library.moveToTrash(library.photos.take(4).toList());
    final before = trash();
    library.restore([library.trash[1]]);
    expect(library.trashCount, 3);
    library.undo.undo();
    expect(trash(), before);
    library.undo.redo();
    expect(library.trashCount, 3);
    library.undo.undo();
    library.undo.undo();
    expect(trash(), isEmpty);
    final album = library.createAlbum('a');
    library.addToAlbum(album, [library.photos[0]]);
    library.addToAlbum(album, library.photos.take(2).toList());
    library.undo.undo();
    expect(library.albumPhotos(album).single.id, library.photos[0].id); // 원래 있던 사진은 남는다
    library.deleteAlbum(album);
    library.undo.undo();
    expect(library.albums.single.photoIds.length, 1);
  });

  test('비울 때 바뀐 파일과 휴지통 없는 곳의 사진은 지우지 않는다', () async {
    await makeAlbum(dir);
    await open();
    final targets = library.photos.take(4).toList();
    library.moveToTrash(targets);
    File(targets[0].path).writeAsBytesSync([9, 9, 9]); // 같은 이름의 다른 파일
    native.results[targets[1].name] = RecycleResult.noRecycleBin;
    native.results[targets[2].name] = RecycleResult.failed;
    final result = await library.emptyTrash(library.trash, (_) {});
    expect((result.recycled, result.changed, result.noRecycleBin, result.failed), (1, 1, 1, 1));
    expect([for (final t in targets) File(t.path).existsSync()], [true, true, true, false]);
    expect((library.photos.length, library.trashCount), (9, 3));
    await library.scan();
    await ready();
    expect(library.trashCount, 2); // 바뀐 파일은 휴지통 표시도 풀린다
  });

  test('폴더 연결이 끊겨도 휴지통 표시를 잊지 않는다', () async {
    await makeAlbum(dir);
    await open();
    library.moveToTrash([library.photos.first]);
    final away = dir.renameSync('${dir.path}-away');
    await library.scan();
    expect((library.photos.length, library.missingFolders.length, library.trashCount), (0, 1, 0));
    away.renameSync(dir.path);
    await library.scan();
    await ready();
    expect((library.photos.length, library.trashCount), (10, 1));
  });

  test('겹치는 폴더는 한 번만 넣는다', () async {
    final inner = Directory(p.join(dir.path, '안쪽'))..createSync();
    library = Library(store: store);
    await library.load();
    expect(library.addFolder(inner.path), null);
    expect(library.addFolder(inner.path), isNotNull);
    expect(library.addFolder(dir.path), null);
    expect(library.folders, [dir.path]);
    expect(library.addFolder(inner.path), isNotNull);
    await ready();
  });

  test('기록을 읽지 못하면 새로 쓰지 않아 원래 기록을 지킨다', () async {
    await makeAlbum(dir);
    await open();
    library.createAlbum('수련회');
    await library.flush();
    final file = File(p.join(store.path, 'library.json')), before = file.readAsStringSync();
    Process.runSync('chmod', ['000', file.path]);
    library = Library(store: store);
    expect(library.addFolder(dir.path), isNotNull); // 읽기 전에 눌러도 받지 않는다
    await library.load();
    expect((library.isLoaded, library.loadFailed), (false, true));
    library.markGuideShown();
    await library.flush();
    Process.runSync('chmod', ['644', file.path]);
    expect(file.readAsStringSync(), before);
    await library.load();
    expect(library.albums.single.name, '수련회');
  }, testOn: '!windows');

  test('바로 가기로 이어진 같은 폴더를 두 번 넣지 않는다', () async {
    await makeAlbum(dir);
    final link = Link('${dir.path}-link')..createSync(dir.path);
    addTearDown(link.deleteSync);
    await open();
    expect(library.addFolder(link.path), isNotNull);
    library.folders = [dir.path, link.path]; // 나중에 이어졌더라도
    await library.scan();
    await ready();
    expect(library.photos.length, 10);
  }, testOn: '!windows');

  test('되돌리기 뒤에 바뀐 파일은 다시 실행해도 지우지 않는다', () async {
    await makeAlbum(dir);
    await open();
    final target = library.photos.first;
    library.moveToTrash([target]);
    library.undo.undo();
    await picture(dir, target.name, 99, DateTime(2026, 9));
    await library.scan();
    await ready();
    library.undo.redo();
    final result = await library.emptyTrash(library.trash, (_) {});
    expect((result.recycled, result.changed), (0, 1));
    expect(File(target.path).existsSync(), true);
    await ready();
  });

  test('읽지 못한 안쪽 폴더의 휴지통 표시를 지킨다', () async {
    await makeAlbum(dir);
    await open();
    library.moveToTrash([named('단체 0.png')]);
    final inner = p.join(dir.path, '행사');
    Process.runSync('chmod', ['000', inner]);
    await library.scan();
    await ready();
    expect(library.photos.length, 6);
    Process.runSync('chmod', ['755', inner]);
    await library.scan();
    await ready();
    expect(library.trash.single.name, '단체 0.png');
  }, testOn: '!windows');

  test('RAW만 가고 사진이 막히면 표시를 남겨 다시 비울 수 있다', () async {
    for (final name in ['IMG_1.JPG', 'IMG_1.CR2']) {
      File(p.join(dir.path, name)).writeAsBytesSync(name.endsWith('JPG') ? jpeg('2025:05:06 07:08:09') : [1, 2, 3]);
    }
    await open();
    library.moveToTrash(library.photos);
    native.results['IMG_1.JPG'] = RecycleResult.failed;
    expect((await library.emptyTrash(library.trash, (_) {})).failed, 1);
    await ready();
    expect((library.trashCount, library.photos.single.raw), (1, null));
    native.results.clear();
    expect((await library.emptyTrash(library.trash, (_) {})).recycled, 1);
  });

  group('그룹 비교', () {
    late CompareSession session;
    setUp(() async {
      await makeAlbum(dir);
      await open();
      session = CompareSession(library);
    });
    tearDown(() => session.dispose());

    test('대표와 즐겨찾기만 남기고, 되돌리면 그 그룹으로 돌아온다', () {
      expect(session.current!.deleteCount, 3);
      expect(session.toggle(session.current!.best), false); // 대표는 지울 수 없다
      library.setFavorite(named('찬양 0.png'), true);
      session
        ..skip()
        ..goBack();
      expect(session.current!.best.name, '찬양 0.png');
      session.setBest(named('찬양 1.png'));
      expect(session.current!.keep.length, 2);
      session.clean();
      expect((library.trashCount, session.index, session.cleanedCount), (2, 1, 2));
      library.undo.undo();
      expect((library.trashCount, session.index, session.cleanedCount), (0, 0, 0));
      library.undo.redo();
      expect((library.trashCount, session.index), (2, 1));
    });

    test('정리한 그룹을 고쳐 다시 반영하면 달라진 것만 바뀐다', () {
      session.clean();
      session.goBack();
      expect(session.current!.cleaned, true);
      final back = session.current!.photos.firstWhere((photo) => !session.current!.isKept(photo));
      session.setKeep(back, true);
      session.clean();
      expect(library.trashCount, 2);
      expect(library.isTrashed(back.id), false);
      session.goBack();
      session.clean(bestOnly: true);
      expect(library.trashCount, 3);
    });

    test('다시 읽어도 고른 상태를 지키고, 비운 뒤에는 다음 그룹을 보여 준다', () async {
      final photo = session.current!.photos.firstWhere((x) => !session.current!.isBest(x));
      session.setKeep(photo, true);
      await picture(dir, '새 사진.png', 77, DateTime(2027));
      await library.scan();
      await ready();
      expect(library.photos.length, 11);
      expect(session.current!.isKept(named(photo.name)), true);
      session.clean();
      await library.emptyTrash(library.trash, (_) {});
      expect(session.choices.length, 2);
      expect(session.current!.photos.first.name, startsWith('식사'));
      expect(library.undo.undo(), null);
    });
  });

  test('유사 판별 값은 계약(PARITY_SPEC)과 같다', () {
    expect((timeGapSeconds, phashConfirm, phashMaybe, nccMin), (7, 10, 16, 0.80));
    final a = Uint8List.fromList(List.generate(4096, (i) => i % 251)), b = Uint8List.fromList([for (final v in a) v ~/ 2]);
    expect(ncc(a, b), greaterThan(0.99)); // 밝기만 다르면 같은 사진
    expect(ncc(a, Uint8List(4096)), -1);
    expect(hamming(Uint32List.fromList([0xffffffff, 1]), Uint32List(2)), 33);
    expect(jsonEncode(clusters([null, null])), '[]');
  });
}
