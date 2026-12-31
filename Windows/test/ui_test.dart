import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zakar_windows/auth.dart';
import 'package:zakar_windows/library.dart';
import 'package:zakar_windows/main.dart';
import 'package:zakar_windows/native.dart';
import 'package:zakar_windows/net.dart';
import 'package:zakar_windows/upload_dialog.dart';
import 'package:zakar_windows/viewer.dart';

import 'fake_server.dart';
import 'pictures.dart';

/// ZAKAR_SHOTS=1 과 --update-goldens 로 돌리면 test/shots/ 에 화면 그림을 만든다 (맥 전용, 커밋하지 않음).
final _shots = Platform.environment['ZAKAR_SHOTS'] != null;

void main() {
  late FakeServer server;
  late AuthService auth;
  late Library library;
  late Directory home;

  setUp(() => Native.instance = FakeNative());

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

  Future<void> start(WidgetTester tester, {bool signIn = true, bool archive = true, List<String> folders = const [], Size size = const Size(1200, 820)}) async {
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
    home = Directory.systemTemp.createTempSync('zakar-home');
    addTearDown(() => tester.runAsync(() => removeTemp(home)));
    library = Library(store: home);
    if (folders.isNotEmpty) {
      await tester.runAsync(() async {
        await library.load();
        folders.forEach(library.addFolder);
        while (library.isScanning || library.isAnalyzing) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
    }
    await tester.pumpWidget(ZakarApp(auth: auth, library: library));
    if (_shots) await tester.runAsync(() => precacheImage(const AssetImage('assets/icon.png'), tester.element(find.byType(Scaffold).first)));
    await settle(tester);
    if (!signIn || !archive) return;
    await tester.tap(find.byIcon(Icons.inventory_2_outlined));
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
    expect(find.text('정리할 사진 폴더를 골라 주세요'), findsOneWidget);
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
    addTearDown(() => tester.runAsync(() => removeTemp(dir)));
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

  uiTest('내가 올린 자료만 골라 지우고, 실패하면 남는다', (tester) async {
    await start(tester, size: const Size(640, 480));
    server.files.firstWhere((f) => f['name'] == 'IMG_0012.HEIC')['canDelete'] = true;
    await tester.scrollUntilVisible(find.text('여름 수련회'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('여름 수련회'));
    await settle(tester);
    await tester.tap(find.byTooltip('단체사진.jpg'));
    await tester.pump();
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '0개 지우기')).onPressed, isNull);
    await tester.tap(find.byTooltip('IMG_0012.HEIC'));
    await tester.pump();
    server.mode = 'nodelete';
    await tester.tap(find.text('1개 지우기'));
    await settle(tester);
    expect(find.text('1개를 지울까요?'), findsOneWidget);
    await shot('6-delete');
    await tester.tap(find.widgetWithText(TextButton, '지우기'));
    await settle(tester);
    expect(find.text('모두 지우지 못했습니다'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await settle(tester);
    expect(find.byTooltip('IMG_0012.HEIC'), findsOneWidget);
    server.mode = 'ok';
    await tester.tap(find.text('1개 지우기'));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, '지우기'));
    await settle(tester);
    expect(find.byTooltip('IMG_0012.HEIC'), findsNothing);
    expect(find.byTooltip('단체사진.jpg'), findsOneWidget);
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
    await tester.scrollUntilVisible(find.text('여름 수련회'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('여름 수련회'));
    await settle(tester);
    expect(find.text('모두 저장'), findsOneWidget);
    await tester.runAsync(auth.signOut);
    await settle(tester);
    expect(find.widgetWithText(FilledButton, '로그인'), findsOneWidget);
  });
  // ── 정리 ────────────────────────────────────────

  Future<Directory> album(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('zakar-photos');
    addTearDown(() => tester.runAsync(() => removeTemp(dir)));
    await tester.runAsync(() => makeAlbum(dir));
    return dir;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool ctrl = false}) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  uiTest('처음에는 폴더를 고르게 한다', (tester) async {
    Native.instance = FakeNative(home: Directory.systemTemp);
    await start(tester, archive: false);
    expect(find.text('‘사진’ 폴더로 시작'), findsOneWidget);
    await shot('10-first');
  });

  uiTest('격자에서 고르고, 리뷰에서 자판으로 정리하고, 되돌린다', (tester) async {
    final dir = await album(tester);
    await start(tester, archive: false, folders: [dir.path]);
    expect(find.text('10장'), findsOneWidget);
    await shot('11-grid');
    // 빈 곳에서 끌어 범위로 고른다
    final gesture = await tester.startGesture(const Offset(1190 - 20, 700), kind: PointerDeviceKind.mouse);
    await gesture.moveTo(const Offset(900, 300));
    await gesture.moveTo(const Offset(262, 80));
    await gesture.up();
    await tester.pump();
    expect(find.text('10장 선택'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('10장 선택'), findsNothing);

    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('자판으로 빠르게 고르기'), findsOneWidget);
    await shot('12-guide');
    await press(tester, LogicalKeyboardKey.arrowUp); // 안내를 닫기만 한다
    expect(library.trashCount, 0);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(library.trashCount, 1);
    expect(find.text('2 / 10'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyF);
    expect(library.favoritePhotos.single.id, library.photos[1].id);
    await shot('13-review');
    await press(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    await press(tester, LogicalKeyboardKey.keyZ, ctrl: true);
    expect((library.trashCount, library.favorites.length), (0, 0));
    expect(find.text('1 / 10'), findsOneWidget); // 되돌린 사진으로 돌아온다
    await press(tester, LogicalKeyboardKey.keyY, ctrl: true);
    expect(library.trashCount, 1);
    await press(tester, LogicalKeyboardKey.space);
    expect(find.byTooltip('닫기 (Esc)'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowUp); // 확대 중에는 뒤쪽이 키를 받지 않는다
    expect(library.trashCount, 1);
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('모든 사진'), findsNWidgets(2));
    expect(find.text('1장 선택'), findsOneWidget);
  });

  uiTest('유사 그룹에서 대표만 남기고, 휴지통에서 복원하고 비운다', (tester) async {
    final dir = await album(tester);
    final native = FakeNative(home: dir);
    Native.instance = native;
    await start(tester, archive: false, folders: [dir.path]);
    await tester.tap(find.text('유사 그룹'));
    await settle(tester);
    expect(find.text('그룹 1 / 2'), findsOneWidget);
    expect(find.text('대표'), findsOneWidget);
    expect(find.text('삭제 예정'), findsNWidgets(3));
    await shot('14-compare');
    await press(tester, LogicalKeyboardKey.enter);
    expect(library.trashCount, 3);
    expect(find.text('그룹 2 / 2'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyS);
    expect(find.text('마지막 그룹까지 봤어요'), findsOneWidget);
    await shot('15-finished');
    await tester.tap(find.text('휴지통 보기'));
    await settle(tester);
    await shot('16-trash');
    await tester.tap(find.widgetWithText(FilledButton, '복원').first);
    await settle(tester);
    expect(library.trashCount, 2);
    await tester.tap(find.text('비우기'));
    await settle(tester);
    expect(find.text('2장을 Windows 휴지통으로 보낼까요?'), findsOneWidget);
    await tester.tap(find.text('2장 보내기'));
    await settle(tester);
    expect(native.recycled.length, 2);
    expect((library.trashCount, library.photos.length), (0, 8));
    expect(library.undo.undo(), null);
  });

  uiTest('앨범을 만들고 끌어다 넣고, 드라이브 올리기로 잇는다', (tester) async {
    final dir = await album(tester);
    await start(tester, archive: false, folders: [dir.path]);
    await press(tester, LogicalKeyboardKey.keyN, ctrl: true);
    await tester.enterText(find.byType(TextField), '여름 수련회');
    await tester.tap(find.text('만들기'));
    await settle(tester);
    await press(tester, LogicalKeyboardKey.keyA, ctrl: true);
    expect(find.text('10장 선택'), findsOneWidget);
    final drag = await tester.startGesture(const Offset(330, 160), kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(-20, 5));
    await tester.pump();
    expect(find.text('사진 10장'), findsOneWidget);
    await drag.moveTo(tester.getCenter(find.text('여름 수련회')));
    await tester.pump();
    await drag.up();
    await settle(tester);
    expect(library.albumPhotos(library.albums.single).length, 10);
    await press(tester, LogicalKeyboardKey.digit1, ctrl: true);
    await shot('17-album');
    await tester.tap(find.text('모두 드라이브에 올리기'));
    await settle(tester);
    expect(find.text('10개를 원본 화질로 올립니다.'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '여름 수련회');
    await tester.tap(find.text('취소'));
    await settle(tester);
    await press(tester, LogicalKeyboardKey.digit1, ctrl: true); // 창을 닫은 뒤에도 키가 산다
  });

  // 1366x768 노트북을 125%·150%로 쓸 때의 창 크기를 함께 본다
  for (final (name, size, scale) in [
    ('좁은 창', const Size(640, 480), 1.0), ('큰 글자', const Size(900, 640), 1.5), ('노트북125', const Size(1093, 560), 1.0), ('노트북150', const Size(911, 460), 1.0),
  ]) {
    uiTest('정리 화면이 넘치지 않는다: $name', (tester) async {
      final dir = await album(tester);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(tester, archive: false, folders: [dir.path], size: size);
      library.createAlbum('여름 수련회');
      await press(tester, LogicalKeyboardKey.keyA, ctrl: true);
      await shot('18-$name-1격자');
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await shot('18-$name-2보기');
      await tester.tap(find.byIcon(Icons.filter_none).first);
      await settle(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await shot('18-$name-3비교');
      expect(find.byIcon(Icons.delete_outline).hitTestable(), findsOneWidget); // 휴지통은 늘 보인다
      for (final icon in [Icons.favorite_border, Icons.delete_outline, Icons.inventory_2_outlined]) {
        await tester.tap(find.byIcon(icon).first);
        await settle(tester);
        if (icon == Icons.delete_outline) await shot('18-$name-4휴지통');
      }
      await press(tester, LogicalKeyboardKey.f1);
      expect(find.text('단축키'), findsOneWidget);
    });
  }
}
