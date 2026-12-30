import 'package:flutter/foundation.dart';

import 'library.dart';
import 'photo.dart';

/// 유사 그룹 하나에서 고른 상태. 기본은 대표와 즐겨찾기만 남기고 나머지는 삭제 예정.
class Choice {
  Choice(this.photos, this.best, this.keep);
  final List<Photo> photos;
  Photo best;
  Set<String> keep;

  /// 사용자가 직접 "유지"로 정한 사진과, 이 그룹을 정리하며 휴지통에 넣은 사진
  Set<String> pinned = {}, trashed = {};
  bool cleaned = false, edited = false;

  String get key => photos.map((photo) => photo.id).join('\n');
  int get deleteCount => photos.length - keep.length;
  bool isBest(Photo photo) => photo.id == best.id;
  bool isKept(Photo photo) => keep.contains(photo.id);

  Choice copy() => Choice(photos, best, {...keep})
    ..pinned = {...pinned}
    ..trashed = {...trashed}
    ..cleaned = cleaned
    ..edited = edited;
}

/// 그룹 비교 진행 상태 (ZAKARMac/GroupCompareModel.swift와 같은 규칙)
class CompareSession extends ChangeNotifier {
  CompareSession(this.library) {
    library.addListener(sync);
    sync();
  }
  final Library library;
  List<Choice> choices = [];
  int index = 0, cleanedCount = 0, cleanedBytes = 0;
  List<List<Photo>>? _seen;
  int _seenCount = 0;

  Choice? get current => index < choices.length ? choices[index] : null;
  int get skippedCount => choices.where((choice) => !choice.cleaned).length;
  bool get canGoBack => index > 0 && choices.isNotEmpty;

  @override
  void dispose() {
    library.removeListener(sync);
    super.dispose();
  }

  /// 새로 찾은 그룹을 잇는다. 그룹이 다시 분석되어도 그대로인 그룹은 고른 상태를 지킨다.
  void sync() {
    if (identical(_seen, library.groups) && _seenCount == library.groups.length) return;
    _seen = library.groups;
    _seenCount = library.groups.length;
    final known = {for (final choice in choices) choice.key: choice}, ahead = choices.skip(index).toList();
    choices = [for (final group in library.groups) known[group.map((photo) => photo.id).join('\n')] ?? _fresh(group)];
    // 보던 그룹(없어졌으면 그다음 그룹)이 있던 자리로 간다.
    var next = choices.length;
    for (final old in ahead) {
      final ids = {for (final photo in old.photos) photo.id};
      final at = choices.indexWhere((choice) => choice.photos.any((photo) => ids.contains(photo.id)));
      if (at < 0) continue;
      next = at;
      break;
    }
    index = ahead.isEmpty ? index.clamp(0, choices.length) : next;
    _refresh();
    notifyListeners();
  }

  Choice _fresh(List<Photo> group) {
    // 이미 휴지통에 넣은 사진은 대표로 뽑지 않는다.
    final rest = [for (final photo in group) if (!library.isTrashed(photo.id)) photo];
    final best = library.best(rest.isEmpty ? group : rest);
    return Choice(group, best, {best.id, for (final photo in group) if (library.isFavorite(photo.id)) photo.id});
  }

  /// 손대지 않은 그룹은 화면에 올 때마다 그사이 바뀐 즐겨찾기·휴지통을 반영한다.
  void _refresh() {
    final choice = current;
    if (choice != null && !choice.edited && !choice.cleaned) choices[index] = _fresh(choice.photos);
  }

  void _show(int next) {
    index = next;
    _refresh();
    notifyListeners();
  }

  void goBack() {
    if (canGoBack) _show(index - 1);
  }

  /// 되돌리면 그 그룹으로 화면도 돌아간다. 그사이 그룹이 사라졌으면 화면은 그대로 둔다.
  bool _put(String key, Choice value) {
    final at = choices.indexWhere((choice) => choice.key == key);
    if (at < 0) return false;
    choices[at] = value;
    index = at;
    notifyListeners();
    return true;
  }

  void _edit(String name, void Function(Choice) change) {
    final before = current!, after = before.copy()..edited = true;
    change(after);
    library.undo.run(name, () => _put(before.key, after), () => _put(before.key, before));
  }

  /// 대표는 언제나 남으므로 삭제 예정으로 바꾸려 하면 false.
  bool setKeep(Photo photo, bool keep) {
    final choice = current;
    if (choice == null) return false;
    if (choice.isBest(photo)) return keep;
    if (choice.isKept(photo) == keep) return true;
    _edit(keep ? '유지 표시' : '삭제 예정 표시', (c) {
      keep ? c.keep.add(photo.id) : c.keep.remove(photo.id);
      keep ? c.pinned.add(photo.id) : c.pinned.remove(photo.id);
    });
    return true;
  }

  bool toggle(Photo photo) => setKeep(photo, !(current?.isKept(photo) ?? false));

  void setBest(Photo photo) {
    if (current == null || current!.isBest(photo)) return;
    _edit('대표 지정', (c) {
      c.best = photo;
      c.keep.add(photo.id);
      c.pinned.add(photo.id);
    });
  }

  /// 이번에 새로 휴지통으로 갈 사진 (흡입 애니메이션도 이것만 날린다)
  List<Photo> leaving({bool bestOnly = false}) {
    final choice = current!;
    return [
      for (final photo in choice.photos)
        if (!(bestOnly ? choice.isBest(photo) : choice.isKept(photo)) && !library.isTrashed(photo.id)) photo,
    ];
  }

  /// 화면에 보이는 선택대로 정리하고 다음 그룹으로 간다.
  /// 이미 정리한 그룹이면 달라진 것만 반영한다 — 이번에 남기기로 한 사진은 휴지통에서 꺼낸다.
  void clean({bool bestOnly = false}) {
    final before = current;
    if (before == null) return;
    final add = leaving(bestOnly: bestOnly);
    final keep = bestOnly ? {before.best.id} : {...before.keep};
    final back = [
      for (final photo in before.photos)
        if (library.isTrashed(photo.id) && keep.contains(photo.id) &&
            (before.trashed.contains(photo.id) || before.pinned.contains(photo.id) || (before.isBest(photo) && add.isNotEmpty)))
          photo,
    ];
    final after = before.copy()
      ..keep = keep
      ..cleaned = true
      ..trashed = {...before.trashed.difference({for (final photo in back) photo.id}), for (final photo in add) photo.id};
    final count = add.length - back.length;
    final bytes = _bytes(add) - _bytes(back);
    if (add.isNotEmpty) library.rememberChoice(before.best);
    late VoidCallback revert;
    library.undo.run('그룹 정리', () {
      revert = library.changeTrash(add: add, remove: back);
      cleanedCount += count;
      cleanedBytes += bytes;
      if (_put(before.key, after)) _show(index + 1);
    }, () {
      revert();
      cleanedCount -= count;
      cleanedBytes -= bytes;
      _put(before.key, before);
    });
  }

  static int _bytes(List<Photo> photos) => photos.fold(0, (sum, photo) => sum + photo.size);

  void skip() {
    final key = current?.key;
    if (key == null) return;
    void go(int step) {
      final at = choices.indexWhere((choice) => choice.key == key);
      if (at >= 0) _show(at + step);
    }

    library.undo.run('건너뛰기', () => go(1), () => go(0));
  }
}
