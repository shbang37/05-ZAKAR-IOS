import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 사용자에게 그대로 보여 줄 수 있는 오류.
class AppError implements Exception {
  AppError(this.message, {this.status = 0, this.code = ''});
  final String message;
  final int status;
  final String code;

  /// 다음 파일을 시도해도 똑같이 실패할 오류 (로그인·권한·폴더 공개·용량 부족)
  bool get stopsQueue => const [401, 403, 503, 507].contains(status);

  @override
  String toString() => message;
}

String describe(Object error) => switch (error) {
  AppError e => e.message,
  SocketException() || HttpException() || TimeoutException() || HandshakeException() =>
    '인터넷 연결이 끊겼습니다. 연결을 확인하고 다시 시도해 주세요.',
  FileSystemException() => '파일을 읽거나 쓰지 못했습니다. 파일이 옮겨졌거나 다른 프로그램이 쓰고 있을 수 있습니다.',
  _ => '알 수 없는 오류가 났습니다.',
};

bool isOffline(Object error) =>
    error is SocketException || error is HttpException || error is TimeoutException || error is HandshakeException;

HttpClient newHttpClient() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 20)
  ..maxConnectionsPerHost = 8;

/// 앱 전체가 함께 쓴다. 시험에서만 바꾼다.
HttpClient httpClient = newHttpClient();

/// JSON 요청. 실패 응답이면 [onError]가 만든 오류를 던진다.
Future<Map<String, dynamic>> sendJson(
  String method,
  Uri url, {
  Object? body,
  String? form,
  String? token,
  required AppError Function(int status, Map<String, dynamic> json) onError,
}) async {
  final request = await httpClient.openUrl(method, url);
  if (token != null) request.headers.set('authorization', 'Bearer $token');
  if (body != null) {
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(body)));
  } else if (form != null) {
    request.headers.set('content-type', 'application/x-www-form-urlencoded');
    request.add(utf8.encode(form));
  }
  final response = await request.close().timeout(const Duration(seconds: 60));
  final text = await utf8.decodeStream(response).timeout(const Duration(seconds: 60));
  Map<String, dynamic> json = {};
  try {
    json = jsonDecode(text) as Map<String, dynamic>;
  } catch (_) {}
  if (response.statusCode != 200) throw onError(response.statusCode, json);
  return json;
}
