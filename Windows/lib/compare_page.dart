import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'compare_session.dart';
import 'desk.dart';
import 'photo.dart';
import 'photo_grid.dart';
import 'theme.dart';

/// 비슷한 사진을 나란히 놓고 대표만 남긴다 (ZAKARMac/GroupCompareView.swift)
class ComparePage extends StatefulWidget {
  const ComparePage({super.key});
  @override
  State<ComparePage> createState() => _ComparePageState();
}

class _ComparePageState extends State<ComparePage> {
  late final Desk _desk;
  late final bool Function(KeyPress) _keys = _onKey;
  bool _ready = false;
  int _focus = 0;
  String? _group;

  CompareSession get _session => _desk.compare;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desk = DeskScope.of(context);
    if (_ready) return;
    _ready = true;
    _desk = desk..onKey = _keys;
  }

  @override
  void dispose() {
    if (_desk.onKey == _keys) _desk.onKey = null;
    super.dispose();
  }

  void _clean({bool bestOnly = false}) {
    if (_session.current == null) return;
    final leaving = _session.leaving(bestOnly: bestOnly);
    _desk.fly(leaving); // 카드가 화면에 있을 때 먼저 띄운다
    _session.clean(bestOnly: bestOnly);
    if (leaving.isNotEmpty) _desk.showToast('${leaving.length}장을 휴지통으로 — Ctrl+Z로 되돌릴 수 있어요');
  }

  void _keep(bool? keep, Photo photo) {
    final done = keep == null ? _session.toggle(photo) : _session.setKeep(photo, keep);
    if (!done) _desk.showToast('대표 사진은 지울 수 없어요 — R로 다른 사진을 대표로 정하세요');
  }

  void _favorite(Photo photo) {
    final library = _desk.library, on = !library.isFavorite(photo.id);
    if (on) _session.setKeep(photo, true); // 즐겨찾기한 사진이 정리되지 않게
    _desk.toggleFavorite(photo);
  }

  bool _onKey(KeyPress press) {
    if (press.ctrl) return false;
    final choice = _session.current;
    if (choice == null) {
      if (press.key != PhysicalKeyboardKey.keyA) return false;
      _session.goBack();
      return true;
    }
    final photo = choice.photos[_focus.clamp(0, choice.photos.length - 1)];
    if (press.isEnter) {
      _clean();
    } else if (press.isTrash) {
      _keep(null, photo);
    } else {
      switch (press.key) {
        case PhysicalKeyboardKey.arrowLeft: setState(() => _focus = math.max(0, _focus - 1));
        case PhysicalKeyboardKey.arrowRight: setState(() => _focus = math.min(choice.photos.length - 1, _focus + 1));
        case PhysicalKeyboardKey.arrowUp: _keep(false, photo);
        case PhysicalKeyboardKey.arrowDown: _keep(true, photo);
        case PhysicalKeyboardKey.keyS: _session.skip();
        case PhysicalKeyboardKey.keyA: _session.goBack();
        case PhysicalKeyboardKey.keyR: _setBest(photo);
        case PhysicalKeyboardKey.keyF: _favorite(photo);
        case PhysicalKeyboardKey.space:
          _look();
        default: return false;
      }
    }
    return true;
  }

  void _look() => _desk.open(QuickLook(_session.current!.photos, _focus, onMove: (i) => setState(() => _focus = i)));

  void _setBest(Photo photo) {
    if (_session.current!.isBest(photo)) return;
    _session.setBest(photo);
    _desk.showToast('대표 사진을 바꿨습니다');
  }

  static String _size(int bytes) => bytes < 1 << 20 ? '1MB 미만' : bytes >= 1 << 30 ? '${(bytes / (1 << 30)).toStringAsFixed(1)}GB' : '${(bytes / (1 << 20)).round()}MB';

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_session, desk.library]),
      builder: (context, _) {
        final choice = _session.current, library = desk.library;
        if (choice == null) {
          if (library.isAnalyzing || library.isScanning) {
            return const EmptyNotice(icon: Icons.filter_none, title: '비슷한 사진을 찾는 중…', note: '찾은 그룹부터 바로 정리할 수 있어요.');
          }
          return _session.choices.isEmpty
              ? const EmptyNotice(icon: Icons.filter_none, title: '비슷한 사진 묶음이 없습니다', note: '7초 안에 이어 찍은 사진 가운데 닮은 것을 묶어 보여 줍니다.')
              : _finished();
        }
        if (_group != choice.key) {
          _group = choice.key;
          desk.cards.clear();
          _focus = 0;
        }
        return Column(children: [_header(choice), Expanded(child: _cards(choice)), _actions(choice)]);
      },
    );
  }

  Widget _finished() => EmptyNotice(
    icon: Icons.verified_outlined, title: '마지막 그룹까지 봤어요',
    note: '${_session.skippedCount > 0 ? '건너뛴 그룹이 ${_session.skippedCount}개 있습니다. ' : ''}이번에 ${_session.cleanedCount}장(${_size(_session.cleanedBytes)})을 휴지통으로 보냈습니다. 휴지통을 비워야 파일이 지워집니다.',
    children: [
      OutlinedButton(onPressed: _session.goBack, child: const Text('이전 그룹 다시 보기 (A)')),
      FilledButton(onPressed: () => _desk.go(const Place(PlaceKind.trash)), child: const Text('휴지통 보기')),
    ],
  );

  Widget _header(Choice choice) => Column(
    children: [
      PageHeader(
        title: '그룹 ${_session.index + 1} / ${_session.choices.length}',
        detail: choice.cleaned ? '정리됨 · 바꾸고 다시 반영할 수 있어요'
            : _session.cleanedCount > 0 ? '이번에 ${_session.cleanedCount}장 · ${_size(_session.cleanedBytes)}' : '',
        hint: 'Enter 정리 · ↑ 삭제 예정 · ↓ 유지 · ←→ 이동 · R 대표 · F 즐겨찾기 · Space 확대 · A 이전 · S 건너뛰기',
      ),
      LinearProgressIndicator(value: (_session.index + 1) / _session.choices.length, minHeight: 3),
    ],
  );

  Widget _cards(Choice choice) => LayoutBuilder(
    builder: (context, box) {
      const gap = 16.0, padding = 24.0;
      final width = box.maxWidth - padding * 2, count = choice.photos.length;
      final limit = count <= 5 ? 340.0 : 240.0;
      final columns = count <= 5 && width / count > 130 ? count : math.max(2, ((width + gap) / (limit + gap)).floor());
      final side = math.min(limit, (width - gap * (columns - 1)) / columns);
      return SingleChildScrollView(
        key: ValueKey(choice.key),
        padding: const EdgeInsets.all(padding),
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: width, minHeight: math.max(0, box.maxHeight - padding * 2)),
          child: Center(
            child: Wrap(
              spacing: gap, runSpacing: gap, alignment: WrapAlignment.center,
              children: [
                for (final (i, photo) in choice.photos.indexed)
                  _Card(
                    key: ValueKey(photo.id), photo: photo, choice: choice, side: side, focused: i == _focus, desk: _desk,
                    onTap: () {
                      setState(() => _focus = i);
                      _keep(null, photo);
                    },
                    onLook: () {
                      setState(() => _focus = i);
                      _look();
                    },
                    onBest: () {
                      setState(() => _focus = i);
                      _setBest(photo);
                    },
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _actions(Choice choice) => Container(
    width: double.infinity, color: C.card, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    child: Wrap(
      spacing: 10, runSpacing: 10, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(children: [
          TextButton(onPressed: _session.canGoBack ? _session.goBack : null, child: const Text('이전 그룹 (A)')),
          TextButton(onPressed: _session.skip, child: const Text('건너뛰기 (S)')),
        ]),
        Wrap(spacing: 10, runSpacing: 10, children: [
          if (choice.keep.length > 1)
            OutlinedButton(onPressed: () => _clean(bestOnly: true), child: Text('유지 표시도 빼고 대표만 남기기 (${choice.photos.length - 1}장)')),
          FilledButton(onPressed: _clean, child: Text(choice.deleteCount == 0 ? '모두 남기고 다음 (Enter)' : '${choice.deleteCount}장 휴지통으로 (Enter)')),
        ]),
      ],
    ),
  );
}

const _faded = ColorFilter.matrix([
  0.44, 0.31, 0.03, 0, 0, //
  0.09, 0.66, 0.03, 0, 0, //
  0.09, 0.31, 0.38, 0, 0, //
  0, 0, 0, 1, 0,
]);

class _Card extends StatefulWidget {
  const _Card({super.key, required this.photo, required this.choice, required this.side, required this.focused, required this.desk, required this.onTap, required this.onBest, required this.onLook});
  final Photo photo;
  final Choice choice;
  final double side;
  final bool focused;
  final Desk desk;
  final VoidCallback onTap, onBest, onLook;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    widget.desk.cards[widget.photo.id] = context;
    final photo = widget.photo, library = widget.desk.library;
    final best = widget.choice.isBest(photo), kept = widget.choice.isKept(photo);
    final favorite = library.isFavorite(photo.id), trashed = library.isTrashed(photo.id);
    final state = best ? '대표' : kept ? '유지' : '삭제 예정';
    final image = PhotoThumb(photo, side: 640);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true, label: [photo.name, state, if (favorite) '즐겨찾기', if (trashed) '휴지통에 있음'].join(', '),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: widget.side, height: widget.side, padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16), border: Border.all(color: widget.focused ? C.text : Colors.transparent, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  kept ? image : ColorFiltered(colorFilter: _faded, child: image),
                  DecoratedBox(decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12), border: Border.all(color: best ? C.accent : C.hairline, width: best ? 4 : 2),
                  )),
                  Positioned(
                    top: 8, left: 8, right: 8,
                    child: Wrap(spacing: 4, runSpacing: 4, children: [
                      if (kept || !trashed) _label(state, best ? C.accent : kept ? C.text : C.destructive),
                      if (trashed) _label('휴지통에 있음', C.destructive),
                    ]),
                  ),
                  if (favorite) const Positioned(bottom: 10, left: 10, child: PhotoBadge(Icons.favorite, C.accent)),
                  Positioned(
                    bottom: 4, right: 4,
                    child: IconButton(tooltip: '크게 보기 (Space)', onPressed: widget.onLook, icon: const PhotoBadge(Icons.zoom_in, C.text, size: 20)),
                  ),
                  if (_hover && !best)
                    Positioned(
                      bottom: 10, left: 0, right: 40,
                      child: Center(
                        child: FilledButton(
                          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                          onPressed: widget.onBest, child: const Text('대표로 (R)'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
    child: Text(text, style: const TextStyle(color: C.onAccent, fontSize: 12, fontWeight: FontWeight.w700)),
  );
}
