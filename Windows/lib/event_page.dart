import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'drive_client.dart';
import 'net.dart';
import 'theme.dart';
import 'viewer.dart';

class EventPage extends StatefulWidget {
  const EventPage({super.key, required this.event, required this.client});
  final ChurchEvent event;
  final DriveClient client;

  @override
  State<EventPage> createState() => _EventPageState();
}

class _EventPageState extends State<EventPage> {
  final List<ChurchFile> _files = [];
  final Set<String> _selected = {};
  String? _next, _error, _saving;
  bool _loading = false, _loaded = false, _cancel = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _cancel = true;
    super.dispose();
  }

  Future<void> _reload() async {
    _selected.clear();
    await _load(first: true);
  }

  Future<void> _load({bool first = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final (files, next) = await widget.client.files(widget.event.id, pageToken: first ? null : _next);
      if (!mounted) return;
      if (first) _files.clear();
      _files.addAll(files);
      _next = next;
      _error = null;
    } catch (e) {
      if (!mounted) return;
      _next = null; // 같은 요청을 끝없이 되풀이하지 않는다
      _error = describe(e);
    }
    setState(() {
      _loading = false;
      _loaded = true;
    });
  }

  void _tap(ChurchFile file) => setState(() {
    final add = HardwareKeyboard.instance.isControlPressed;
    if (add && _selected.remove(file.id)) return;
    if (!add) _selected.clear();
    _selected.add(file.id);
  });

  /// 고른 자료 가운데 지울 수 있는 것 (올린 사람과 관리자만)
  List<ChurchFile> _deletable(Set<String> ids) => [for (final f in _files) if (ids.contains(f.id) && f.canDelete) f];

  Future<void> _delete(List<ChurchFile> targets) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${targets.length}개를 지울까요?'),
        content: const Text(DriveClient.deleteNotice),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: C.destructive),
            onPressed: () => Navigator.pop(context, true), child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || _saving != null) return;
    setState(() => _saving = '지우는 중…');
    final (deleted, failure) = await widget.client.delete(targets);
    if (!mounted) return;
    setState(() {
      _saving = null;
      _files.removeWhere((f) => deleted.contains(f.id));
      _selected.removeAll(deleted);
    });
    if (failure == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${deleted.length}개를 지웠습니다')));
    } else {
      await showError(context, '모두 지우지 못했습니다', failure);
    }
  }

  Future<void> _save(Set<String> ids) async {
    final path = await getDirectoryPath(confirmButtonText: '여기에 저장');
    if (path == null || !mounted || _saving != null) return;
    final failures = <String>[];
    var saved = 0;
    setState(() => _saving = '목록 확인 중…');
    try {
      final targets = _files.where((f) => ids.contains(f.id)).toList();
      if (ids.isEmpty) {
        // 화면 목록은 뒤쪽을 불러오다 실패했을 수 있어 처음부터 다시 읽는다.
        String? next;
        do {
          final (files, following) = await widget.client.files(widget.event.id, pageToken: next);
          targets.addAll(files);
          next = following;
        } while (next != null);
      }
      for (final (index, file) in targets.indexed) {
        if (_cancel) return;
        setState(() => _saving = '저장 중 ${index + 1} / ${targets.length}');
        try {
          await widget.client.download(file, Directory(path));
          saved++;
        } catch (e) {
          failures.add('${file.name}: ${describe(e)}');
          if ((e is AppError && e.stopsQueue) || isOffline(e)) break;
        }
      }
    } catch (e) {
      failures.add(describe(e));
    }
    if (!mounted) return;
    setState(() => _saving = null);
    if (failures.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$saved개를 저장했습니다')));
    } else {
      await showError(context, '저장하지 못한 자료가 있습니다', ['$saved개를 저장했습니다.', ...failures.take(5)].join('\n'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: _saving == null,
      child: Scaffold(
        body: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(color: C.card, border: Border(bottom: BorderSide(color: C.hairline))),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _saving == null ? () => Navigator.pop(context) : null,
                    icon: const Icon(Icons.arrow_back, size: 18), label: const Text('아카이브'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${widget.event.name} · ${widget.event.year}년', style: text.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  if (_saving != null) ...[
                    const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Text(_saving!),
                  ] else ...[
                    TextButton.icon(
                      onPressed: _loading ? null : _reload,
                      icon: const Icon(Icons.refresh, size: 18), label: const Text('새로고침'),
                    ),
                    const SizedBox(width: 8),
                    if (_selected.isNotEmpty) ...[
                      Tooltip(
                        message: '올린 사람과 관리자만 지울 수 있습니다',
                        child: OutlinedButton(
                          onPressed: _deletable(_selected).isEmpty ? null : () => _delete(_deletable(_selected)),
                          child: Text('${_deletable(_selected).length}개 지우기'),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    FilledButton(
                      onPressed: _files.isEmpty ? null : () => _save({..._selected}),
                      child: Text(_selected.isEmpty ? '모두 저장' : '${_selected.length}개 저장'),
                    ),
                  ],
                ],
              ),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: C.destructive))),
            Expanded(child: _grid(text)),
            Container(
              padding: const EdgeInsets.all(10),
              alignment: Alignment.center,
              child: Text('더블클릭하면 크게 봅니다 · Ctrl을 누르고 클릭하면 여러 개를 고릅니다', style: text.bodySmall),
            ),
          ],
        ),
      ),
    );
  }

  void _open(int index) => showDialog<void>(
    context: context, useSafeArea: false,
    builder: (_) => FileViewer(files: List.of(_files), index: index, client: widget.client),
  );

  Future<void> _menu(int index, Offset at) async {
    final file = _files[index], several = _selected.length > 1 && _selected.contains(file.id);
    final targets = several ? {..._selected} : {file.id};
    final deletable = _deletable(targets);
    final pick = await showMenu<String>(
      context: context, color: C.elevated, position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        const PopupMenuItem(value: 'open', child: Text('크게 보기')),
        PopupMenuItem(value: 'save', enabled: _saving == null, child: Text('PC에 저장 (${targets.length}개)…')),
        if (deletable.isNotEmpty)
          PopupMenuItem(value: 'delete', enabled: _saving == null, child: Text('지우기 (${deletable.length}개)…', style: const TextStyle(color: C.destructive))),
      ],
    );
    if (!mounted) return;
    if (pick == 'open') _open(index);
    if (pick == 'save') await _save(targets);
    if (pick == 'delete') await _delete(deletable);
  }

  Widget _grid(TextTheme text) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_files.isEmpty) return Center(child: Text(_error == null ? '이 행사에는 아직 자료가 없습니다.' : '', style: text.bodySmall));
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 180, mainAxisSpacing: 8, crossAxisSpacing: 8),
      itemCount: _files.length + (_next == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (index == _files.length) {
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _load() : null);
          return const Center(child: CircularProgressIndicator());
        }
        final file = _files[index];
        return FileTile(
          key: ValueKey(file.id), file: file, client: widget.client, selected: _selected.contains(file.id),
          onTap: () => _tap(file), onOpen: () => _open(index), onMenu: (at) => _menu(index, at),
        );
      },
    );
  }
}

class FileTile extends StatefulWidget {
  const FileTile({super.key, required this.file, required this.client, required this.selected, required this.onTap, required this.onOpen, required this.onMenu});
  final ChurchFile file;
  final DriveClient client;
  final bool selected;
  final VoidCallback onTap, onOpen;
  final void Function(Offset) onMenu;

  @override
  State<FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<FileTile> {
  DateTime _lastTap = DateTime(0);

  /// 클릭은 바로 선택하고, 이어서 누르면 연다. (onDoubleTap을 쓰면 선택이 0.3초 늦어진다)
  void _tap() {
    final now = DateTime.now();
    final isDouble = now.difference(_lastTap) < const Duration(milliseconds: 400);
    _lastTap = isDouble ? DateTime(0) : now;
    isDouble ? widget.onOpen() : widget.onTap();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.file.name,
    waitDuration: const Duration(milliseconds: 700),
    child: Semantics(
      label: widget.file.name, button: true, selected: widget.selected, excludeSemantics: true, onTap: widget.onOpen,
      child: Material(
        color: C.elevated,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: _tap, onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Thumbnail(file: widget.file, client: widget.client),
              if (widget.file.isVideo && widget.file.hasThumbnail)
                const Align(alignment: Alignment.bottomRight, child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.play_circle, color: Colors.white))),
              // 사진 위에 그려야 테두리가 가려지지 않는다
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: widget.selected ? C.accent : C.hairline, width: widget.selected ? 3 : 1),
                  ),
                ),
              ),
              if (widget.selected)
                const Align(alignment: Alignment.topRight, child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.check_circle, color: C.accent))),
            ],
          ),
        ),
      ),
    ),
  );
}

class Thumbnail extends StatefulWidget {
  const Thumbnail({super.key, required this.file, required this.client, this.fit = BoxFit.cover});
  final ChurchFile file;
  final DriveClient client;
  final BoxFit fit;

  @override
  State<Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<Thumbnail> {
  static final Map<String, Uint8List> _cache = {};
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _cache[widget.file.id];
    if (_bytes == null && widget.file.hasThumbnail) _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.client.thumbnail(widget.file.id);
      if (_cache.length >= 500) _cache.remove(_cache.keys.first);
      _cache[widget.file.id] = bytes;
      if (mounted) setState(() => _bytes = bytes);
    } catch (_) {} // 미리보기가 없으면 아이콘과 이름을 보여 준다
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) return Image.memory(bytes, fit: widget.fit, errorBuilder: (_, _, _) => _placeholder(context));
    return _placeholder(context);
  }

  Widget _placeholder(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(widget.file.isVideo ? Icons.videocam_outlined : widget.file.isImage ? Icons.image_outlined : Icons.description_outlined, size: 32, color: C.textSecondary),
        const SizedBox(height: 8),
        Text(widget.file.name, maxLines: 3, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}
