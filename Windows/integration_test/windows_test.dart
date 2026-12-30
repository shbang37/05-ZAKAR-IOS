import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:zakar_windows/auth.dart';
import 'package:zakar_windows/keep_awake.dart';
import 'package:zakar_windows/library.dart';
import 'package:zakar_windows/native.dart';

/// 1x1 빨간 점
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==');

/// 실제 Windows에서만 확인할 수 있는 것: 로그인 정보 암호화 저장, 잠자기 방지, 휴지통, 탐색기 미리보기
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('로그인 정보를 저장하고 읽고 지운다', (tester) async {
    final store = SecureSessionStore();
    final value = '{"name":"홍길동","refreshToken":"${'x' * 3000}"}';
    await store.write(value);
    expect(await store.read(), value);
    await store.delete();
    expect(await store.read(), null);
  });

  testWidgets('잠자기 방지를 켜고 끈다', (tester) async {
    keepAwake(true);
    keepAwake(false);
  });

  /// 이 PC 휴지통에서 원래 이름이 [name]인 파일 수
  Future<int> inRecycleBin(String name) async {
    final script = r'$n = 0; foreach ($i in (New-Object -ComObject Shell.Application).Namespace(10).Items()) '
        "{ if (\$i.Name -like '$name*') { \$n++ } }; \$n";
    final result = await Process.run('powershell', ['-NoProfile', '-Command', script]);
    return int.parse('${result.stdout}'.trim());
  }

  testWidgets('한글 이름 사진을 휴지통으로 보낸다. 완전히 지우지 않는다', (tester) async {
    final dir = Directory.systemTemp.createTempSync('자카르 시험');
    addTearDown(() => dir.deleteSync(recursive: true));
    final name = '수련회 사진 ${DateTime.now().millisecondsSinceEpoch}', file = File(p.join(dir.path, '$name.png'))..writeAsBytesSync(_png);
    expect(await Native.instance.recycle(file.path), RecycleResult.recycled);
    expect(file.existsSync(), false);
    expect(await inRecycleBin(name), 1);
    expect(await Native.instance.recycle(file.path), RecycleResult.failed);
  });

  testWidgets('다른 앱이 붙잡은 파일은 지우지 않는다', (tester) async {
    final dir = Directory.systemTemp.createTempSync('zakar');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, 'a.png'))..writeAsBytesSync(_png);
    final holder = file.openSync(mode: FileMode.append);
    expect(await Native.instance.recycle(file.path), RecycleResult.failed);
    holder.closeSync();
    expect(file.existsSync(), true);
  });

  testWidgets('휴지통보다 큰 파일과 휴지통을 끈 PC에서는 완전히 지우지 않는다', (tester) async {
    Future<void> setBin(int megabytes, int nuke) async {
      final script = r"Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume' | ForEach-Object { "
          'Set-ItemProperty \$_.PSPath MaxCapacity $megabytes -Type DWord; Set-ItemProperty \$_.PSPath NukeOnDelete $nuke -Type DWord }';
      final result = await Process.run('powershell', ['-NoProfile', '-Command', script]);
      expect('${result.stderr}', isEmpty);
    }

    final dir = Directory.systemTemp.createTempSync('zakar');
    addTearDown(() => dir.deleteSync(recursive: true));
    addTearDown(() => setBin(5000, 0));
    for (final (name, size, nuke) in [('큰 파일', 1, 0), ('끈 휴지통', 5000, 1)]) {
      await setBin(size, nuke);
      final file = File(p.join(dir.path, '$name.jpg'))..writeAsBytesSync(List.filled(8 << 20, 7));
      final result = await Native.instance.recycle(file.path);
      expect(file.existsSync() ? 'kept' : '${await inRecycleBin(name)}', result == RecycleResult.recycled ? '1' : 'kept', reason: '$name: $result');
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('탐색기 미리보기와 사진 폴더를 얻는다', (tester) async {
    final icon = File(p.join(p.current, 'assets', 'icon.png'));
    final pixels = await Native.instance.thumbnail(icon.path, 256);
    expect(pixels, isNotNull);
    expect(pixels!.bgra.length, pixels.width * pixels.height * 4);
    expect(pixels.bgra.any((v) => v != 0 && v != 255), true);
    expect(await Native.instance.thumbnail(p.join(p.current, 'pubspec.yaml'), 256), null);
    expect(Directory(Native.instance.picturesFolder()!).existsSync(), true);
    final flags = fileAttributes()(icon.path);
    expect((flags.cloudOnly, flags.hidden), (false, false));
  });

  testWidgets('입력기를 떼었다 붙여도 멈추지 않는다', (tester) async {
    Native.instance.inputMethod(false);
    Native.instance.inputMethod(true);
    await tester.pump();
  });

  testWidgets('시스템 폴더는 받지 않는다', (tester) async {
    final store = Directory.systemTemp.createTempSync('zakar');
    addTearDown(() => store.deleteSync(recursive: true));
    final library = Library(store: store);
    await library.load();
    for (final path in [r'C:\', r'C:\Windows', r'C:\Windows\System32', r'C:\Program Files']) {
      expect(library.addFolder(path), isNotNull, reason: path);
    }
    expect(library.folders, isEmpty);
  });
}
