import 'dart:ui';

import 'package:flutter/material.dart';

import 'archive_page.dart';
import 'auth.dart';
import 'login_page.dart';
import 'theme.dart';
import 'viewer.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  clearViewCache();
  runApp(ZakarApp(auth: AuthService()..restore()));
}

class ZakarApp extends StatefulWidget {
  const ZakarApp({super.key, required this.auth});
  final AuthService auth;

  @override
  State<ZakarApp> createState() => _ZakarAppState();
}

class _ZakarAppState extends State<ZakarApp> {
  final _navigator = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _lifecycle;
  String? _userId;

  @override
  void initState() {
    super.initState();
    _userId = widget.auth.user?.id;
    widget.auth.addListener(_closePagesOnAccountChange);
    _lifecycle = AppLifecycleListener(
      onResume: widget.auth.refreshUser, // 창으로 돌아올 때마다 승인 상태를 다시 확인한다
      onExitRequested: _confirmExit,
    );
  }

  @override
  void dispose() {
    widget.auth.removeListener(_closePagesOnAccountChange);
    _lifecycle.dispose();
    super.dispose();
  }

  /// 로그아웃하면 앞사람이 열어 둔 행사 화면과 창을 남기지 않는다.
  void _closePagesOnAccountChange() {
    if (_userId == widget.auth.user?.id) return;
    _userId = widget.auth.user?.id;
    _navigator.currentState?.popUntil((route) => route.isFirst);
  }

  Future<AppExitResponse> _confirmExit() async {
    final context = _navigator.currentContext;
    if (!widget.auth.archive.isUploading || context == null) return AppExitResponse.exit;
    final quit = await confirm(
      context, title: '아직 올리는 중입니다', message: '지금 끄면 남은 파일은 올라가지 않습니다.', action: '종료',
    );
    return quit ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ZAKAR',
    navigatorKey: _navigator,
    theme: zakarTheme,
    debugShowCheckedModeBanner: false,
    home: ListenableBuilder(
      listenable: widget.auth,
      builder: (context, _) => switch (widget.auth.state) {
        AuthState.loading => const Scaffold(body: Center(child: CircularProgressIndicator())),
        AuthState.signedOut => LoginPage(auth: widget.auth),
        AuthState.pending || AuthState.rejected => PendingPage(auth: widget.auth),
        AuthState.approved => ArchivePage(key: ValueKey(widget.auth.user!.id), auth: widget.auth),
      },
    ),
  );
}
