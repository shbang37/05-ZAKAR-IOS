import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'archive.dart';
import 'config.dart';
import 'drive_client.dart';
import 'net.dart';

enum AuthState { loading, signedOut, pending, rejected, approved }

class ZakarUser {
  ZakarUser({required this.id, required this.email, required this.name, required this.department, required this.status});
  final String id, email, name, department, status;

  Map<String, String> toJson() => {'id': id, 'email': email, 'name': name, 'department': department, 'status': status};
  static ZakarUser fromJson(Map<String, dynamic> j) => ZakarUser(
    id: j['id'], email: j['email'], name: j['name'], department: j['department'], status: j['status'],
  );
}

abstract class SessionStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

/// Windows 사용자 계정으로 암호화해 저장한다. 비밀번호는 저장하지 않는다.
class SecureSessionStore implements SessionStore {
  static const _storage = FlutterSecureStorage();
  static const _key = 'zakar.session';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> delete() => _storage.delete(key: _key);
}

/// iPhone·Mac과 같은 ZAKAR 계정 로그인 (Firebase REST).
class AuthService extends ChangeNotifier {
  AuthService({
    SessionStore? store,
    this.identityUrl = 'https://identitytoolkit.googleapis.com/v1',
    this.tokenUrl = 'https://securetoken.googleapis.com/v1',
    this.firestoreUrl = 'https://firestore.googleapis.com/v1',
    this.driveUrl = driveBaseUrl,
  }) : _store = store ?? SecureSessionStore() {
    archive = _makeArchive();
  }

  final SessionStore _store;
  final String identityUrl, tokenUrl, firestoreUrl, driveUrl;

  AuthState state = AuthState.loading;
  ZakarUser? user;
  bool isBusy = false;
  String? error;

  /// 로그인한 사람마다 새로 만든다 — 앞사람의 업로드 목록이 다음 사람에게 넘어가지 않게.
  late Archive archive;

  /// 화면 안내용. 실제 허용 여부는 서버가 다시 확인한다.
  bool get canArchive =>
      state == AuthState.approved && const ['송도청', 'songdo'].contains(user?.department);

  String? _refreshToken;
  String? _idToken;
  DateTime _expires = DateTime(0);
  Future<String>? _refreshing;

  String get _documents => '$firestoreUrl/projects/$firebaseProjectId/databases/(default)/documents';

  // ── 시작 · 로그인 · 가입 ──────────────────────────────

  Future<void> restore() async {
    try {
      final saved = await _store.read();
      if (saved != null) {
        final json = jsonDecode(saved) as Map<String, dynamic>;
        _refreshToken = json['refreshToken'] as String;
        _apply(ZakarUser.fromJson(json['user'] as Map<String, dynamic>));
        unawaited(refreshUser());
        return;
      }
    } catch (_) {
      // 저장된 정보가 깨졌으면 다시 로그인하게 한다.
      _refreshToken = null;
      user = null;
    }
    state = AuthState.signedOut;
    notifyListeners();
  }

  Future<void> signIn(String email, String password) => _perform(() async {
    final reply = await _account('signInWithPassword', {'email': email, 'password': password, 'returnSecureToken': true});
    await _start(reply, await _fetchUser(reply['localId'] as String, reply['idToken'] as String));
  });

  Future<void> signUp(String email, String password, String name, String department) => _perform(() async {
    final reply = await _account('signUp', {'email': email, 'password': password, 'returnSecureToken': true});
    final created = ZakarUser(
      id: reply['localId'] as String, email: email, name: name, department: department, status: 'pending',
    );
    try {
      await _createUser(created, reply['idToken'] as String);
    } catch (_) {
      // 신청 정보 없이 계정만 남으면 같은 이메일로 다시 신청할 수 없다.
      try {
        await _account('delete', {'idToken': reply['idToken']});
      } catch (_) {}
      rethrow;
    }
    await _start(reply, created);
  });

  Future<void> signOut({String? message}) async {
    _refreshToken = null;
    _idToken = null;
    user = null;
    state = AuthState.signedOut;
    error = message;
    archive = _makeArchive();
    notifyListeners();
    await _store.delete();
  }

  /// 승인 상태를 다시 읽는다. 인터넷이 없거나 서버 오류면 마지막 상태를 그대로 둔다.
  Future<void> refreshUser() async {
    final uid = user?.id;
    if (uid == null) return;
    try {
      final latest = await _fetchUser(uid, await idToken(uid));
      if (user?.id != uid) return;
      _apply(latest);
      await _save();
    } on AppError catch (e) {
      if (user?.id == uid && const ['signed_out', 'disabled', 'no_record'].contains(e.code)) {
        await signOut(message: e.message);
      }
    } catch (_) {}
  }

  Future<List<String>> departments() async {
    final json = await sendJson('GET', Uri.parse('$_documents/departments?key=$firebaseApiKey'), onError: _failure);
    final names = [
      for (final doc in json['documents'] as List? ?? []) ?_string(doc as Map<String, dynamic>, 'name'),
    ];
    return names..sort();
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  // ── 토큰 ─────────────────────────────────────────

  /// 요청한 사람이 아직 로그인해 있을 때만 토큰을 준다.
  Future<String> idToken(String uid) async {
    if (user?.id != uid || _refreshToken == null) throw _signedOut();
    final current = _idToken;
    if (current != null && _expires.isAfter(DateTime.now().add(const Duration(minutes: 2)))) return current;
    return _refreshing ??= _refresh(uid).whenComplete(() => _refreshing = null);
  }

  Future<String> _refresh(String uid) async {
    final json = await sendJson(
      'POST', Uri.parse('$tokenUrl/token?key=$firebaseApiKey'),
      form: 'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(_refreshToken!)}',
      onError: _failure,
    );
    if (user?.id != uid) throw _signedOut();
    final token = json['id_token'] as String;
    _setToken(token, json['expires_in']);
    if (json['refresh_token'] != _refreshToken) {
      _refreshToken = json['refresh_token'] as String;
      await _save();
    }
    return token;
  }

  void _setToken(String token, Object? seconds) {
    _idToken = token;
    _expires = DateTime.now().add(Duration(seconds: int.tryParse('$seconds') ?? 3600));
  }

  // ── 상태 ─────────────────────────────────────────

  Future<void> _perform(Future<void> Function() work) async {
    if (isBusy) return;
    isBusy = true;
    error = null;
    notifyListeners();
    try {
      await work();
    } catch (e) {
      error = describe(e);
    }
    isBusy = false;
    notifyListeners();
  }

  Future<void> _start(Map<String, dynamic> reply, ZakarUser signedIn) async {
    _refreshToken = reply['refreshToken'] as String;
    _setToken(reply['idToken'] as String, reply['expiresIn']);
    _apply(signedIn);
    await _save();
  }

  void _apply(ZakarUser latest) {
    final changed = user?.id != latest.id;
    user = latest;
    state = switch (latest.status) {
      'approved' => AuthState.approved,
      'rejected' => AuthState.rejected,
      _ => AuthState.pending,
    };
    if (changed) archive = _makeArchive();
    notifyListeners();
  }

  Future<void> _save() async {
    if (user == null || _refreshToken == null) return;
    try {
      await _store.write(jsonEncode({'refreshToken': _refreshToken, 'user': user!.toJson()}));
    } catch (e) {
      debugPrint('로그인 정보를 저장하지 못함: ${e.runtimeType}');
    }
  }

  Archive _makeArchive() {
    final uid = user?.id;
    return Archive(DriveClient(baseUrl: driveUrl, token: () async {
      if (uid == null) throw _signedOut();
      return idToken(uid);
    }));
  }

  // ── Firebase REST ─────────────────────────────────

  Future<Map<String, dynamic>> _account(String action, Map<String, Object?> body) =>
      sendJson('POST', Uri.parse('$identityUrl/accounts:$action?key=$firebaseApiKey'), body: body, onError: _failure);

  Future<ZakarUser> _fetchUser(String uid, String token) async {
    final doc = await sendJson('GET', Uri.parse('$_documents/users/$uid'), token: token, onError: _failure);
    final email = _string(doc, 'email'), name = _string(doc, 'name'), status = _string(doc, 'status');
    if (email == null || name == null || status == null) throw _noRecord();
    return ZakarUser(id: uid, email: email, name: name, department: _string(doc, 'department') ?? '', status: status);
  }

  Future<void> _createUser(ZakarUser u, String token) => sendJson(
    'POST', Uri.parse('$_documents/users?documentId=${u.id}'), token: token, onError: _failure,
    body: {
      'fields': {
        'email': {'stringValue': u.email}, 'name': {'stringValue': u.name},
        'department': {'stringValue': u.department}, 'role': {'stringValue': 'member'},
        'status': {'stringValue': 'pending'},
        'requestedAt': {'timestampValue': DateTime.now().toUtc().toIso8601String()},
      },
    },
  );

  static String? _string(Map<String, dynamic> doc, String key) => (doc['fields'] as Map?)?[key]?['stringValue'] as String?;

  static AppError _signedOut() => AppError('로그인이 만료되었습니다. 다시 로그인해 주세요.', status: 401, code: 'signed_out');
  static AppError _noRecord() => AppError('가입 신청 정보를 찾지 못했습니다. 관리자에게 알려 주세요.', code: 'no_record');

  static AppError _failure(int status, Map<String, dynamic> json) {
    final detail = json['error'];
    if (status == 404 && detail is Map && detail['status'] == 'NOT_FOUND') return _noRecord();
    // 코드 뒤에 " : 설명"이 붙어 오기도 한다.
    final code = detail is Map ? '${detail['message']}'.split(' ').first : '';
    return switch (code) {
      'TOKEN_EXPIRED' || 'INVALID_REFRESH_TOKEN' || 'USER_NOT_FOUND' => _signedOut(),
      'USER_DISABLED' => AppError('사용이 중지된 계정입니다. 관리자에게 문의해 주세요.', status: 401, code: 'disabled'),
      'INVALID_LOGIN_CREDENTIALS' || 'EMAIL_NOT_FOUND' || 'INVALID_PASSWORD' => AppError('이메일이나 비밀번호가 올바르지 않습니다.'),
      'INVALID_EMAIL' => AppError('올바른 이메일 형식이 아닙니다.'),
      'EMAIL_EXISTS' => AppError('이미 등록된 이메일입니다. 로그인해 주세요.'),
      'WEAK_PASSWORD' => AppError('비밀번호는 6자 이상이어야 합니다.'),
      'TOO_MANY_ATTEMPTS_TRY_LATER' => AppError('여러 번 실패해 잠시 막혔습니다. 조금 뒤에 다시 시도해 주세요.'),
      _ => AppError('로그인 서버에서 오류가 났습니다. ($status)'),
    };
  }
}
