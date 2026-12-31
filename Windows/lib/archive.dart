import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'drive_client.dart';
import 'files.dart';
import 'keep_awake.dart';
import 'net.dart';

enum ItemStatus { waiting, uploading, done, failed }

class QueueItem {
  QueueItem(this.file, this.eventName, this.year);
  final File file;
  final String eventName;
  final int year;
  double progress = 0;
  ItemStatus status = ItemStatus.waiting;
  String? reason;
  String get name => p.basename(file.path);
  /// 같은 행사에 올리는 같은 파일이면 같은 값
  (String, String, int) get key => (file.path, eventName, year);
}

/// 송도청 드라이브 아카이브 상태 (업로드 목록 · 행사). iOS·Mac의 ChurchArchive와 같은 규칙.
class Archive extends ChangeNotifier {
  Archive(this.client);
  @visibleForTesting
  static List<Duration> retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)];
  final DriveClient client;

  final List<QueueItem> queue = [];
  List<ChurchEvent> events = [];
  bool isUploading = false, isLoading = false, hasLoaded = false;
  String? error;

  int get doneCount => queue.where((i) => i.status == ItemStatus.done).length;
  List<QueueItem> get failures => queue.where((i) => i.status == ItemStatus.failed).toList();
  double get progress => queue.isEmpty ? 0 : queue.fold(0.0, (sum, i) => sum + i.progress) / queue.length;

  static String folderPreview(String name, int year) =>
      '송도청 드라이브 / ZAKAR 사진 / $year / ${name.isEmpty ? '행사 이름' : name}';

  Future<void> loadEvents() async {
    if (isLoading) return;
    isLoading = true;
    notifyListeners();
    try {
      events = await client.events();
      hasLoaded = true;
      error = null;
    } catch (e) {
      error = describe(e);
    }
    isLoading = false;
    notifyListeners();
  }

  Future<void> upload(List<File> files, String eventName, int year) {
    queue.addAll(files.map((f) => QueueItem(f, eventName, year)));
    notifyListeners();
    return _run();
  }

  Future<void> retryFailed() {
    for (final item in failures) {
      item
        ..status = ItemStatus.waiting
        ..progress = 0
        ..reason = null;
    }
    return _run();
  }

  void clearCompleted() {
    queue.removeWhere((i) => i.status == ItemStatus.done);
    notifyListeners();
  }

  /// 와이파이가 잠깐 끊긴 정도로 전체가 멈추지 않게 두 번까지 다시 해 본다.
  Future<void> _withRetry(Future<void> Function() work) async {
    for (final wait in retryDelays) {
      try {
        return await work();
      } catch (e) {
        if (!isOffline(e)) rethrow;
        await Future<void>.delayed(wait);
      }
    }
    return work();
  }

  /// 동시에 올리는 파일 수 (모든 플랫폼이 같다). 더 늘리면 큰 영상에서 느린 회선이 끊긴다.
  static const parallelUploads = 3;
  int _workers = 0;
  final _inFlight = <(String, String, int)>{};
  final _eventIds = <(int, String), Future<String>>{};
  String? _stopped;

  /// 같은 파일을 두 번 고른 경우 동시에 올리면 서버가 중복을 알아채지 못한다. 앞의 것이 끝난 뒤 올린다.
  QueueItem? _next() => queue.where((i) => i.status == ItemStatus.waiting && !_inFlight.contains(i.key)).firstOrNull;

  /// 함께 올리는 파일들이 행사 폴더를 한 번만 요청하게 한다.
  Future<String> _eventId(QueueItem item) async {
    final key = (item.year, item.eventName);
    final request = _eventIds[key] ??= client.createEvent(item.eventName, item.year).then((e) => e.id);
    try {
      return await request;
    } catch (_) {
      if (identical(_eventIds[key], request)) _eventIds.removeWhere((k, _) => k == key);
      rethrow;
    }
  }

  /// 여러 개를 함께 올린다. 올리는 중에 추가된 항목도 이어서 처리한다.
  Future<void> _run() async {
    if (_workers == 0) {
      isUploading = true;
      error = _stopped = null;
      _eventIds.clear();
      keepAwake(true);
    }
    notifyListeners();
    final added = parallelUploads - _workers;
    _workers += added;
    await Future.wait([for (var i = 0; i < added; i++) _work()]);
  }

  Future<void> _work() async {
    while (true) {
      final current = _next();
      if (current == null) break;
      final key = current.key;
      _inFlight.add(key);
      current.status = ItemStatus.uploading;
      notifyListeners();
      try {
        final takenAt = await takenDate(current.file);
        await _withRetry(() async {
          await client.upload(current.file, await _eventId(current), takenAt: takenAt, onProgress: (value) {
            if (value - current.progress < 0.01 && value < 1) return; // 1%씩만 알린다
            current.progress = value;
            notifyListeners();
          });
        });
        current
          ..status = ItemStatus.done
          ..progress = 1;
      } catch (e) {
        current
          ..status = ItemStatus.failed
          ..reason = describe(e);
        if ((e is AppError && e.stopsQueue) || isOffline(e)) {
          _stopped = current.reason;
          for (final rest in queue.where((i) => i.status == ItemStatus.waiting)) {
            rest
              ..status = ItemStatus.failed
              ..reason = _stopped;
          }
        }
      }
      _inFlight.remove(key);
      notifyListeners();
    }
    if (--_workers > 0) return;
    keepAwake(false);
    isUploading = false;
    notifyListeners();
    if (_stopped == null) {
      await loadEvents();
    } else {
      error = _stopped;
      notifyListeners();
    }
  }
}
