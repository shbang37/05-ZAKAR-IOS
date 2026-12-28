import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'auth.dart';
import 'theme.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.auth});
  final AuthService auth;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController(), _password = TextEditingController();
  final _confirmation = TextEditingController(), _name = TextEditingController();
  bool _signingUp = false, _loadingDepartments = false;
  List<String> _departments = [];
  String? _department;

  List<TextEditingController> get _fields => [_email, _password, _confirmation, _name];

  @override
  void initState() {
    super.initState();
    for (final field in _fields) {
      field.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  bool get _isValid =>
      _email.text.contains('@') && _password.text.length >= 6 &&
      (!_signingUp || (_name.text.trim().isNotEmpty && _department != null && _password.text == _confirmation.text));

  void _submit() {
    if (!_isValid || widget.auth.isBusy) return;
    final email = _email.text.trim();
    _signingUp
        ? widget.auth.signUp(email, _password.text, _name.text.trim(), _department!)
        : widget.auth.signIn(email, _password.text);
  }

  Future<void> _loadDepartments() async {
    if (_loadingDepartments || _departments.isNotEmpty) return;
    setState(() => _loadingDepartments = true);
    var names = <String>[];
    try {
      names = await widget.auth.departments();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _departments = names;
      _loadingDepartments = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final mismatch = _signingUp && _confirmation.text.isNotEmpty && _password.text != _confirmation.text;
    final message = widget.auth.error ?? (mismatch ? '비밀번호가 서로 다릅니다.' : null);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: SizedBox(
            width: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.asset('assets/icon.png', width: 84))),
                const SizedBox(height: 14),
                Text('ZAKAR', style: text.headlineSmall, textAlign: TextAlign.center),
                Text('교회 공동체의 소중한 순간을 함께 기록합니다', style: text.bodySmall, textAlign: TextAlign.center),
                const SizedBox(height: 28),
                if (_signingUp) ...[
                  _field(_name, '이름 (실명)'),
                  _departmentField(),
                  const SizedBox(height: 12),
                ],
                _field(_email, '이메일', autofocus: true),
                _field(_password, '비밀번호 (6자 이상)', secret: true),
                if (_signingUp) _field(_confirmation, '비밀번호 확인', secret: true),
                if (message != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(message, style: const TextStyle(color: C.destructive)),
                  ),
                FilledButton(
                  onPressed: _isValid && !widget.auth.isBusy ? _submit : null,
                  child: widget.auth.isBusy
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(_signingUp ? '승인 요청하기' : '로그인'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () {
                    setState(() => _signingUp = !_signingUp);
                    widget.auth.clearError();
                    if (_signingUp) _loadDepartments();
                  },
                  child: Text(_signingUp ? '이미 계정이 있습니다 — 로그인' : '처음이신가요? — 동역자 등록'),
                ),
                Text(
                  _signingUp ? '관리자 승인이 끝나면 쓸 수 있습니다.' : '휴대폰 ZAKAR와 같은 계정을 씁니다.\n비밀번호를 잊으셨나요? 관리자에게 문의해 주세요.',
                  style: text.bodySmall, textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => launchUrl(Uri.parse('https://shbang37.github.io/zakar-privacy/')),
                  child: const Text('개인정보 처리방침'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController controller, String label, {bool secret = false, bool autofocus = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller, obscureText: secret, autofocus: autofocus, autocorrect: false,
      enableSuggestions: !secret, onSubmitted: (_) => _submit(),
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget _departmentField() {
    if (_departments.isEmpty) {
      return OutlinedButton(
        onPressed: _loadingDepartments ? null : _loadDepartments,
        child: Text(_loadingDepartments ? '부서 목록을 불러오는 중…' : '부서 목록을 불러오지 못했습니다 — 다시 시도'),
      );
    }
    return DropdownButtonFormField<String>(
      initialValue: _department,
      isExpanded: true,
      decoration: const InputDecoration(labelText: '부서'),
      items: [for (final d in _departments) DropdownMenuItem(value: d, child: Text(d))],
      onChanged: (value) => setState(() => _department = value),
    );
  }
}

class PendingPage extends StatelessWidget {
  const PendingPage({super.key, required this.auth});
  final AuthService auth;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final rejected = auth.state == AuthState.rejected;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(rejected ? Icons.person_off_outlined : Icons.hourglass_empty, size: 48, color: C.accent),
            const SizedBox(height: 16),
            Text(rejected ? '승인되지 않은 계정입니다' : '승인을 기다리고 있습니다', style: text.titleLarge),
            const SizedBox(height: 6),
            Text(rejected ? '자세한 내용은 관리자에게 문의해 주세요.' : '관리자가 승인하면 ZAKAR를 쓸 수 있습니다. 급하면 담당자에게 직접 알려 주세요.', style: text.bodySmall),
            Text(auth.user?.email ?? '', style: text.bodySmall),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                if (!rejected) FilledButton(onPressed: auth.refreshUser, child: const Text('승인 확인')),
                OutlinedButton(onPressed: auth.signOut, child: const Text('로그아웃')),
              ],
            ),
            const SizedBox(height: 12),
            Text('계정 삭제는 휴대폰 앱의 내 정보에서 할 수 있습니다.', style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
