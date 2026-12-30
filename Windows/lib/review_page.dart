import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desk.dart';
import 'photo.dart';
import 'photo_grid.dart';
import 'theme.dart';

/// 한 장씩 크게 보며 고른다. 위 = 버림, 아래 = 살림 (ZAKARMac/ReviewView.swift)
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key});
  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  static const _cell = 74.0;
  late final Desk _desk;
  late final bool Function(KeyPress) _keys = _onKey;
  final _strip = ScrollController();
  bool _ready = false, _guide = false;
  String? _shown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desk = DeskScope.of(context);
    if (!_ready) {
      _ready = true;
      _desk = desk..onKey = _keys;
      _guide = !desk.library.guideShown;
    }
    if (_shown != desk.reviewId) {
      final jump = _shown == null;
      _shown = desk.reviewId;
      _follow(jump);
    }
  }

  @override
  void dispose() {
    if (_desk.onKey == _keys) _desk.onKey = null;
    _strip.dispose();
    super.dispose();
  }

  Photo? get _photo => _desk.library.photo(_desk.reviewId) ?? _desk.library.photos.firstOrNull;
  int get _index => _photo == null ? 0 : _desk.library.indexOf(_photo!.id);

  /// 필름스트립을 가운데로 옮기고 앞뒤 사진을 미리 읽는다.
  void _follow(bool jump) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_strip.hasClients) return;
    final photos = _desk.library.photos, index = _index, view = _strip.position;
    final to = (index * _cell + 16 + _cell / 2 - view.viewportDimension / 2).clamp(0.0, view.maxScrollExtent);
    jump ? _strip.jumpTo(to) : unawaited(_strip.animateTo(to, duration: const Duration(milliseconds: 200), curve: Curves.easeOut));
    for (final i in [index + 1, index + 2, index - 1]) {
      if (i >= 0 && i < photos.length && !photos[i].cloudOnly) precacheImage(PhotoImage(photos[i], _side), context, onError: (_, _) {});
    }
  });

  static const _side = 2400;

  void _show(String? id) {
    if (id == null) return;
    _desk.reviewId = id;
    _desk.changed();
  }

  void _step(int by) {
    final photos = _desk.library.photos, next = _index + by;
    if (next >= 0 && next < photos.length) _show(photos[next].id);
  }

  void _closeGuide() {
    setState(() => _guide = false);
    _desk.library.markGuideShown();
  }

  void _trash(Photo photo) {
    if (!_desk.library.isTrashed(photo.id)) {
      _desk.fly([photo]);
      late VoidCallback revert;
      _desk.library.undo.run('삭제', () => revert = _desk.library.changeTrash(add: [photo]), () {
        revert();
        _show(photo.id); // 되돌린 사진을 보여 준다
      });
    }
    _step(1);
  }

  void _restore(Photo photo) {
    if (!_desk.library.isTrashed(photo.id)) return _desk.showToast('휴지통에 없는 사진입니다');
    late VoidCallback revert;
    _desk.library.undo.run('휴지통에서 살리기', () => revert = _desk.library.changeTrash(remove: [photo]), () {
      revert();
      _show(photo.id);
    });
    _desk.showToast('휴지통에서 살렸습니다');
  }

  bool _onKey(KeyPress press) {
    if (_guide) {
      _closeGuide();
      return true;
    }
    final photo = _photo;
    if (photo == null) return false;
    if (press.ctrl) {
      final number = press.digit;
      if (number == null) return false;
      final albums = _desk.library.albums;
      if (number > albums.length) {
        _desk.showToast(albums.isEmpty ? '앨범이 없습니다 — Ctrl+N으로 새 앨범을 만드세요' : 'Ctrl+$number에 지정된 앨범이 없습니다');
        return true;
      }
      final album = albums[number - 1];
      if (album.photoIds.contains(photo.id)) {
        _desk.showToast('이미 ‘${album.name}’ 앨범에 있습니다');
      } else {
        _desk.library.addToAlbum(album, [photo], onUndo: () => _show(photo.id));
        _desk.showToast('‘${album.name}’ 앨범에 넣었습니다');
      }
      _step(1);
      return true;
    }
    if (press.isTrash || press.key == PhysicalKeyboardKey.arrowUp) {
      _trash(photo);
      return true;
    }
    switch (press.key) {
      case PhysicalKeyboardKey.arrowDown: _restore(photo);
      case PhysicalKeyboardKey.arrowLeft: _step(-1);
      case PhysicalKeyboardKey.arrowRight: _step(1);
      case PhysicalKeyboardKey.keyF: _desk.toggleFavorite(photo);
      case PhysicalKeyboardKey.escape: _desk.endReview();
      case PhysicalKeyboardKey.space:
        final photos = _desk.library.photos;
        _desk.open(QuickLook(photos, _index, onMove: (i) => _show(photos[i].id)));
      default: return false;
    }
    return true;
  }

  String _details(Photo photo) {
    final d = photo.taken, size = photo.size / (1 << 20);
    String two(int v) => '$v'.padLeft(2, '0');
    return [
      photo.name, '${d.year}.${two(d.month)}.${two(d.day)} ${two(d.hour)}:${two(d.minute)}', '${size.toStringAsFixed(1)}MB',
      if (photo.raw != null) 'RAW 함께', if (photo.cloudOnly) 'OneDrive에만 있음',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context), text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: desk.library,
      builder: (context, _) {
        final photo = _photo, photos = desk.library.photos;
        if (photo == null) return const EmptyNotice(icon: Icons.photo_outlined, title: '사진이 없습니다', note: '리뷰할 사진이 없습니다.');
        final trashed = desk.library.isTrashed(photo.id), favorite = desk.library.isFavorite(photo.id);
        return Stack(
          children: [
            Column(
              children: [
                PageHeader(
                  title: '한 장씩 보기', detail: '${_index + 1} / ${photos.length}',
                  hint: '↑ 휴지통 · ↓ 살리기 · ←→ 이동 · F 즐겨찾기 · Ctrl+1~9 앨범 · Space 확대 · Ctrl+Z 되돌리기 · Esc 돌아가기',
                  actions: [
                    TextButton.icon(onPressed: desk.endReview, icon: const Icon(Icons.arrow_back, size: 18), label: const Text('모든 사진')),
                  ],
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Builder(
                      key: ValueKey(photo.id),
                      builder: (context) {
                        desk.cards
                          ..clear()
                          ..[photo.id] = context;
                        return Image(
                          image: PhotoImage(photo, _side), fit: BoxFit.contain, width: double.infinity, height: double.infinity,
                          semanticLabel: photo.name,
                          frameBuilder: (_, child, frame, sync) => frame == null && !sync ? PhotoThumb(photo, fit: BoxFit.contain, side: 320) : child,
                          errorBuilder: (_, _, _) => const Center(child: Text('이 사진은 미리보기를 만들지 못했습니다.\n아이폰 사진(HEIC)이면 Microsoft Store의 "HEIF 이미지 확장"이 필요할 수 있습니다.', textAlign: TextAlign.center)),
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10, left: 16, right: 16),
                  child: Wrap(
                    spacing: 10, runSpacing: 6, alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _arrow(-1, _index > 0),
                      Text(_details(photo), style: text.bodySmall),
                      if (favorite) const _Tag('즐겨찾기', C.accent),
                      if (trashed) const _Tag('휴지통에 있음 · ↓ 살리기', C.destructive),
                      IconButton(
                        tooltip: favorite ? '즐겨찾기 해제 (F)' : '즐겨찾기 (F)', onPressed: () => desk.toggleFavorite(photo),
                        icon: Icon(favorite ? Icons.favorite : Icons.favorite_border, size: 20, color: C.accent),
                      ),
                      IconButton(
                        tooltip: trashed ? '휴지통에서 살리기 (↓)' : '휴지통으로 (↑)', onPressed: () => trashed ? _restore(photo) : _trash(photo),
                        icon: Icon(trashed ? Icons.restore_from_trash : Icons.delete_outline, size: 20, color: C.destructive),
                      ),
                      _arrow(1, _index < photos.length - 1),
                    ],
                  ),
                ),
                Container(
                  height: _cell + 20, color: C.card,
                  child: ListView.builder(
                    controller: _strip, scrollDirection: Axis.horizontal, itemExtent: _cell, itemCount: photos.length,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    itemBuilder: (_, i) => _stripCell(photos[i], i == _index),
                  ),
                ),
              ],
            ),
            if (_guide) _KeyGuide(onClose: _closeGuide),
          ],
        );
      },
    );
  }

  Widget _arrow(int step, bool enabled) => IconButton(
    tooltip: step < 0 ? '이전 사진 (←)' : '다음 사진 (→)', onPressed: enabled ? () => _step(step) : null,
    icon: Icon(step < 0 ? Icons.chevron_left : Icons.chevron_right),
  );

  Widget _stripCell(Photo photo, bool current) {
    final library = _desk.library, trashed = library.isTrashed(photo.id);
    final album = library.albums.any((a) => a.photoIds.contains(photo.id));
    return Padding(
      key: ValueKey(photo.id),
      padding: const EdgeInsets.only(right: 6),
      child: Semantics(
        button: true, selected: current, label: [photo.name, if (trashed) '휴지통에 있음', if (library.isFavorite(photo.id)) '즐겨찾기'].join(', '),
        child: PhotoDraggable(
        collect: () => [photo], count: 1,
        child: GestureDetector(
          onTap: () => _show(photo.id),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Opacity(opacity: trashed ? 0.4 : 1, child: PhotoThumb(photo)),
                DecoratedBox(decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6), border: Border.all(color: current ? C.accent : C.hairline, width: current ? 3 : 1),
                )),
                Positioned(
                  top: 3, right: 3,
                  child: trashed
                      ? const PhotoBadge(Icons.delete, C.destructive, size: 12)
                      : library.isFavorite(photo.id)
                      ? const PhotoBadge(Icons.favorite, C.accent, size: 12)
                      : album
                      ? const PhotoBadge(Icons.folder, C.textSecondary, size: 12)
                      : const SizedBox(),
                ),
              ],
            ),
          ),
        ),
      )),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, this.color);
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
    child: Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
  );
}

class _KeyGuide extends StatelessWidget {
  const _KeyGuide({required this.onClose});
  final VoidCallback onClose;
  static const _rows = [
    ('↑ 또는 Delete', '휴지통으로 보내고 다음 사진'), ('↓', '휴지통에서 살리기'), ('F', '즐겨찾기'), ('Ctrl+1 ~ 9', '앨범에 넣고 다음 사진'),
    ('← →', '이전 / 다음 사진'), ('Space', '크게 보기'), ('Ctrl+Z', '되돌리기 (Ctrl+Y = 다시 실행)'), ('Esc', '모든 사진으로'),
  ];

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onClose,
    child: Container(
      color: const Color(0xCC000000), alignment: Alignment.center,
      child: SingleChildScrollView(
        child: Container(
          width: 460, margin: const EdgeInsets.all(20), padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(color: C.elevated, borderRadius: BorderRadius.circular(16)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text('자판으로 빠르게 고르기', style: Theme.of(context).textTheme.titleLarge),
              for (final (key, meaning) in _rows)
                Row(
                  children: [
                    SizedBox(width: 130, child: Text(key, style: const TextStyle(color: C.accent, fontWeight: FontWeight.w600))),
                    Expanded(child: Text(meaning)),
                  ],
                ),
              Text('파일은 휴지통을 비울 때까지 지워지지 않습니다. 아무 키나 눌러 시작하세요.', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    ),
  );
}
