import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desk.dart';
import 'library.dart';
import 'native.dart';
import 'photo.dart';
import 'photo_grid.dart';
import 'theme.dart';

Future<void> pickFolder(Desk desk, Future<String?> Function() pick) async {
  final path = await pick();
  if (path == null) return;
  final problem = desk.library.addFolder(path);
  if (problem != null) desk.showToast(problem);
}

/// 격자 화면들이 함께 쓰는 것: 고른 사진과 키
mixin GridKeys<T extends StatefulWidget> on State<T> {
  final selection = Selection();
  late final Desk desk;
  late final bool Function(KeyPress) _keys = onKey;
  bool _ready = false;
  bool onKey(KeyPress press);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final found = DeskScope.of(context);
    if (_ready) return;
    _ready = true;
    desk = found..onKey = _keys;
  }

  @override
  void dispose() {
    if (desk.onKey == _keys) desk.onKey = null;
    selection.dispose();
    super.dispose();
  }

  bool commonKey(KeyPress press, List<Photo> photos) {
    if (press.ctrl && press.key == PhysicalKeyboardKey.keyA) {
      selection.set({for (final photo in photos) photo.id}, anchor: photos.firstOrNull?.id);
      return true;
    }
    if (press.key == PhysicalKeyboardKey.escape && selection.ids.isNotEmpty) {
      selection.clear();
      return true;
    }
    final step = switch (press.key) { PhysicalKeyboardKey.arrowLeft => -1, PhysicalKeyboardKey.arrowRight => 1, _ => 0 };
    if (step != 0 && !press.ctrl && photos.isNotEmpty) {
      final at = photos.indexWhere((photo) => photo.id == selection.anchor), next = photos[(at < 0 ? 0 : at + step).clamp(0, photos.length - 1)].id;
      selection.set({if (press.shift) ...selection.ids, next}, anchor: next);
      selection.reveal?.call(next);
      return true;
    }
    final chosen = press.ctrl ? <Photo>[] : selection.of(photos);
    if (chosen.isEmpty) return false;
    if (press.key == PhysicalKeyboardKey.space) {
      look(photos, chosen.first);
    } else if (press.key == PhysicalKeyboardKey.keyF) {
      chosen.length == 1 ? desk.toggleFavorite(chosen.first) : desk.showToast('즐겨찾기는 한 장씩 골라 주세요');
    } else {
      return false;
    }
    return true;
  }

  void look(List<Photo> photos, Photo photo, {bool select = true}) => desk.open(QuickLook(photos, photos.indexWhere((x) => x.id == photo.id),
      onMove: select ? (i) => selection.set({photos[i].id}, anchor: photos[i].id) : null));

  List<Widget> selectionActions(List<Photo> photos, {bool upload = true, String name = '', VoidCallback? onTrash}) => [
    if (selection.ids.isNotEmpty) ...[
      Text('${selection.ids.length}장 선택', style: const TextStyle(color: C.accent)),
      TextButton(onPressed: selection.clear, child: const Text('선택 해제')),
      if (upload && desk.auth.canArchive)
        OutlinedButton(onPressed: () => desk.uploadPhotos(selection.of(photos), name: name), child: const Text('드라이브에 올리기')),
      if (onTrash != null) OutlinedButton(onPressed: onTrash, child: const Text('휴지통으로 (Delete)')),
    ],
  ];

  Map<String, void Function(List<Photo>)> photoMenu(List<Photo> targets) => {
    if (targets.length == 1) (desk.library.isFavorite(targets.first.id) ? '즐겨찾기 해제' : '즐겨찾기'): (t) => desk.toggleFavorite(t.first),
    for (final album in desk.library.albums) '‘${album.name}’ 앨범에 넣기': (t) => desk.addToAlbum(album, t),
    if (desk.auth.canArchive) '송도청 드라이브에 올리기 (${targets.length}장)…': (t) => desk.uploadPhotos(t),
    '휴지통으로 보내기 (${targets.length}장)': (t) {
      desk.trash(t);
      selection.clear();
    },
  };
}

class AllPhotosPage extends StatefulWidget {
  const AllPhotosPage({super.key, required this.pick});
  final Future<String?> Function() pick;
  @override
  State<AllPhotosPage> createState() => _AllPhotosPageState();
}

class _AllPhotosPageState extends State<AllPhotosPage> with GridKeys {
  String? _from;

  @override
  void didChangeDependencies() {
    final first = !_ready;
    super.didChangeDependencies();
    if (!first || desk.reviewId == null) return;
    _from = desk.reviewId; // 리뷰에서 마지막으로 본 사진
    selection.set({_from!}, anchor: _from);
  }

  void _review([Photo? photo]) => desk.startReview(
    photo?.id ?? (selection.ids.contains(selection.anchor) ? selection.anchor : selection.of(desk.library.photos).firstOrNull?.id),
  );

  void _trash() {
    desk.trash(selection.of(desk.library.photos));
    selection.clear();
  }

  @override
  bool onKey(KeyPress press) {
    if (press.isEnter) {
      _review();
    } else if (selection.ids.isNotEmpty && !press.ctrl && (press.isTrash || press.key == PhysicalKeyboardKey.arrowUp)) {
      _trash();
    } else {
      return commonKey(press, desk.library.photos);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context), library = desk.library;
    return ListenableBuilder(
      listenable: Listenable.merge([library, selection]),
      builder: (context, _) {
        if (library.loadFailed) {
          return EmptyNotice(
            icon: Icons.lock_clock_outlined, title: '정리 기록을 열지 못했습니다',
            note: '백신이나 백업 프로그램이 잠깐 붙잡고 있을 수 있습니다. 기록과 사진은 그대로 있습니다.',
            children: [FilledButton(onPressed: library.load, child: const Text('다시 열기'))],
          );
        }
        if (!library.isLoaded) return const Center(child: CircularProgressIndicator());
        if (library.folders.isEmpty) return _firstRun(library);
        final photos = library.photos;
        final cloud = library.cloudOnlyCount;
        return Column(
          children: [
            PageHeader(
              title: '모든 사진', detail: '${photos.length}장',
              hint: selection.ids.isEmpty ? '클릭 선택 · Ctrl·Shift로 여러 장 · 빈 곳 끌어 범위 선택 · 더블클릭 크게 보며 고르기' : null,
              actions: [
                ...selectionActions(photos, onTrash: _trash),
                FilledButton(onPressed: photos.isEmpty ? null : _review, child: const Text('한 장씩 보기')),
              ],
            ),
            if (cloud > 0)
              Container(
                width: double.infinity, color: C.elevated, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text('$cloud장은 OneDrive에만 있어 유사 분석에서 뺐습니다. 파일 탐색기에서 "이 장치에 항상 유지"로 내려받으면 함께 찾습니다.', style: Theme.of(context).textTheme.bodySmall),
              ),
            Expanded(
              child: photos.isNotEmpty
                  ? PhotoGrid(
                      photos: photos, selection: selection, scrollTo: _from, onOpen: _review,
                      menu: (targets) => {'이 사진부터 한 장씩 보기': (t) => _review(t.first), ...photoMenu(targets)},
                    )
                  : library.isScanning
                  ? const Center(child: CircularProgressIndicator())
                  : EmptyNotice(
                      icon: Icons.photo_library_outlined, title: '사진이 없습니다',
                      note: library.missingFolders.isEmpty ? '고른 폴더에 사진이 없습니다. 다른 폴더를 더해 보세요.' : '폴더를 찾지 못했습니다. 외장하드나 USB를 연결한 뒤 F5를 눌러 주세요.',
                      children: [FilledButton(onPressed: () => pickFolder(desk, widget.pick), child: const Text('폴더 더하기'))],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _firstRun(Library library) {
    final pictures = Native.instance.picturesFolder();
    return EmptyNotice(
      icon: Icons.create_new_folder_outlined, title: '정리할 사진 폴더를 골라 주세요',
      note: '고른 폴더 안의 사진만 보여 줍니다. 사진은 지금 자리에 그대로 두고, 휴지통을 비울 때만 Windows 휴지통으로 보냅니다.',
      children: [
        if (pictures != null)
          FilledButton(
            onPressed: () {
              final problem = library.addFolder(pictures);
              if (problem != null) desk.showToast(problem);
            },
            child: const Text('‘사진’ 폴더로 시작'),
          ),
        OutlinedButton(onPressed: () => pickFolder(desk, widget.pick), child: Text(pictures == null ? '폴더 고르기' : '다른 폴더 고르기')),
      ],
    );
  }
}

/// 즐겨찾기와 앨범
class CollectionPage extends StatefulWidget {
  const CollectionPage({super.key, this.albumId});
  final int? albumId;
  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> with GridKeys {
  Album? get _album => widget.albumId == null ? null : desk.library.album(widget.albumId!);
  List<Photo> get _photos => _album == null ? desk.library.favoritePhotos : desk.library.albumPhotos(_album!);

  @override
  bool onKey(KeyPress press) => commonKey(press, _photos);

  void _takeOut(List<Photo> targets) {
    final album = _album;
    if (album != null) {
      desk.library.removeFromAlbum(album, targets);
      desk.showToast('앨범에서 ${targets.length}장 뺐습니다. 사진은 그대로 있습니다');
    } else {
      desk.library.setFavorites(targets, false);
      desk.showToast('즐겨찾기 ${targets.length}장 해제');
    }
    selection.clear();
  }

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([desk.library, selection]),
      builder: (context, _) {
        final album = _album, photos = _photos;
        if (widget.albumId != null && album == null) {
          return const EmptyNotice(icon: Icons.folder_off_outlined, title: '지운 앨범입니다', note: 'Ctrl+Z를 누르면 되돌릴 수 있습니다.');
        }
        final number = album == null ? 0 : desk.library.albums.indexOf(album) + 1;
        return Column(
          children: [
            PageHeader(
              title: album?.name ?? '즐겨찾기', detail: '${photos.length}장',
              actions: [
                ...selectionActions(photos, name: album?.name ?? ''),
                if (selection.ids.isNotEmpty)
                  OutlinedButton(onPressed: () => _takeOut(selection.of(photos)), child: Text(album == null ? '즐겨찾기 해제' : '앨범에서 빼기'))
                else if (desk.auth.canArchive && photos.isNotEmpty)
                  OutlinedButton(
                    onPressed: () => desk.uploadPhotos(photos, name: album?.name ?? ''), child: const Text('모두 드라이브에 올리기'),
                  ),
              ],
            ),
            Expanded(
              child: photos.isEmpty
                  ? EmptyNotice(
                      icon: album == null ? Icons.favorite_border : Icons.folder_outlined,
                      title: album == null ? '즐겨찾기한 사진이 없습니다' : '앨범이 비어 있습니다',
                      note: album == null ? '사진을 볼 때 F를 누르면 여기에 모입니다.'
                          : '사진을 이 앨범으로 끌어다 놓거나${number <= 9 ? ', 한 장씩 볼 때 Ctrl+$number을 누르세요.' : ' 놓으세요.'}',
                    )
                  : PhotoGrid(
                      photos: photos, selection: selection, onOpen: (photo) => look(photos, photo),
                      menu: (targets) => {
                        '크게 보기': (t) => look(photos, t.first), if (album != null) '앨범에서 빼기 (${targets.length}장)': _takeOut, ...photoMenu(targets),
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class TrashPage extends StatefulWidget {
  const TrashPage({super.key});
  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> with GridKeys {
  List<Photo> get _targets => selection.ids.isEmpty ? desk.library.trash : selection.of(desk.library.trash);

  @override
  bool onKey(KeyPress press) {
    if (press.key == PhysicalKeyboardKey.keyF) return false;
    if (press.key == PhysicalKeyboardKey.space && !press.ctrl && selection.ids.isNotEmpty) {
      look(desk.library.trash, selection.of(desk.library.trash).first, select: false);
      return true;
    }
    return commonKey(press, desk.library.trash);
  }

  void _restore(List<Photo> targets) {
    desk.library.restore(targets, name: targets.length == 1 ? '복원' : '${targets.length}장 복원');
    desk.showToast('${targets.length}장 복원 — Ctrl+Z로 되돌릴 수 있어요');
    selection.clear();
  }

  Future<void> _empty() async {
    final targets = _targets, count = targets.length;
    final cloud = targets.any((photo) => photo.cloudOnly || photo.path.toLowerCase().contains('onedrive'));
    final ok = await confirm(
      context, title: '$count장을 Windows 휴지통으로 보낼까요?', action: '$count장 보내기',
      message: 'Windows 휴지통을 비우기 전까지는 거기서 되찾을 수 있습니다. ZAKAR의 Ctrl+Z로는 되돌릴 수 없습니다.'
          '${cloud ? '\n\nOneDrive 폴더의 사진은 OneDrive와 다른 기기에서도 함께 지워집니다.' : ''}',
    );
    if (!ok || !mounted) return;
    final progress = ValueNotifier(0), navigator = Navigator.of(context);
    var isOpen = true; // 도중에 로그아웃되면 창이 먼저 닫힌다
    unawaited(showDialog<void>(
      context: context, barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: ValueListenableBuilder(
            valueListenable: progress,
            builder: (_, done, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 14,
              children: [Text('Windows 휴지통으로 보내는 중… $done / $count'), LinearProgressIndicator(value: done / count)],
            ),
          ),
        ),
      ),
    ).whenComplete(() => isOpen = false));
    final result = await desk.library.emptyTrash(targets, (done) => progress.value = done);
    if (isOpen) navigator.pop();
    if (!mounted) return;
    selection.clear();
    if (result.kept == 0) return desk.showToast('${result.recycled}장을 Windows 휴지통으로 보냈습니다');
    await showError(context, '${result.kept}장은 지우지 않았습니다', [
      if (result.recycled > 0) '${result.recycled}장은 Windows 휴지통으로 보냈습니다.',
      if (result.noRecycleBin > 0) '${result.noRecycleBin}장은 Windows 휴지통에 넣을 수 없습니다(USB·네트워크 드라이브, 꺼 둔 휴지통, 너무 큰 파일 등). 지우면 되찾을 수 없어 그대로 두었습니다. 필요하면 파일 탐색기에서 직접 지워 주세요.',
      if (result.cloudOnly > 0) '${result.cloudOnly}장은 OneDrive에만 있어 Windows 휴지통에서 되찾을 수 없습니다. 파일 탐색기에서 내려받은 뒤 비워 주세요.',
      if (result.changed > 0) '${result.changed}장은 휴지통에 넣은 뒤 파일이 바뀌었습니다. F5로 다시 읽고 확인해 주세요.',
      if (result.failed > 0) '${result.failed}장은 다른 앱이 쓰고 있거나, 권한이 없거나, 폴더 경로가 너무 깁니다. 그 앱을 닫고 다시 해 주세요.',
    ].join('\n\n'));
  }

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([desk.library, selection]),
      builder: (context, _) {
        final photos = desk.library.trash, some = selection.ids.isNotEmpty;
        return Column(
          children: [
            PageHeader(
              title: '휴지통', detail: '${photos.length}장', hint: some ? null : '비우기 전까지 파일은 원래 자리에 그대로 있습니다',
              actions: photos.isEmpty ? const [] : [
                ...selectionActions(photos, upload: false),
                OutlinedButton(onPressed: () => _restore(_targets), child: Text(some ? '선택 복원' : '모두 복원')),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: C.destructive),
                  onPressed: _empty, child: Text(some ? '선택 비우기' : '비우기'),
                ),
              ],
            ),
            Expanded(
              child: photos.isEmpty
                  ? const EmptyNotice(icon: Icons.delete_outline, title: '휴지통이 비어 있습니다', note: '정리한 사진이 여기 모입니다. 비우기 전까지 복원할 수 있어요.')
                  : PhotoGrid(
                      photos: photos, selection: selection, toggleOnClick: true, dimTrashed: false, onOpen: (photo) => look(photos, photo, select: false),
                      menu: (targets) => {'크게 보기': (t) => look(photos, t.first, select: false), '복원 (${targets.length}장)': _restore},
                      footer: (photo) => FilledButton(
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                        onPressed: () => _restore([photo]), child: const Text('복원'),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}
