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

  /// 한 번에 하나씩 올린다. 올리는 중에 추가된 항목도 이어서 처리한다.
  Future<void> _run() async {
    if (isUploading) return;
    isUploading = true;
    error = null;
    keepAwake(true);
    notifyListeners();
    final eventIds = <(int, String), String>{};
    String? stopped;
    while (true) {
      final item = queue.where((i) => i.status == ItemStatus.waiting).firstOrNull;
      if (item == null) break;
      item.status = ItemStatus.uploading;
      notifyListeners();
      try {
        await _withRetry(() async {
          final key = (item.year, item.eventName);
          final eventId = eventIds[key] ??= (await client.createEvent(item.eventName, item.year)).id;
          await client.upload(item.file, eventId, takenAt: await takenDate(item.file), onProgress: (value) {
            if (value - item.progress < 0.01 && value < 1) return; // 1%씩만 알린다
            item.progress = value;
            notifyListeners();
          });
        });
        item
          ..status = ItemStatus.done
          ..progress = 1;
      } catch (e) {
        item
          ..status = ItemStatus.failed
          ..reason = describe(e);
        if ((e is AppError && e.stopsQueue) || isOffline(e)) {
          stopped = item.reason;
          for (final rest in queue.where((i) => i.status == ItemStatus.waiting)) {
            rest
              ..status = ItemStatus.failed
              ..reason = stopped;
          }
        }
      }
      notifyListeners();
    }
    keepAwake(false);
    isUploading = false;
    notifyListeners();
    if (stopped == null) {
      await loadEvents();
    } else {
      error = stopped;
      notifyListeners();
    }
  }
}
