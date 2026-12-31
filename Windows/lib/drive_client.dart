import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'files.dart';
import 'net.dart';

class ChurchEvent {
  ChurchEvent(this.id, this.name, this.year);
  final String id, name;
  final int year;
  static ChurchEvent fromJson(Map<String, dynamic> j) => ChurchEvent(j['id'], j['name'], j['year']);
}

class ChurchFile {
  ChurchFile({required this.id, required this.name, required this.contentType, required this.size, required this.hasThumbnail, this.canDelete = false});
  final String id, name, contentType;
  final int size;
  final bool hasThumbnail;

  /// 올린 사람과 관리자만 true
  final bool canDelete;
  bool get isVideo => contentType.startsWith('video/');
  bool get isImage => contentType.startsWith('image/');

  /// Windows에서 앱이 바로 그릴 수 있는 형식. 아이폰의 HEIC 등은 기본 앱으로 연다.
  bool get isViewable => const ['image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/bmp'].contains(contentType);

  static ChurchFile fromJson(Map<String, dynamic> j) => ChurchFile(
    id: j['id'], name: j['name'], contentType: j['contentType'], size: j['size'], hasThumbnail: j['hasThumbnail'],
    canDelete: j['canDelete'] == true,
  );
}

/// 송도청 드라이브 서버(Backend/) 통신. 구글 권한은 서버만 갖고, 앱은 ZAKAR 로그인 토큰만 보낸다.
class DriveClient {
  DriveClient({required this.baseUrl, required this.token});
  final String baseUrl;
  final Future<String> Function() token;

  Future<List<ChurchEvent>> events() async =>
      [for (final e in (await _json('GET', '/events'))['events'] as List) ChurchEvent.fromJson(e)];

  Future<ChurchEvent> createEvent(String name, int year) async =>
      ChurchEvent.fromJson((await _json('POST', '/events', body: {'name': name, 'year': year}))['event']);

  Future<(List<ChurchFile>, String?)> files(String eventId, {String? pageToken}) async {
    final json = await _json('GET', '/files', query: {'eventId': eventId, 'pageToken': ?pageToken});
    return ([for (final f in json['files'] as List) ChurchFile.fromJson(f)], json['nextPageToken'] as String?);
  }

  static const deleteNotice = '송도청 모두에게서 사라집니다. 30일 안에는 관리자가 드라이브 휴지통에서 되살릴 수 있습니다.';

  /// 드라이브 휴지통으로 보낸다. 하나라도 실패하면 거기서 멈추고, 지운 것과 이유를 함께 알려 준다.
  Future<(Set<String>, String?)> delete(List<ChurchFile> files) async {
    final deleted = <String>{};
    for (final file in files) {
      try {
        await _json('DELETE', '/files/${file.id}');
      } on AppError catch (e) {
        // 404는 다른 사람이 먼저 지운 것
        if (e.status != 404) return (deleted, '${files.length}개 가운데 ${deleted.length}개를 지웠습니다.\n${describe(e)}');
      } catch (e) {
        return (deleted, '${files.length}개 가운데 ${deleted.length}개를 지웠습니다.\n${describe(e)}');
      }
      deleted.add(file.id);
    }
    return (deleted, null);
  }

  Future<Uint8List> thumbnail(String fileId) async {
    final response = await _get('/files/$fileId/thumbnail');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 60))) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  /// 원본을 [folder]에 저장한다. 같은 이름이 있으면 번호를 붙이고, 끝까지 받은 파일만 남긴다.
  Future<File> download(ChurchFile file, Directory folder) async {
    final response = await _get('/files/${file.id}/content');
    final partial = File(p.join(folder.path, '.zakar-${file.id}.part'));
    try {
      final sink = partial.openWrite();
      try {
        await sink.addStream(response.timeout(const Duration(seconds: 60)));
      } finally {
        await sink.close();
      }
      if (file.size > 0 && await partial.length() != file.size) {
        throw AppError('파일을 끝까지 받지 못했습니다. 다시 시도해 주세요.');
      }
      return await partial.rename(await freePath(folder, safeFileName(file.name)));
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    }
  }

  /// 서버에서 일회용 주소를 받아 원본 파일을 구글에 직접 올린다.
  Future<void> upload(File file, String eventId, {DateTime? takenAt, required void Function(double) onProgress}) async {
    final size = await file.length();
    final type = contentTypeOf(file.path);
    final json = await _json('POST', '/uploads', body: {
      'eventId': eventId, 'filename': p.basename(file.path), 'contentType': type, 'size': size,
      'takenAt': takenAt?.toUtc().toIso8601String(),
    });
    final uploadUrl = json['uploadUrl'] as String?;
    if (uploadUrl == null) return onProgress(1); // 이미 올라가 있는 파일

    // 일회용 주소에는 ZAKAR 로그인 토큰을 보내지 않는다.
    final request = await httpClient.openUrl('PUT', Uri.parse(uploadUrl));
    request.headers.set('content-type', type);
    request.contentLength = size;
    // 2분 동안 한 조각도 못 보내면 끊는다.
    Timer? watchdog;
    void alive() {
      watchdog?.cancel();
      watchdog = Timer(const Duration(minutes: 2), () => request.abort(TimeoutException('upload stalled')));
    }

    alive();
    var sent = 0;
    try {
      await request.addStream(file.openRead().map((chunk) {
        alive();
        sent += chunk.length;
        onProgress(sent / size);
        return chunk;
      }));
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw AppError('업로드가 끝나지 않았습니다. 다시 시도해 주세요.');
      }
    } finally {
      watchdog?.cancel();
    }
  }

  Uri _uri(String path, [Map<String, String>? query]) => Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Future<Map<String, dynamic>> _json(String method, String path, {Map<String, String>? query, Object? body}) async =>
      sendJson(method, _uri(path, query), body: body, token: await token(), onError: _failure);

  Future<HttpClientResponse> _get(String path) async {
    final auth = await token();
    final request = await httpClient.getUrl(_uri(path));
    request.headers.set('authorization', 'Bearer $auth');
    final response = await request.close().timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw _failure(response.statusCode, const {});
    }
    return response;
  }

  static AppError _failure(int status, Map<String, dynamic> json) =>
      AppError(json['message'] as String? ?? '드라이브 서버에 연결하지 못했습니다. ($status)', status: status);
}
