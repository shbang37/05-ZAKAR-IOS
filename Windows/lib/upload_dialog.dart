import 'dart:io';

import 'package:flutter/material.dart';

import 'archive.dart';
import 'drive_client.dart';
import 'files.dart';
import 'theme.dart';

class UploadPlan {
  UploadPlan(this.files, this.name, this.year);
  final List<File> files;
  final String name;
  final int year;
}

/// 올릴 파일의 행사 이름과 연도를 정한다.
class UploadDialog extends StatefulWidget {
  const UploadDialog({super.key, required this.paths, required this.events, this.name = ''});
  final List<String> paths;
  final List<ChurchEvent> events;
  final String name;

  @override
  State<UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<UploadDialog> {
  late final _name = TextEditingController(text: widget.name);
  final _thisYear = DateTime.now().year;
  late int _year = _thisYear;
  FileSelection? _selection;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    FileSelection.collect(widget.paths).then((found) {
      if (!mounted) return;
      setState(() {
        _selection = found;
        if (found.year case final year? when year <= _thisYear + 1) _year = year;
      });
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _trimmed => _name.text.trim();
  bool get _canStart => (_selection?.files.isNotEmpty ?? false) && _trimmed.isNotEmpty;

  void _submit() {
    if (_canStart) Navigator.pop(context, UploadPlan(_selection!.files, _trimmed, _year));
  }

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final selection = _selection;
    final count = selection?.files.length ?? 0;
    return AlertDialog(
      title: const Text('송도청 드라이브에 올리기'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            if (selection == null)
              const Row(
                spacing: 10,
                children: [SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)), Text('파일을 확인하는 중…')],
              )
            else ...[
              Text(
                count == 0 ? '올릴 수 있는 파일이 없습니다.' : '$count개를 원본 화질로 올립니다.',
                style: TextStyle(color: count == 0 ? C.destructive : C.text),
              ),
              if (selection.skipped > 0) Text('사진·영상·문서가 아니거나 빈 파일 ${selection.skipped}개는 뺐습니다.', style: small),
            ],
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: TextField(
                    controller: _name, autofocus: true, maxLength: 60, onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(labelText: '행사 이름 (예: 여름 수련회)', counterText: ''),
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<int>(
                    key: ValueKey(_year),
                    initialValue: _year,
                    isExpanded: true, // 글자를 크게 써도 넘치지 않게
                    decoration: const InputDecoration(labelText: '연도'),
                    items: [for (var y = _thisYear + 1; y >= 2000; y--) DropdownMenuItem(value: y, child: Text('$y년'))],
                    onChanged: (y) => setState(() => _year = y ?? _year),
                  ),
                ),
              ],
            ),
            if (widget.events.isNotEmpty)
              MenuAnchor(
                menuChildren: [
                  for (final event in widget.events)
                    MenuItemButton(
                      onPressed: () => setState(() {
                        _name.text = event.name;
                        _year = event.year;
                      }),
                      child: Text('${event.year} · ${event.name}'),
                    ),
                ],
                builder: (context, menu, _) => TextButton.icon(
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                  icon: const Icon(Icons.expand_more, size: 18), label: const Text('있는 행사에 더하기'),
                ),
              ),
            Text(Archive.folderPreview(_trimmed, _year), style: small),
            const Text('송도청 사용자 모두가 볼 수 있습니다. 잘못 올린 자료는 올린 사람과 관리자가 행사별 자료에서 지울 수 있습니다.'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(onPressed: _canStart ? _submit : null, child: Text('원본 $count개 올리기')),
      ],
    );
  }
}
