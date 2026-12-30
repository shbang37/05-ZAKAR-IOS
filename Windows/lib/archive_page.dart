import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'archive.dart';
import 'auth.dart';
import 'drive_client.dart';
import 'event_page.dart';
import 'photo_grid.dart';
import 'theme.dart';

class ArchivePage extends StatefulWidget {
  const ArchivePage({super.key, required this.auth, required this.onUpload, this.pickers = const []});
  final AuthService auth;
  final Future<void> Function(List<String> paths) onUpload;

  /// 정리한 사진과 앨범에서 고르는 단추
  final List<Widget> pickers;

  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<ArchivePage> {
  late final Archive _archive = widget.auth.archive;
  bool _dropping = false;

  @override
  void initState() {
    super.initState();
    if (widget.auth.canArchive && !_archive.hasLoaded) WidgetsBinding.instance.addPostFrameCallback((_) => _archive.loadEvents());
  }

  Future<void> _pickFiles() async => widget.onUpload([for (final f in await openFiles(confirmButtonText: '선택')) f.path]);

  Future<void> _pickFolder() async {
    final path = await getDirectoryPath(confirmButtonText: '폴더 선택');
    if (path != null) await widget.onUpload([path]);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (!widget.auth.canArchive) return _notice;
    return ListenableBuilder(
      listenable: _archive,
      builder: (context, _) => Column(children: [const PageHeader(title: '송도청 아카이브'), Expanded(child: _content(text))]),
    );
  }

  static const _notice = EmptyNotice(
    icon: Icons.group_off_outlined, title: '송도청 전용 아카이브입니다', note: '부서가 송도청인 승인된 사용자만 올리고 볼 수 있습니다.',
  );

  Widget _content(TextTheme text) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _dropArea(text),
            if (_archive.queue.isNotEmpty) ...[const SizedBox(height: 20), _queueCard(text)],
            const SizedBox(height: 28),
            ..._events(text),
          ],
        ),
      ),
    ),
  );

  Widget _dropArea(TextTheme text) => DropTarget(
    onDragEntered: (_) => setState(() => _dropping = true),
    onDragExited: (_) => setState(() => _dropping = false),
    onDragDone: (details) {
      setState(() => _dropping = false);
      widget.onUpload([for (final f in details.files) f.path]);
    },
    child: CardBox(
      highlighted: _dropping,
      child: Column(
        children: [
          const SizedBox(height: 8),
          const Icon(Icons.upload_file_outlined, size: 36, color: C.accent),
          const SizedBox(height: 12),
          Text('사진·영상·문서나 폴더를 여기로 끌어다 놓으세요', style: text.titleMedium),
          const SizedBox(height: 4),
          Text('원본 화질로 연도와 행사별 폴더에 저장됩니다.', style: text.bodySmall),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10, runSpacing: 10, alignment: WrapAlignment.center,
            children: [
              FilledButton(onPressed: _pickFiles, child: const Text('파일 선택')),
              OutlinedButton(onPressed: _pickFolder, child: const Text('폴더 선택')),
              ...widget.pickers,
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  Widget _queueCard(TextTheme text) {
    final failures = _archive.failures;
    final current = _archive.queue.where((i) => i.status == ItemStatus.uploading).firstOrNull;
    return CardBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _archive.isUploading ? '올리는 중' : failures.isEmpty ? '모두 올렸습니다' : '올리지 못한 항목이 있습니다',
                  style: text.titleMedium,
                ),
              ),
              Text('${_archive.doneCount} / ${_archive.queue.length}', style: const TextStyle(color: C.accent)),
            ],
          ),
          LinearProgressIndicator(value: _archive.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
          if (current != null) ...[
            Row(
              children: [
                Expanded(child: Text(current.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text('${(current.progress * 100).floor()}%'),
              ],
            ),
            Text('끝날 때까지 ZAKAR를 끄지 말고 노트북 덮개를 열어 두세요.', style: text.bodySmall),
          ],
          for (final item in failures.take(5))
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(item.reason ?? '', style: const TextStyle(color: C.destructive)),
              ],
            ),
          if (failures.length > 5) Text('그 밖에 ${failures.length - 5}개', style: text.bodySmall),
          if (!_archive.isUploading)
            Wrap(
              spacing: 10,
              children: [
                if (failures.isNotEmpty) FilledButton(onPressed: _archive.retryFailed, child: const Text('다시 시도')),
                if (_archive.doneCount > 0) OutlinedButton(onPressed: _archive.clearCompleted, child: const Text('완료 목록 지우기')),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> _events(TextTheme text) {
    final years = <int, List<ChurchEvent>>{};
    for (final event in _archive.events) {
      (years[event.year] ??= []).add(event);
    }
    return [
      Row(
        children: [
          Expanded(child: Text('행사별 자료', style: text.titleLarge)),
          TextButton.icon(
            onPressed: _archive.isLoading ? null : _archive.loadEvents,
            icon: const Icon(Icons.refresh, size: 18), label: const Text('새로고침'),
          ),
        ],
      ),
      if (_archive.error != null)
        Text(_archive.error!, style: const TextStyle(color: C.destructive))
      else if (!_archive.hasLoaded)
        const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
      else if (_archive.events.isEmpty)
        Text('아직 올린 자료가 없습니다.', style: text.bodySmall),
      for (final year in years.keys.toList()..sort((a, b) => b - a)) ...[
        Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: Text('$year년', style: text.bodySmall)),
        Wrap(
          spacing: 10, runSpacing: 10,
          children: [
            for (final event in years[year]!)
              SizedBox(
                width: 296,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(backgroundColor: C.card, alignment: Alignment.centerLeft),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => EventPage(event: event, client: _archive.client)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_outlined, color: C.accent, size: 20),
                      const SizedBox(width: 10),
                      Expanded(child: Text(event.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    ];
  }
}
