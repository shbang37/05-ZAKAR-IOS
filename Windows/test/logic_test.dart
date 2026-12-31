import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zakar_windows/archive.dart';
import 'package:zakar_windows/auth.dart';
import 'package:zakar_windows/drive_client.dart';
import 'package:zakar_windows/files.dart';
import 'package:zakar_windows/net.dart';

import 'fake_server.dart';

/// EXIF 촬영일만 든 가장 작은 JPEG
Uint8List jpeg(String date) {
  final b = BytesBuilder();
  void u16(int v) => b.add([v & 255, v >> 8]);
  void u32(int v) => b.add([v & 255, (v >> 8) & 255, (v >> 16) & 255, v >> 24]);
  b.add('Exif\x00\x00II*\x00'.codeUnits);
  u32(8); u16(1); u16(0x8769); u16(4); u32(1); u32(26); u32(0);
  u16(1); u16(0x9003); u16(2); u32(20); u32(44); u32(0);
  b.add('$date\x00'.codeUnits);
  final app1 = b.toBytes(), n = app1.length + 2;
  return Uint8List.fromList([0xff, 0xd8, 0xff, 0xe1, n >> 8, n & 255, ...app1, 0xff, 0xd9]);
}

Uint8List movie(DateTime date) {
  final d = ByteData(8 + 8 + 8 + 20);
  void head(int at, int size, String name) {
    d.setUint32(at, size);
    for (var i = 0; i < 4; i++) {
      d.setUint8(at + 4 + i, name.codeUnitAt(i));
    }
  }
  head(0, 8, 'free'); head(8, 36, 'moov'); head(16, 28, 'mvhd');
  d.setUint32(28, date.toUtc().difference(DateTime.utc(1904)).inSeconds);
  return d.buffer.asUint8List();
}

void main() {
  late FakeServer server;
  late MemoryStore store;
  late Directory dir;
  File make(String name, List<int> bytes) => File(p.join(dir.path, name))..createSync(recursive: true)..writeAsBytesSync(bytes);
  DriveClient client() => DriveClient(baseUrl: '${server.url}/drive', token: () async => 'T');

  setUp(() async {
    Archive.retryDelays = const [Duration.zero, Duration.zero];
    server = await FakeServer.start();
    store = MemoryStore();
    dir = await Directory.systemTemp.createTemp('zakar-test');
  });
  tearDown(() async {
    await server.close();
    await dir.delete(recursive: true);
  });

  group('로그인', () {
    test('틀린 비밀번호는 안내하고 로그인하지 않는다', () async {
      final auth = server.auth(store)..state = AuthState.signedOut;
      server.mode = 'badpw';
      await auth.signIn('a@b.c', 'xxxxxx');
      expect((auth.state, store.value), (AuthState.signedOut, null));
      expect(auth.error, contains('올바르지'));
    });

    test('로그인하면 다시 켜도 유지되고, 인터넷이 없어도 로그아웃되지 않는다', () async {
      await server.auth(store).signIn('a@b.c', 'xxxxxx');
      final again = server.auth(store);
      server.mode = 'server';
      await again.restore();
      await again.refreshUser();
      expect((again.state, again.canArchive), (AuthState.approved, true));
      await server.close();
      await again.refreshUser();
      expect(again.state, AuthState.approved);
    });

    test('승인 취소와 로그인 만료를 반영한다', () async {
      final auth = server.auth(store);
      await auth.signIn('a@b.c', 'xxxxxx');
      server.status = 'rejected';
      await auth.refreshUser();
      expect(auth.state, AuthState.rejected);
      server.mode = 'expired';
      final again = server.auth(store);
      await again.restore();
      await again.refreshUser();
      expect((again.state, store.value), (AuthState.signedOut, null));
      expect(again.error, contains('만료'));
    });

    test('깨진 저장 정보는 로그인 화면으로', () async {
      store.value = '{oops';
      final auth = server.auth(store);
      await auth.restore();
      expect(auth.state, AuthState.signedOut);
    });

    test('앞사람의 업로드가 다음 사람 권한을 쓰지 않는다', () async {
      final auth = server.auth(store);
      await auth.signIn('a@b.c', 'xxxxxx');
      final old = auth.archive;
      await auth.signOut();
      server.uid = 'u2';
      await auth.signIn('a@b.c', 'xxxxxx');
      server.log.clear();
      await old.loadEvents();
      expect(old.error, isNotNull);
      expect(server.log, isEmpty);
    });

    test('가입 신청 저장에 실패하면 계정을 되돌린다', () async {
      final auth = server.auth(store)..state = AuthState.signedOut;
      server.mode = 'docfail';
      await auth.signUp('a@b.c', 'xxxxxx', '홍', '송도청');
      expect(auth.state, AuthState.signedOut);
      expect(server.log.last, contains('accounts:delete'));
      server.mode = 'ok';
      await auth.signUp('a@b.c', 'xxxxxx', '홍', '송도청');
      expect(auth.state, AuthState.pending);
    });
  });

  group('업로드', () {
    test('원본 그대로 올리고, 도중에 더한 파일과 중복 파일을 처리한다', () async {
      final archive = Archive(client());
      final bytes = List.generate(3 << 20, (i) => i * 7 & 255);
      final first = archive.upload([make('주보 1.hwp', bytes)], '시험', 2024);
      await archive.upload([make('b.pdf', [1, 2])], '시험', 2024);
      await first;
      expect(archive.doneCount, 2);
      final u = server.uploads.values.first;
      expect((u['sha'], u['length'], u['leaked'], u['contentType']), ('${sha256.convert(bytes)}', bytes.length, false, 'application/x-hwp'));
      expect(server.log.where((l) => l.startsWith('POST /drive/events')).length, 1);
      await archive.upload([make('b.pdf', [1, 2])], '시험', 2024);
      expect((archive.doneCount, server.uploads.length), (3, 2));
    });

    test('세 개씩 함께 올리고, 행사는 한 번만 만들고, 같은 파일은 두 번 쌓지 않는다', () async {
      server.putDelay = const Duration(milliseconds: 60);
      final archive = Archive(client());
      final work = archive.upload([for (var i = 0; i < 7; i++) make('$i.jpg', List.filled(i + 1, i))], 'e', 2024);
      // 올리는 도중에 이미 고른 파일을 또 고른다.
      await archive.upload([make('0.jpg', [0]), make('6.jpg', List.filled(7, 6))], 'e', 2024);
      await work;
      expect((archive.doneCount, archive.isUploading, archive.error), (9, false, null));
      expect((server.mostAtOnce, server.uploads.length), (3, 7));
      expect(server.log.where((l) => l.startsWith('POST /drive/events')).length, 1);
    });

    test('잠깐 끊긴 것은 스스로 다시 올린다', () async {
      server.drops = 2;
      final archive = Archive(client());
      await archive.upload([make('a.pdf', [1])], 'e', 2024);
      expect((archive.doneCount, archive.error), (1, null));
    });

    test('용량 부족은 전체를 멈추고, 다시 시도하면 이어진다', () async {
      server.mode = 'full';
      final archive = Archive(client());
      await archive.upload([make('a.pdf', [1]), make('b.pdf', [2, 3])], 'e', 2024);
      expect(archive.failures.length, 2);
      expect(archive.error, contains('용량'));
      server.mode = 'ok';
      await archive.retryFailed();
      expect((archive.doneCount, archive.error), (2, null));
    });

    test('사라진 파일은 건너뛰고 계속한다', () async {
      final archive = Archive(client());
      await archive.upload([File(p.join(dir.path, 'gone.pdf')), make('ok.pdf', [1])], 'e', 2024);
      expect(archive.doneCount, 1);
      expect(archive.failures.single.reason, contains('파일을 읽'));
    });
  });

  group('파일', () {
    test('폴더를 풀고 형식을 거르고 촬영 연도를 찾는다', () async {
      make('행사/a.jpg', jpeg('2025:08:14 10:00:00'));
      make('행사/안/b.JPG', jpeg('2024:12:31 23:59:59'));
      make('행사/old.jpg', jpeg('1980:01:01 00:00:00'));
      make('행사/주보.hwpx', [1]);
      make('행사/empty.pdf', []);
      make('행사/setup.exe', [1]);
      make('행사/Thumbs.db', [1]);
      make('행사/~\$문서.docx', [1]);
      final s = await FileSelection.collect([p.join(dir.path, '행사'), p.join(dir.path, '행사', 'a.jpg')]);
      expect((s.files.length, s.skipped, s.year), (4, 2, 2024));
    });

    test('사진과 영상의 촬영 시각', () async {
      expect(await takenDate(make('a.jpg', jpeg('2025:08:14 10:20:30'))), DateTime(2025, 8, 14, 10, 20, 30));
      final at = DateTime(2023, 5, 6, 7, 8, 9);
      expect(await takenDate(make('a.mov', movie(at))), at);
      expect(await takenDate(make('broken.mp4', [1, 2, 3])), null);
    });

    test('받은 파일은 안전한 이름으로, 덮어쓰지 않고, 끝까지 받은 것만 남긴다', () async {
      expect(safeFileName(r'..\..\a:b?.jpg'), r'..-..-a-b-.jpg');
      expect(safeFileName('con.txt'), '_con.txt');
      expect(safeFileName('이름. '), '이름');
      final file = ChurchFile(id: 'x', name: '수련회/1.pdf', contentType: 'application/pdf', size: 1000, hasThumbnail: false);
      final names = [for (var i = 0; i < 2; i++) p.basename((await client().download(file, dir)).path)];
      expect(names, ['수련회-1.pdf', '수련회-1 (2).pdf']);
      server.mode = 'short';
      await expectLater(client().download(file, dir), throwsA(isA<AppError>()));
      expect(dir.listSync().length, 2);
    });

    test('서버가 받는 형식만 올린다', () {
      // Backend/functions/src/api.js 의 TYPES
      final allowed = RegExp(r'^(text/plain|image/(?!svg)[\w.+-]+|video/[\w.+-]+|application/(pdf|msword|zip|haansofthwp|x-hwp|vnd\.hancom\.[\w.+-]+|vnd\.(ms-|openxmlformats-officedocument\.)[\w.+-]+))$');
      for (final ext in 'jpg heic png webp cr3 dng mov mp4 mts avi pdf txt zip hwp hwpx doc docx xls xlsx ppt pptx'.split(' ')) {
        expect(allowed.hasMatch(contentTypeOf('a.$ext')), true, reason: ext);
      }
    });
  });
}
