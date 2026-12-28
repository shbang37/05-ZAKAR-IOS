import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zakar_windows/auth.dart';
import 'package:zakar_windows/main.dart';
import 'package:zakar_windows/net.dart';
import 'package:zakar_windows/upload_dialog.dart';
import 'package:zakar_windows/viewer.dart';

import 'fake_server.dart';

/// ZAKAR_SHOTS=1 과 --update-goldens 로 돌리면 test/shots/ 에 화면 그림을 만든다 (맥 전용, 커밋하지 않음).
final _shots = Platform.environment['ZAKAR_SHOTS'] != null;

void main() {
  late FakeServer server;
  late AuthService auth;

  setUpAll(() async {
    HttpOverrides.global = null;
    if (!_shots) return;
    Future<void> load(String family, String path) async {
      final bytes = await File(path).readAsBytes();
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
    await load('Malgun Gothic', '/System/Library/Fonts/Supplemental/AppleGothic.ttf');
    final root = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await load('MaterialIcons', '$root/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  Future<void> start(WidgetTester tester, {bool signIn = true, Size size = const Size(1200, 820)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      server = await FakeServer.start();
      server.thumbnail = await File('assets/icon.png').readAsBytes();
      server.events = [
        for (final (i, (n, y)) in [('여름 수련회', 2026), ('송년회', 2026), ('이름이 아주 긴 행사도 한 줄로 잘려서 보여야 합니다 정말로', 2025), ('체육대회', 2025)].indexed)
          {'id': 'e$i', 'name': n, 'year': y},
      ];
      server.files = [
        for (final (n, t, thumb) in [('단체사진.jpg', 'image/jpeg', true), ('IMG_0012.HEIC', 'image/heic', true), ('찬양.mp4', 'video/mp4', true), ('2026 여름 수련회 주보 최종.hwp', 'application/x-hwp', false)])
          {'id': n, 'name': n, 'contentType': t, 'size': 0, 'hasThumbnail': thumb},
      ];
      auth = server.auth(MemoryStore());
      if (signIn) {
        await auth.signIn('a@b.c', 'xxxxxx');
      } else {
        await auth.restore();
      }
    });
    addTearDown(() => tester.runAsync(server.close));
    await tester.pumpWidget(ZakarApp(auth: auth));
    if (_shots) await tester.runAsync(() => precacheImage(const AssetImage('assets/icon.png'), tester.element(find.byType(Scaffold).first)));
    await settle(tester);
  }

  /// 남은 연결을 닫아 시험이 깨끗하게 끝나게 한다.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    httpClient.close(force: true);
    httpClient = newHttpClient();
    await settle(tester);
  }

  void uiTest(String name, Future<void> Function(WidgetTester) body) => testWidgets(name, (tester) async {
    await body(tester);
    await finish(tester);
  });

  Future<void> shot(String name) async {
    if (_shots) await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  uiTest('로그인과 동역자 등록 화면', (tester) async {
    await start(tester, signIn: false);
    await shot('1-login');
    server.mode = 'badpw';
    await tester.enterText(find.byType(TextField).at(0), 'a@b.c');
    await tester.enterText(find.byType(TextField).at(1), 'xxxxxx');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '로그인'));
    await settle(tester);
    expect(find.text('이메일이나 비밀번호가 올바르지 않습니다.'), findsOneWidget);
    server.mode = 'ok';
    await tester.tap(find.textContaining('동역자 등록'));
    await settle(tester);
    expect(find.text('부서'), findsWidgets);
    await shot('2-signup');
  });

  uiTest('승인 대기에서 승인되면 바로 들어간다', (tester) async {
    await start(tester);
    server.status = 'pending';
    await tester.runAsync(auth.refreshUser);
    await settle(tester);
    expect(find.text('승인을 기다리고 있습니다'), findsOneWidget);
    server.status = 'approved';
    await tester.tap(find.text('승인 확인'));
    await settle(tester);
    expect(find.text('송도청 아카이브'), findsOneWidget);
  });

  uiTest('다른 부서는 안내만 본다', (tester) async {
    await start(tester);
    server.department = '기자부';
    await tester.runAsync(auth.refreshUser);
    await settle(tester);
    expect(find.text('송도청 전용 아카이브입니다'), findsOneWidget);
    expect(find.text('파일 선택'), findsNothing);
  });

  uiTest('올리기 창에서 행사와 연도를 정해 올린다', (tester) async {
    await start(tester);
    await shot('3-archive');
    final dir = Directory.systemTemp.createTempSync('zakar-ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/a.pdf').writeAsBytesSync([1, 2, 3]);
    File('${dir.path}/b.exe').writeAsBytesSync([1]);
    UploadPlan? plan;
    showDialog<UploadPlan>(
      context: tester.element(find.text('파일 선택')),
      builder: (_) => UploadDialog(paths: [dir.path], events: auth.archive.events),
    ).then((value) => plan = value);
    await settle(tester);
    expect(find.text('1개를 원본 화질로 올립니다.'), findsOneWidget);
    expect(find.textContaining('빈 파일 1개는 뺐습니다'), findsOneWidget);
    await tester.tap(find.text('있는 행사에 더하기'));
    await settle(tester);
    await tester.tap(find.text('2025 · 체육대회'));
    await settle(tester);
    expect(find.text('송도청 드라이브 / ZAKAR 사진 / 2025 / 체육대회'), findsOneWidget);
    await shot('4-upload');
    await tester.tap(find.text('원본 1개 올리기'));
    await settle(tester);
    expect((plan!.name, plan!.year), ('체육대회', 2025));
    await tester.runAsync(() => auth.archive.upload([...plan!.files, File('${dir.path}/gone.pdf')], plan!.name, plan!.year));
    await settle(tester);
    expect(find.text('올리지 못한 항목이 있습니다'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    await shot('5-result');
  });

  uiTest('행사를 열어 고르고, 크게 보고, 넘긴다', (tester) async {
    await start(tester);
    await tester.tap(find.text('여름 수련회'));
    await settle(tester);
    expect(find.text('모두 저장'), findsOneWidget);
    await tester.tap(find.byTooltip('IMG_0012.HEIC'));
    await tester.pump();
    expect(find.text('1개 저장'), findsOneWidget);
    await shot('6-event');
    server.mode = 'image';
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
    await tester.tap(find.byTooltip('단체사진.jpg'));
    await tester.tap(find.byTooltip('단체사진.jpg'));
    await settle(tester);
    expect(find.byType(FileViewer), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await shot('7-viewer');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('2 / 4'), findsOneWidget);
    expect(find.textContaining('기본 앱으로 열어 주세요'), findsOneWidget);
    await shot('8-heic');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(FileViewer), findsNothing);
  });

  uiTest('Windows에서 글자를 크게 써도 넘치지 않는다', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester);
    showDialog<UploadPlan>(
      context: tester.element(find.text('파일 선택')),
      builder: (_) => UploadDialog(paths: const [], events: auth.archive.events),
    );
    await settle(tester);
    expect(find.text('올릴 수 있는 파일이 없습니다.'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await settle(tester);
    await tester.tap(find.text('여름 수련회'));
    await settle(tester);
    expect(find.text('모두 저장'), findsOneWidget);
  });

  uiTest('좁은 창에서도 넘치지 않고, 로그아웃하면 열린 화면이 닫힌다', (tester) async {
    await start(tester, size: const Size(640, 480));
    await tester.scrollUntilVisible(find.text('여름 수련회'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('여름 수련회'));
    await settle(tester);
    expect(find.text('모두 저장'), findsOneWidget);
    await tester.runAsync(auth.signOut);
    await settle(tester);
    expect(find.widgetWithText(FilledButton, '로그인'), findsOneWidget);
  });
}
