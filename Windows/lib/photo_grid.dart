import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desk.dart';
import 'photo.dart';
import 'theme.dart';

/// 작은 사진. 그리지 못하면 형식 이름을 보여 준다.
class PhotoThumb extends StatelessWidget {
  const PhotoThumb(this.photo, {super.key, this.side = 320, this.fit = BoxFit.cover});
  final Photo photo;
  final int side;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: C.card,
    child: Image(
      image: PhotoImage(photo, side, cover: fit == BoxFit.cover), fit: fit, width: double.infinity, height: double.infinity,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.image_outlined, color: C.textSecondary),
                Text(p.extension(photo.path).replaceFirst('.', '').toUpperCase(), style: const TextStyle(color: C.textSecondary, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.detail = '', this.hint, this.actions = const []});
  final String title, detail;
  final String? hint;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      width: double.infinity, constraints: const BoxConstraints(minHeight: 68), alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.hairline))),
      child: LayoutBuilder(
        builder: (context, box) {
          final name = Text(title, style: text.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis);
          final count = Text(detail, style: text.bodySmall);
          if (box.maxWidth / MediaQuery.textScalerOf(context).scale(1) > 860) {
            return Row(
              spacing: 12,
              children: [
                ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * 0.35), child: name), if (detail.isNotEmpty) count,
                Expanded(
                  child: Wrap(
                    spacing: 12, runSpacing: 6, alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center,
                    children: [if (hint != null) Text(hint!, style: text.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis), ...actions],
                  ),
                ),
              ],
            );
          }
          // 좁거나 글자가 크면 단추를 다음 줄로 넘기고 안내는 한 줄만 둔다
          return Wrap(
            spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center,
            children: [ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth), child: name), if (detail.isNotEmpty) count, ...actions,
              if (hint != null) Text(hint!, style: text.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          );
        },
      ),
    );
  }
}

class EmptyNotice extends StatelessWidget {
  const EmptyNotice({super.key, required this.icon, required this.title, required this.note, this.children = const []});
  final IconData icon;
  final String title, note;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: C.accent),
          const SizedBox(height: 16),
          Text(title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(note, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
          ),
          if (children.isNotEmpty) ...[const SizedBox(height: 20), Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: children)],
        ],
      ),
    ),
  );
}

/// 터치로 밀면 스크롤되고, 마우스로 끌 때만 사진이 따라온다.
class PhotoDraggable extends Draggable<DraggedPhotos> {
  PhotoDraggable({super.key, required List<Photo> Function() collect, required int count, required super.child})
    : super(
        data: DraggedPhotos(collect), dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Transform.translate(
          offset: const Offset(12, 12),
          child: Material(
            color: C.accent, borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Text('사진 $count장', style: const TextStyle(color: C.onAccent, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      );

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      super.createRecognizer(onStart)..supportedDevices = {PointerDeviceKind.mouse};
}

/// 고른 사진과 마지막으로 누른 사진
class Selection extends ChangeNotifier {
  Set<String> ids = {};
  String? anchor;
  void set(Set<String> next, {String? anchor}) {
    ids = next;
    this.anchor = anchor;
    notifyListeners();
  }

  /// 화면에 보이도록 그 사진까지 스크롤한다 (격자가 넣는다)
  void Function(String id)? reveal;

  void clear() => set({});
  List<Photo> of(List<Photo> photos) => [for (final photo in photos) if (ids.contains(photo.id)) photo];
}

class _BlankPan extends PanGestureRecognizer {
  bool Function(Offset)? isBlank;
  @override
  bool isPointerAllowed(PointerEvent event) => isBlank!(event.localPosition) && super.isPointerAllowed(event);
}

/// 사진 격자. 클릭 = 한 장, Ctrl = 더하기/빼기, Shift = 이어서, 빈 곳 끌기 = 범위, 더블클릭 = 열기.
class PhotoGrid extends StatefulWidget {
  const PhotoGrid({
    super.key, required this.photos, required this.selection, required this.onOpen, required this.menu,
    this.scrollTo, this.toggleOnClick = false, this.dimTrashed = true, this.footer,
  });
  final List<Photo> photos;
  final Selection selection;
  final void Function(Photo) onOpen;

  /// 오른쪽 클릭 메뉴: 이름 → 할 일 (고른 사진들에 적용)
  final Map<String, void Function(List<Photo>)> Function(List<Photo>) menu;
  final String? scrollTo;
  final bool toggleOnClick, dimTrashed;
  final Widget Function(Photo)? footer;

  @override
  State<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends State<PhotoGrid> {
  static const _padding = 16.0, _gap = 6.0, _target = 168.0;
  ScrollController? _scroll;
  int _columns = 1;
  double _tile = _target;
  (String, DateTime)? _lastTap;
  Offset? _start, _end; // 스크롤을 더한 내용 좌표
  Set<String> _base = {};

  double get _step => _tile + _gap;
  ScrollController get _controller => _scroll!;

  @override
  void initState() {
    super.initState();
    widget.selection.reveal = _reveal;
  }

  void _reveal(String id) {
    final at = widget.photos.indexWhere((photo) => photo.id == id);
    if (at < 0 || !_controller.hasClients) return;
    final cell = _cell(at), view = _controller.position;
    if (cell.top < view.pixels) _controller.jumpTo(cell.top - _padding);
    if (cell.bottom > view.pixels + view.viewportDimension) _controller.jumpTo(cell.bottom + _padding - view.viewportDimension);
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  void _layout(BoxConstraints box) {
    final width = box.maxWidth - _padding * 2;
    _columns = math.max(1, ((width + _gap) / (_target + _gap)).floor());
    _tile = (width - _gap * (_columns - 1)) / _columns;
    if (_scroll != null) return;
    // 리뷰에서 나오면 마지막으로 본 사진이 가운데 오게 시작한다.
    final at = widget.scrollTo == null ? -1 : widget.photos.indexWhere((photo) => photo.id == widget.scrollTo);
    final rows = (widget.photos.length / _columns).ceil(), end = rows * _step - _gap + _padding * 2 - box.maxHeight;
    final double offset = at < 0 ? 0 : (at ~/ _columns * _step + _padding + _tile / 2 - box.maxHeight / 2).clamp(0.0, math.max(0.0, end));
    _scroll = ScrollController(initialScrollOffset: offset);
  }

  Rect _cell(int index) => Rect.fromLTWH(_padding + index % _columns * _step, _padding + index ~/ _columns * _step, _tile, _tile);

  Offset _content(Offset local) => local + Offset(0, _controller.offset);

  bool _isBlank(Offset local, double width) {
    if (local.dx > width - 14) return false; // 스크롤 막대
    final point = _content(local);
    final column = ((point.dx - _padding) / _step).floor(), row = ((point.dy - _padding) / _step).floor();
    if (column < 0 || column >= _columns || row < 0) return true;
    final index = row * _columns + column;
    return index >= widget.photos.length || !_cell(index).contains(point);
  }

  void _marquee(Offset local) {
    _end = _content(local);
    final area = Rect.fromPoints(_start!, _end!);
    final from = math.max(0, ((area.top - _padding) / _step).floor() * _columns);
    final to = math.min(widget.photos.length, (((area.bottom - _padding) / _step).floor() + 1) * _columns);
    final hit = [for (var i = from; i < to; i++) if (_cell(i).overlaps(area)) widget.photos[i].id];
    setState(() {});
    widget.selection.set({..._base, ...hit}, anchor: hit.firstOrNull);
  }

  void _tap(Photo photo) {
    final now = DateTime.now(), last = _lastTap;
    if (last != null && last.$1 == photo.id && now.difference(last.$2) < const Duration(milliseconds: 400)) {
      _lastTap = null;
      if (widget.toggleOnClick) _toggle(photo); // 첫 번째 클릭이 바꾼 표시를 되돌린다
      return widget.onOpen(photo);
    }
    _lastTap = (photo.id, now);
    final selection = widget.selection, keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed && selection.anchor != null) {
      final a = widget.photos.indexWhere((x) => x.id == selection.anchor), b = widget.photos.indexOf(photo);
      if (a >= 0) {
        final range = {for (var i = math.min(a, b); i <= math.max(a, b); i++) widget.photos[i].id};
        return selection.set({if (keys.isControlPressed) ...selection.ids, ...range}, anchor: selection.anchor);
      }
    }
    if (keys.isControlPressed || widget.toggleOnClick) {
      return _toggle(photo);
    }
    selection.set({photo.id}, anchor: photo.id);
  }

  void _toggle(Photo photo) {
    final next = {...widget.selection.ids};
    if (!next.remove(photo.id)) next.add(photo.id);
    widget.selection.set(next, anchor: photo.id);
  }

  Future<void> _showMenu(Photo photo, Offset at) async {
    if (!widget.selection.ids.contains(photo.id)) widget.selection.set({photo.id}, anchor: photo.id);
    final targets = widget.selection.of(widget.photos), menu = widget.menu(targets);
    final pick = await showMenu<String>(
      context: context, color: C.elevated,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [for (final name in menu.keys) PopupMenuItem(value: name, height: 40, child: Text(name))],
    );
    if (mounted) menu[pick]?.call(targets);
  }

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context);
    return LayoutBuilder(builder: (context, box) {
      _layout(box);
      return ListenableBuilder(
        listenable: Listenable.merge([widget.selection, desk.library]),
        builder: (context, _) => RawGestureDetector(
          gestures: {
            _BlankPan: GestureRecognizerFactoryWithHandlers<_BlankPan>(_BlankPan.new, (pan) => pan
              ..supportedDevices = {PointerDeviceKind.mouse}
              ..isBlank = ((local) => _isBlank(local, box.maxWidth))
              ..onDown = (d) {
                _base = HardwareKeyboard.instance.isControlPressed ? {...widget.selection.ids} : {};
                widget.selection.set(_base);
                _start = _content(d.localPosition);
              }
              ..onUpdate = ((d) => _marquee(d.localPosition))
              ..onEnd = ((_) => setState(() => _start = _end = null))
              ..onCancel = (() => _start = _end = null)),
          },
          child: Stack(
            children: [
              GridView.builder(
                controller: _controller, padding: const EdgeInsets.all(_padding), itemCount: widget.photos.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: _columns, mainAxisSpacing: _gap, crossAxisSpacing: _gap),
                itemBuilder: (context, i) => _tileFor(desk, widget.photos[i]),
              ),
              if (_start != null && _end != null)
                AnimatedBuilder(animation: _controller, builder: (_, _) => Positioned.fromRect(
                  rect: Rect.fromPoints(_start!, _end!).translate(0, -_controller.offset),
                  child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(color: C.accent.withValues(alpha: 0.15), border: Border.all(color: C.accent)))),
                )),
            ],
          ),
        ),
      );
    });
  }

  Widget _tileFor(Desk desk, Photo photo) {
    final selected = widget.selection.ids.contains(photo.id), favorite = desk.library.isFavorite(photo.id);
    final trashed = widget.dimTrashed && desk.library.isTrashed(photo.id);
    return Semantics(
      key: ValueKey(photo.id), button: true, selected: selected, excludeSemantics: widget.footer == null,
      label: [photo.name, if (favorite) '즐겨찾기', if (trashed) '휴지통에 있음'].join(', '), onTap: () => _toggle(photo),
      child: PhotoDraggable(
        collect: () => selected ? widget.selection.of(widget.photos) : [photo],
        count: selected ? widget.selection.ids.length : 1,
        child: GestureDetector(
          onTap: () => _tap(photo),
          onSecondaryTapUp: (d) => _showMenu(photo, d.globalPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Opacity(opacity: trashed ? 0.35 : 1, child: PhotoThumb(photo)),
                DecoratedBox(decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6), border: Border.all(color: selected ? C.accent : C.hairline, width: selected ? 3 : 1),
                )),
                if (selected) const Positioned(top: 6, right: 6, child: PhotoBadge(Icons.check_circle, C.accent)),
                if (trashed) const Positioned(top: 6, left: 6, child: PhotoBadge(Icons.delete, C.destructive)),
                if (favorite) const Positioned(bottom: 6, left: 6, child: PhotoBadge(Icons.favorite, C.accent)),
                if (widget.footer != null) Positioned(left: 0, right: 0, bottom: 8, child: Center(child: widget.footer!(photo))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PhotoBadge extends StatelessWidget {
  const PhotoBadge(this.icon, this.color, {super.key, this.size = 16});
  final IconData icon;
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
    child: Icon(icon, size: size, color: color),
  );
}
