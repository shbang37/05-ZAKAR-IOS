import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'drive_client.dart';
import 'event_page.dart';
import 'net.dart';
import 'theme.dart';

Directory get _viewCache => Directory(p.join(Directory.systemTemp.path, 'ZAKAR-view'));

/// 크게 보려고 받은 임시 파일을 지운다. 기본 앱이 아직 쓰는 파일은 다음에 켤 때 지운다.
void clearViewCache() {
  try {
    if (_viewCache.existsSync()) _viewCache.deleteSync(recursive: true);
  } on FileSystemException {
    // 다른 앱이 열어 둔 파일이 있다
  }
}

/// 크게 보기. ←→로 넘긴다. 앱이 그릴 수 없는 형식(HEIC·영상·문서)은 Windows 기본 앱으로 연다.
class FileViewer extends StatefulWidget {
  const FileViewer({super.key, required this.files, required this.index, required this.client});
  final List<ChurchFile> files;
  final int index;
  final DriveClient client;

  @override
  State<FileViewer> createState() => _FileViewerState();
}

class _FileViewerState extends State<FileViewer> {
  late int _index = widget.index;
  File? _local;
  String? _error;
  bool _busy = false;

  ChurchFile get _file => widget.files[_index];

  @override
  void initState() {
    super.initState();
    if (_file.isViewable) _fetch();
  }

  void _move(int step) {
    final next = _index + step;
    if (next < 0 || next >= widget.files.length) return;
    setState(() {
      _index = next;
      _local = null;
      _error = null;
      _busy = false;
    });
    if (_file.isViewable) _fetch();
  }

  Future<File?> _fetch() async {
    final file = _file;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final folder = await Directory(p.join(_viewCache.path, file.id)).create(recursive: true);
      final existing = folder.listSync().whereType<File>().where((f) => !p.basename(f.path).startsWith('.')).firstOrNull;
      final local = existing ?? await widget.client.download(file, folder);
      if (!mounted || file.id != _file.id) return null;
      setState(() {
        _local = local;
        _busy = false;
      });
      return local;
    } catch (e) {
      if (mounted && file.id == _file.id) {
        setState(() {
          _error = describe(e);
          _busy = false;
        });
      }
      return null;
    }
  }

  Future<void> _openExternally() async {
    final local = _local ?? await _fetch();
    if (local == null) return;
    var opened = false;
    try {
      opened = await launchUrl(Uri.file(local.path));
    } catch (_) {}
    if (!opened && mounted) setState(() => _error = '이 파일을 열 앱을 찾지 못했습니다. 저장한 뒤 열어 주세요.');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final local = _local;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: C.background,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    Expanded(child: Text(_file.name, style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text('${_index + 1} / ${widget.files.length}', style: text.bodySmall),
                    const SizedBox(width: 12),
                    OutlinedButton(onPressed: _busy ? null : _openExternally, child: const Text('기본 앱으로 열기')),
                    IconButton(tooltip: '닫기 (Esc)', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    IconButton(tooltip: '이전', iconSize: 32, onPressed: _index > 0 ? () => _move(-1) : null, icon: const Icon(Icons.chevron_left)),
                    Expanded(
                      child: _file.isViewable && local != null
                          ? InteractiveViewer(
                              key: ValueKey(_file.id), maxScale: 6,
                              child: Center(
                                child: Image(
                                  image: ResizeImage(FileImage(local), width: 3840, allowUpscaling: false),
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const Text('사진을 표시하지 못했습니다.'),
                                ),
                              ),
                            )
                          : _preview(text),
                    ),
                    IconButton(tooltip: '다음', iconSize: 32, onPressed: _index < widget.files.length - 1 ? () => _move(1) : null, icon: const Icon(Icons.chevron_right)),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(TextTheme text) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Flexible(child: SizedBox(width: 420, height: 320, child: Thumbnail(key: ValueKey(_file.id), file: _file, client: widget.client, fit: BoxFit.contain))),
      const SizedBox(height: 20),
      if (_error != null)
        Text(_error!, style: const TextStyle(color: C.destructive))
      else if (_busy)
        const CircularProgressIndicator()
      else
        Text(_file.isImage ? '이 사진 형식은 작은 미리보기만 보여 줍니다. 원본은 기본 앱으로 열어 주세요.' : '영상과 문서는 기본 앱으로 열어 주세요.', style: text.bodySmall),
    ],
  );
}
