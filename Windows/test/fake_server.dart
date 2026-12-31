import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:zakar_windows/auth.dart';

class MemoryStore implements SessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> delete() async => value = null;
}

/// Firebase와 드라이브 서버 흉내. 실제 계정과 드라이브는 쓰지 않는다.
class FakeServer {
  FakeServer._(this._server);
  final HttpServer _server;
  String mode = 'ok', status = 'approved', uid = 'u1', department = '송도청';
  int drops = 0, sending = 0, mostAtOnce = 0;
  Duration putDelay = Duration.zero;
  final List<String> log = [];
  final Map<String, Map<String, dynamic>> uploads = {};
  List<Map<String, dynamic>> files = [];
  List<int> thumbnail = [];
  List<Map<String, dynamic>> events = [];

  String get url => 'http://127.0.0.1:${_server.port}';
  AuthService auth(MemoryStore store) =>
      AuthService(store: store, identityUrl: '$url/id', tokenUrl: '$url/token', firestoreUrl: '$url/fs', driveUrl: '$url/drive');
  Future<void> close() => _server.close(force: true);

  static Future<FakeServer> start() async {
    final server = FakeServer._(await HttpServer.bind('127.0.0.1', 0));
    server._server.listen(server._handle);
    return server;
  }

  Future<void> _handle(HttpRequest q) async {
    final path = q.uri.path, bearer = q.headers.value('authorization');
    void send(int code, Object body) {
      q.response
        ..statusCode = code
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      q.response.close();
    }

    void fail(int code, String message, [String s = '']) => send(code, {'error': {'message': message, 'status': s}});

    if (path.startsWith('/put/')) {
      if (drops > 0) {
        drops--;
        final socket = await q.response.detachSocket(writeHeaders: false);
        return socket.destroy();
      }
      if (++sending > mostAtOnce) mostAtOnce = sending;
      final digest = await sha256.bind(q).first;
      await Future<void>.delayed(putDelay);
      sending--;
      uploads[path.substring(5)]!.addAll({'sha': '$digest', 'length': q.contentLength, 'leaked': bearer != null});
      return send(200, {});
    }
    final text = await utf8.decodeStream(q);
    log.add('${q.method} $path ${bearer ?? ''}'.trim());
    if (path.startsWith('/id/')) {
      if (mode == 'badpw') return fail(400, 'INVALID_LOGIN_CREDENTIALS');
      return send(200, {'localId': uid, 'idToken': 'id-$uid', 'refreshToken': 'r-$uid', 'expiresIn': '60'});
    }
    if (path.startsWith('/token/')) {
      if (mode == 'expired') return fail(400, 'TOKEN_EXPIRED');
      return send(200, {'id_token': 'new-$uid', 'refresh_token': 'r2-$uid', 'expires_in': '3600'});
    }
    if (path.endsWith('/departments')) {
      return send(200, {'documents': [for (final d in ['송도청', '기자부']) {'fields': {'name': {'stringValue': d}}}]});
    }
    if (path.endsWith('/users')) return mode == 'docfail' ? fail(403, 'no', 'PERMISSION_DENIED') : send(200, {});
    if (path.contains('/users/')) {
      if (mode == 'server') return fail(500, 'x');
      return send(200, {'fields': {
        'name': {'stringValue': '홍길동'}, 'email': {'stringValue': 'a@b.c'},
        'status': {'stringValue': status}, 'department': {'stringValue': department},
      }});
    }
    if (path == '/drive/events' && q.method == 'GET') return send(200, {'events': events});
    if (path == '/drive/events') return send(200, {'event': {'id': 'e1', ...jsonDecode(text) as Map}});
    if (path == '/drive/uploads') {
      if (mode == 'full') return send(507, {'message': '드라이브 용량이 부족합니다.'});
      final body = jsonDecode(text) as Map<String, dynamic>;
      if (uploads.values.any((u) => u['filename'] == body['filename'] && u['size'] == body['size'] && u['sha'] != null)) {
        return send(200, {'uploadUrl': null});
      }
      final id = 'f${uploads.length + 1}';
      uploads[id] = body;
      return send(200, {'uploadUrl': '$url/put/$id'});
    }
    if (q.method == 'DELETE') {
      final id = q.uri.pathSegments.last;
      if (mode == 'nodelete') return send(502, {'message': '드라이브가 응답하지 않습니다.'});
      files = [for (final f in files) if (f['id'] != id) f];
      return send(200, {'deleted': true});
    }
    if (path == '/drive/files') {
      final second = q.uri.queryParameters['pageToken'] != null;
      return send(200, {'files': mode == 'paged' ? [files[second ? 1 : 0]] : files, 'nextPageToken': mode == 'paged' && !second ? 'p2' : null});
    }
    if (path.endsWith('/thumbnail') || path.endsWith('/content')) {
      q.response.add(path.endsWith('/thumbnail') || mode == 'image' ? thumbnail : List.filled(mode == 'short' ? 10 : 1000, 7));
      await q.response.close();
      return;
    }
    send(404, {'message': '없는 주소'});
  }
}
