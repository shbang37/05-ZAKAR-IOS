import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'archive.dart';
import 'auth.dart';
import 'compare_session.dart';
import 'library.dart';
import 'photo.dart';
import 'theme.dart';
import 'upload_dialog.dart';

enum PlaceKind { all, groups, favorites, album, archive, trash }

@immutable
class Place {
  const Place(this.kind, [this.albumId]);
  final PlaceKind kind;
  final int? albumId;
  @override
  bool operator ==(Object other) => other is Place && other.kind == kind && other.albumId == albumId;
  @override
  int get hashCode => Object.hash(kind, albumId);
}

/// 자판의 자리로 읽은 키 — 한글 입력 상태나 배열과 상관없이 같다.
class KeyPress {
  KeyPress(this.key, {required this.ctrl, required this.shift});
  final PhysicalKeyboardKey key;
  final bool ctrl, shift;
  bool get isTrash => key == PhysicalKeyboardKey.delete || key == PhysicalKeyboardKey.backspace;
  bool get isEnter => key == PhysicalKeyboardKey.enter || key == PhysicalKeyboardKey.numpadEnter;
  int? get digit {
    const rows = [
      [PhysicalKeyboardKey.digit1, PhysicalKeyboardKey.digit2, PhysicalKeyboardKey.digit3, PhysicalKeyboardKey.digit4, PhysicalKeyboardKey.digit5,
        PhysicalKeyboardKey.digit6, PhysicalKeyboardKey.digit7, PhysicalKeyboardKey.digit8, PhysicalKeyboardKey.digit9],
      [PhysicalKeyboardKey.numpad1, PhysicalKeyboardKey.numpad2, PhysicalKeyboardKey.numpad3, PhysicalKeyboardKey.numpad4, PhysicalKeyboardKey.numpad5,
        PhysicalKeyboardKey.numpad6, PhysicalKeyboardKey.numpad7, PhysicalKeyboardKey.numpad8, PhysicalKeyboardKey.numpad9],
    ];
    for (final row in rows) {
      if (row.contains(key)) return row.indexOf(key) + 1;
    }
    return null;
  }
}

/// 창 전체 확대
class QuickLook {
  QuickLook(this.photos, this.index, {this.onMove});
  final List<Photo> photos;
  int index;
  final void Function(int)? onMove;
}

/// 끌고 가는 사진. 고른 사진이 많아도 놓는 순간에만 모은다.
class DraggedPhotos {
  DraggedPhotos(this.collect);
  final List<Photo> Function() collect;
}

class Flight {
  Flight(this.photo, this.from, this.delay);
  final Photo photo;
  final Rect from;
  final Duration delay;
}

/// 정리 화면 전체가 함께 쓰는 상태 (ZAKARMac/MacAppState.swift)
class Desk extends ChangeNotifier {
  Desk(this.library, this.auth, this.context) : compare = CompareSession(library) {
    library.onProblem = showToast;
  }
  final Library library;
  final AuthService auth;
  final BuildContext context;
  final CompareSession compare;
  Archive get archive => auth.archive;

  Place place = const Place(PlaceKind.all);
  bool isReviewing = false;
  String? reviewId;
  QuickLook? look;
  String? toast;
  Timer? _toastTimer;

  /// 지금 화면이 받는 키. 처리했으면 true.
  bool Function(KeyPress)? onKey;

  /// 흡입 애니메이션: 카드와 휴지통 아이콘의 위치
  final Map<String, BuildContext> cards = {};
  final trashIcon = GlobalKey();
  final flights = <Flight>[];

  @override
  void dispose() {
    _toastTimer?.cancel();
    library.onProblem = null;
    compare.dispose();
    super.dispose();
  }

  void changed() => notifyListeners();

  void go(Place next) {
    place = next;
    isReviewing = false;
    look = null;
    notifyListeners();
  }

  void startReview(String? id) {
    if (library.photos.isEmpty) return;
    reviewId = library.photo(id)?.id ?? library.photos.first.id;
    place = const Place(PlaceKind.all);
    isReviewing = true;
    notifyListeners();
  }

  void endReview() {
    isReviewing = false;
    notifyListeners();
  }

  void open(QuickLook? next) {
    look = next;
    notifyListeners();
  }

  void moveLook(int step) {
    final now = look;
    if (now == null || now.index + step < 0 || now.index + step >= now.photos.length) return;
    now.index += step;
    now.onMove?.call(now.index);
    notifyListeners();
  }

  void showToast(String message) {
    toast = message;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 2800), () {
      toast = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void undo() {
    final name = library.undo.undo();
    showToast(name == null ? '되돌릴 작업이 없습니다' : '실행 취소 — $name');
  }

  void redo() {
    final name = library.undo.redo();
    showToast(name == null ? '다시 실행할 작업이 없습니다' : '다시 실행 — $name');
  }

  void toggleFavorite(Photo photo) {
    final on = !library.isFavorite(photo.id);
    library.setFavorite(photo, on);
    showToast(on ? '즐겨찾기에 추가' : '즐겨찾기 해제');
  }

  void trash(List<Photo> photos) {
    final fresh = [for (final photo in photos) if (!library.isTrashed(photo.id)) photo];
    if (fresh.isEmpty) return showToast('이미 휴지통에 있는 사진입니다');
    library.moveToTrash(fresh);
    showToast('휴지통으로 ${fresh.length}장 — Ctrl+Z로 되돌릴 수 있어요');
  }

  void addToAlbum(Album album, List<Photo> photos) {
    library.addToAlbum(album, photos);
    showToast('‘${album.name}’ 앨범에 ${photos.length}장 넣었습니다');
  }

  // ── 흡입 ─────────────────────────────────────────

  static Rect? _rectOf(BuildContext? context) {
    final box = context?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  }

  Offset? get trashCenter => _rectOf(trashIcon.currentContext)?.center;

  void fly(List<Photo> photos) {
    if (MediaQuery.disableAnimationsOf(context) || trashCenter == null) return;
    for (final (i, photo) in photos.take(12).indexed) {
      final card = cards[photo.id];
      final rect = card != null && card.mounted ? _rectOf(card) : null;
      if (rect != null) flights.add(Flight(photo, rect, Duration(milliseconds: 60 * i)));
    }
    notifyListeners();
  }

  void land(Flight flight) {
    flights.remove(flight);
    notifyListeners();
  }

  // ── 앨범 · 드라이브 ───────────────────────────────────

  Future<Album?> newAlbum() async {
    final name = await askText(context, title: '새 앨범', label: '앨범 이름', action: '만들기', check: library.checkAlbumName,
        note: '사진 파일은 옮기지 않고 ZAKAR 안에서만 묶습니다. 한 장씩 볼 때 Ctrl+숫자로 바로 넣을 수 있습니다.');
    if (name == null) return null;
    return library.createAlbum(name);
  }

  Future<void> upload(List<String> paths, {String name = ''}) async {
    if (paths.isEmpty || !auth.canArchive || ModalRoute.of(context)?.isCurrent != true) return;
    final target = archive;
    final plan = await showDialog<UploadPlan>(
      context: context, builder: (_) => UploadDialog(paths: paths, events: target.events, name: name),
    );
    if (plan == null || !identical(target, archive)) return;
    unawaited(target.upload(plan.files, plan.name, plan.year));
    if (place.kind != PlaceKind.archive) showToast('올리기 시작 — 송도청 아카이브에서 진행 상황을 볼 수 있어요');
  }

  Future<void> uploadPhotos(List<Photo> photos, {String name = ''}) =>
      upload([for (final photo in photos) for (final file in photo.files) file.path], name: name);
}

class DeskScope extends InheritedNotifier<Desk> {
  const DeskScope({super.key, required Desk desk, required super.child}) : super(notifier: desk);
  static Desk of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DeskScope>()!.notifier!;
}
