import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'archive_page.dart';
import 'auth.dart';
import 'collection_pages.dart';
import 'compare_page.dart';
import 'desk.dart';
import 'library.dart';
import 'native.dart';
import 'photo.dart';
import 'photo_grid.dart';
import 'review_page.dart';
import 'theme.dart';

Future<String?> _chooseFolder() => getDirectoryPath(confirmButtonText: '이 폴더 더하기');

/// 로그인한 뒤의 화면: 왼쪽 메뉴 + 정리·아카이브 (ZAKARMac의 창과 같은 구성)
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.auth, required this.library});
  final AuthService auth;
  final Library library;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Desk _desk = Desk(widget.library, widget.auth, context);
  final _focus = FocusScopeNode(debugLabel: 'home');

  /// 창으로 돌아오면 그사이 폴더에 들어온 사진을 찾는다.
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(onResume: () {
    final library = widget.library, idle = DateTime.now().difference(library.scannedAt) > const Duration(seconds: 30);
    if (library.isLoaded && library.folders.isNotEmpty && idle && !library.isScanning && !library.isAnalyzing) unawaited(library.scan());
  });

  @override
  void initState() {
    super.initState();
    widget.library.undo.clear(); // 앞사람의 되돌리기 기록을 남기지 않는다
    _lifecycle;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(widget.library.load());
      if (widget.auth.canArchive) unawaited(_desk.archive.loadEvents());
    });
  }

  @override
  void dispose() {
    Native.instance.inputMethod(true);
    _lifecycle.dispose();
    _focus.dispose();
    _desk.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance, key = event.physicalKey;
    if (event is KeyUpEvent || (keys.isAltPressed && !keys.isControlPressed) || keys.isMetaPressed) return KeyEventResult.ignored;
    // 누르고 있으면 계속 가는 것은 좌우 이동뿐이다. 휴지통 키를 누르고 있다가 여러 장을 버리지 않게.
    if (event is KeyRepeatEvent && key != PhysicalKeyboardKey.arrowLeft && key != PhysicalKeyboardKey.arrowRight) return KeyEventResult.handled;
    final press = KeyPress(key, ctrl: keys.isControlPressed, shift: keys.isShiftPressed);
    if (keys.isAltPressed) {
      const places = [PlaceKind.all, PlaceKind.groups, PlaceKind.archive];
      final number = press.digit;
      if (number == null || number > places.length || event is! KeyDownEvent) return KeyEventResult.ignored;
      _desk.go(Place(places[number - 1]));
      return KeyEventResult.handled;
    }
    // Tab으로 단추를 고른 상태의 Enter·Space는 그 단추의 것이다.
    if (!_focus.hasPrimaryFocus && _desk.look == null && (press.isEnter || key == PhysicalKeyboardKey.space)) return KeyEventResult.ignored;
    return _handle(press) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  bool _handle(KeyPress press) {
    if (press.ctrl) {
      switch (press.key) {
        case PhysicalKeyboardKey.keyZ: press.shift ? _desk.redo() : _desk.undo();
        case PhysicalKeyboardKey.keyY: _desk.redo();
        case PhysicalKeyboardKey.keyN when _desk.look == null: unawaited(_desk.newAlbum());
        case PhysicalKeyboardKey.keyO when _desk.look == null: unawaited(_pickFiles());
        case PhysicalKeyboardKey.delete when press.shift: _desk.go(const Place(PlaceKind.trash));
        default:
          if (_desk.look != null) return true;
          if (_desk.onKey?.call(press) ?? false) return true;
          final number = press.digit, albums = widget.library.albums;
          if (number == null || number > albums.length) return false;
          _desk.go(Place(PlaceKind.album, albums[number - 1].id));
      }
      return true;
    }
    if (_desk.look != null) {
      switch (press.key) {
        case PhysicalKeyboardKey.arrowLeft: _desk.moveLook(-1);
        case PhysicalKeyboardKey.arrowRight: _desk.moveLook(1);
        case PhysicalKeyboardKey.space || PhysicalKeyboardKey.escape: _desk.open(null);
      }
      return true; // 확대 중에는 뒤쪽 화면이 키를 받지 않는다
    }
    if (press.key == PhysicalKeyboardKey.f1) {
      unawaited(showShortcuts(context));
      return true;
    }
    if (press.key == PhysicalKeyboardKey.f5) {
      unawaited(widget.library.scan());
      return true;
    }
    return _desk.onKey?.call(press) ?? false;
  }

  Future<void> _pickFiles() async {
    if (!widget.auth.canArchive) return _desk.showToast('송도청 부서만 올릴 수 있습니다');
    await _desk.upload([for (final file in await openFiles(confirmButtonText: '선택')) file.path]);
  }

  List<Widget> _pickers() => [
    OutlinedButton(
      onPressed: () {
        _desk.go(const Place(PlaceKind.all));
        _desk.showToast('올릴 사진을 고른 뒤 ‘드라이브에 올리기’를 누르세요');
      },
      child: const Text('모든 사진에서 고르기'),
    ),
    if (widget.library.albums.isNotEmpty)
      PopupMenuButton<Album>(
        tooltip: '앨범 하나를 통째로 올립니다', color: C.elevated,
        onSelected: (album) => _desk.uploadPhotos(widget.library.albumPhotos(album), name: album.name),
        itemBuilder: (_) => [
          for (final album in widget.library.albums)
            PopupMenuItem(value: album, enabled: widget.library.albumCount(album) > 0, child: Text('${album.name} (${widget.library.albumCount(album)}장)')),
        ],
        child: IgnorePointer(child: OutlinedButton(onPressed: () {}, child: const Text('앨범 전체 올리기'))),
      ),
  ];

  Widget _page() => switch (_desk.place) {
    Place(kind: PlaceKind.all) => _desk.isReviewing ? const ReviewPage() : const AllPhotosPage(pick: _chooseFolder),
    Place(kind: PlaceKind.groups) => const ComparePage(),
    Place(kind: PlaceKind.favorites) => const CollectionPage(key: ValueKey('favorites')),
    Place(kind: PlaceKind.album, :final albumId) => CollectionPage(key: ValueKey(albumId), albumId: albumId),
    Place(kind: PlaceKind.archive) => ArchivePage(auth: widget.auth, onUpload: _desk.upload, pickers: _pickers()),
    Place(kind: PlaceKind.trash) => const TrashPage(),
  };

  @override
  Widget build(BuildContext context) => FocusScope(
    node: _focus, autofocus: true, onKeyEvent: _onKey,
    // 대화상자가 떠 있을 때는 한글을 쳐야 하므로 입력기를 되돌린다.
    onFocusChange: (inside) => Native.instance.inputMethod(!inside),
    child: DeskScope(
      desk: _desk,
      child: Scaffold(
        body: ListenableBuilder(
          listenable: _desk,
          builder: (context, _) => Stack(
            children: [
              Row(children: [
                _Sidebar(narrow: MediaQuery.sizeOf(context).width < 820),
                Expanded(child: _page()),
              ]),
              for (final flight in _desk.flights) _Flying(key: ObjectKey(flight), flight: flight, desk: _desk),
              if (_desk.look != null) Positioned.fill(child: _Look(look: _desk.look!, desk: _desk)),
              if (_desk.toast != null)
                Positioned(
                  left: MediaQuery.sizeOf(context).width < 820 ? 64 : 244, right: 0, bottom: 164, // 사진 정보·필름스트립·단추를 가리지 않게
                  child: IgnorePointer(
                    child: Center(
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 24), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          decoration: BoxDecoration(color: C.elevated, borderRadius: BorderRadius.circular(24), border: Border.all(color: C.hairline)),
                          child: Text(_desk.toast!),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

const _shortcuts = {
  '한 장씩 보기': {'↑ 또는 Delete': '휴지통으로 보내고 다음', '↓': '휴지통에서 살리기', '← →': '이전 / 다음', 'F': '즐겨찾기', 'Ctrl+1~9': '앨범에 넣고 다음', 'Space': '크게 보기', 'Esc': '모든 사진으로'},
  '유사 그룹': {'Enter': '삭제 예정 사진을 휴지통으로', '↑ / ↓': '삭제 예정 / 유지', '← →': '사진 옮겨 가기', 'R': '대표로 정하기', 'F': '즐겨찾기', 'S / A': '건너뛰기 / 이전 그룹'},
  '모든 사진': {'← →': '사진 고르기 (Shift = 여러 장)', 'Ctrl+A': '모두 고르기', 'Delete': '휴지통으로', 'Enter': '한 장씩 보기'},
  '어디서나': {'Ctrl+Z / Ctrl+Y': '되돌리기 / 다시 실행', 'Ctrl+N': '새 앨범', 'Ctrl+O': '드라이브에 올릴 파일 고르기', 'Ctrl+Alt+1~3': '모든 사진 / 유사 그룹 / 아카이브', 'Ctrl+Shift+Delete': '휴지통 열기', 'F5': '사진 폴더 다시 읽기'},
};

Future<void> showShortcuts(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('단축키'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final MapEntry(key: name, value: rows) in _shortcuts.entries) ...[
              Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text(name, style: Theme.of(context).textTheme.titleMedium)),
              for (final MapEntry(:key, :value) in rows.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(width: 160, child: Text(key, style: const TextStyle(color: C.accent, fontWeight: FontWeight.w600))),
                      Expanded(child: Text(value)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('닫기'))],
  ),
);

class _Look extends StatelessWidget {
  const _Look({required this.look, required this.desk});
  final QuickLook look;
  final Desk desk;

  @override
  Widget build(BuildContext context) {
    final photo = look.photos[look.index];
    return ColoredBox(
      color: C.background,
      child: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              key: ValueKey(photo.id), maxScale: 8,
              child: Image(
                image: PhotoImage(photo, 3000), fit: BoxFit.contain, semanticLabel: photo.name,
                frameBuilder: (_, child, frame, sync) => frame == null && !sync ? const Center(child: CircularProgressIndicator()) : child,
                errorBuilder: (_, _, _) => PhotoThumb(photo),
              ),
            ),
          ),
          Positioned(
            top: 0, left: 0, right: 0,
            child: Container(
              color: const Color(0xB3121115), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                spacing: 10,
                children: [
                  Expanded(child: Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Text('${look.index + 1} / ${look.photos.length}'),
                  IconButton(tooltip: '이전 (←)', onPressed: look.index > 0 ? () => desk.moveLook(-1) : null, icon: const Icon(Icons.chevron_left)),
                  IconButton(tooltip: '다음 (→)', onPressed: look.index < look.photos.length - 1 ? () => desk.moveLook(1) : null, icon: const Icon(Icons.chevron_right)),
                  IconButton(tooltip: '닫기 (Esc)', onPressed: () => desk.open(null), icon: const Icon(Icons.close)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 사진이 휴지통 아이콘으로 빨려 들어간다. 정리는 이미 끝났으므로 다음 키를 막지 않는다.
class _Flying extends StatefulWidget {
  const _Flying({super.key, required this.flight, required this.desk});
  final Flight flight;
  final Desk desk;
  @override
  State<_Flying> createState() => _FlyingState();
}

class _FlyingState extends State<_Flying> with SingleTickerProviderStateMixin {
  static final _spring = SpringSimulation(const SpringDescription(mass: 1, stiffness: 240, damping: 26), 0, 1, 0);
  static const _flight = Duration(milliseconds: 340);
  late final _total = widget.flight.delay + _flight;
  late final _clock = AnimationController(vsync: this, duration: _total);

  @override
  void initState() {
    super.initState();
    _clock.forward().whenComplete(() {
      if (mounted) widget.desk.land(widget.flight);
    });
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _clock,
    child: ClipRRect(borderRadius: BorderRadius.circular(10), child: PhotoThumb(widget.flight.photo, fit: BoxFit.contain)),
    builder: (context, child) {
      final at = (_clock.value * _total.inMilliseconds - widget.flight.delay.inMilliseconds) / 1000;
      final t = at <= 0 ? 0.0 : _spring.x(at), from = widget.flight.from, target = widget.desk.trashCenter ?? from.center;
      final fade = ((at - 0.18) / 0.15).clamp(0.0, 1.0);
      return Positioned.fromRect(
        rect: Rect.fromCenter(center: Offset.lerp(from.center, target, t)!, width: from.width, height: from.height),
        child: IgnorePointer(child: Opacity(opacity: 1 - fade, child: Transform.scale(scale: 1 - 0.88 * t, child: child))),
      );
    },
  );
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({required this.narrow});
  final bool narrow;
  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  bool _fileOver = false, _albumsOpen = true;

  @override
  Widget build(BuildContext context) {
    final desk = DeskScope.of(context), library = desk.library;
    return Container(
      width: widget.narrow ? 64 : 244,
      decoration: const BoxDecoration(color: C.card, border: Border(right: BorderSide(color: C.hairline))),
      child: ListenableBuilder(
        listenable: Listenable.merge([library, desk.archive]),
        builder: (context, _) => Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
                children: [
                  _section('라이브러리'),
                  _item(desk, const Place(PlaceKind.all), Icons.photo_library_outlined, '모든 사진', '${library.photos.length}'),
                  _item(desk, const Place(PlaceKind.groups), Icons.filter_none, '유사 그룹', '${library.groups.length}'),
                  _section('공유'),
                  DropTarget(
                    enable: desk.auth.canArchive,
                    onDragEntered: (_) => setState(() => _fileOver = true),
                    onDragExited: (_) => setState(() => _fileOver = false),
                    onDragDone: (d) {
                      setState(() => _fileOver = false);
                      desk.upload([for (final file in d.files) file.path]);
                    },
                    child: _item(
                      desk, const Place(PlaceKind.archive), Icons.inventory_2_outlined, '송도청 아카이브',
                      desk.archive.isUploading ? '${desk.archive.doneCount}/${desk.archive.queue.length}' : '',
                      onDrop: desk.auth.canArchive ? (photos) => desk.uploadPhotos(photos) : null, highlighted: _fileOver, badge: true,
                    ),
                  ),
                  _section('모음'),
                  _item(desk, const Place(PlaceKind.favorites), Icons.favorite_border, '즐겨찾기', '${library.favoritePhotos.length}'),
                  if (library.albums.isNotEmpty && !widget.narrow)
                    _Item(
                      icon: _albumsOpen ? Icons.expand_more : Icons.chevron_right, label: '앨범', count: '${library.albums.length}', narrow: false,
                      quiet: true, onTap: () => setState(() => _albumsOpen = !_albumsOpen),
                    ),
                  if (_albumsOpen || widget.narrow)
                    for (final (i, album) in library.albums.indexed) _album(desk, album, i),
                  _Item(icon: Icons.add, label: '새 앨범', narrow: widget.narrow, quiet: true, tooltip: '새 앨범 (Ctrl+N)', onTap: desk.newAlbum),
                  if (!widget.narrow) ...[
                    _section('사진 폴더'),
                    for (final folder in library.folders) _folder(desk, folder),
                    _Item(icon: Icons.create_new_folder_outlined, label: '폴더 더하기', narrow: false, quiet: true, onTap: () => pickFolder(desk, _chooseFolder)),
                    if (library.folders.isNotEmpty)
                      _Item(icon: Icons.refresh, label: '폴더 다시 읽기', narrow: false, quiet: true, tooltip: '폴더 다시 읽기 (F5)', onTap: library.scan),
                  ] else
                    _Item(
                      icon: library.missingFolders.isEmpty ? Icons.folder_open : Icons.link_off, label: '사진 폴더', narrow: true, quiet: true,
                      onTap: () => _folderMenu(desk),
                    ),
                ],
              ),
            ),
            if (library.isScanning || library.isAnalyzing) _progress(context, library),
            const Divider(height: 1, color: C.hairline),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: _item(
                desk, const Place(PlaceKind.trash), Icons.delete_outline, '휴지통', library.trashCount == 0 ? '' : '${library.trashCount}',
                onDrop: desk.trash, iconKey: desk.trashIcon, badge: true,
              ),
            ),
            _account(context, desk),
          ],
        ),
      ),
    );
  }

  Widget _section(String name) => widget.narrow
      ? const SizedBox(height: 14)
      : Padding(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
          child: Text(name, style: const TextStyle(color: C.textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
        );

  Widget _item(
    Desk desk, Place place, IconData icon, String label, String count, {
    void Function(List<Photo>)? onDrop, GlobalKey? iconKey, bool badge = false, bool highlighted = false,
    void Function(Offset)? onMenu, String? tooltip, String? keyHint,
  }) => DragTarget<DraggedPhotos>(
    onWillAcceptWithDetails: (_) => onDrop != null,
    onAcceptWithDetails: (d) => onDrop!(d.data.collect()),
    builder: (context, over, _) => _Item(
      icon: icon, label: label, count: count, narrow: widget.narrow, selected: desk.place == place, iconKey: iconKey,
      highlighted: highlighted || over.isNotEmpty, badge: badge, onTap: () => desk.go(place), onMenu: onMenu, tooltip: tooltip, keyHint: keyHint,
    ),
  );

  Widget _album(Desk desk, Album album, int i) => _item(
    desk, Place(PlaceKind.album, album.id), Icons.folder_outlined, album.name, '${desk.library.albumCount(album)}',
    tooltip: album.name, keyHint: i < 9 ? 'Ctrl+${i + 1}' : null,
    onDrop: (photos) => desk.addToAlbum(album, photos),
    onMenu: (at) async {
      final pick = await showMenu<String>(
        context: context, color: C.elevated, position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
        items: const [PopupMenuItem(value: 'rename', child: Text('이름 바꾸기')), PopupMenuItem(value: 'delete', child: Text('앨범 지우기 (사진은 그대로)'))],
      );
      if (pick == 'delete') {
        desk.library.deleteAlbum(album);
        desk.showToast('‘${album.name}’ 앨범을 지웠습니다 — Ctrl+Z로 되돌릴 수 있어요');
      } else if (pick == 'rename' && mounted) {
        final name = await askText(
          context, title: '앨범 이름 바꾸기', label: '앨범 이름', action: '바꾸기', initial: album.name,
          check: (value) => desk.library.checkAlbumName(value, except: album),
        );
        if (name != null) desk.library.renameAlbum(album, name);
      }
    },
  );

  Widget _folder(Desk desk, String path) {
    final missing = desk.library.missingFolders.contains(path);
    return Tooltip(
      message: path, waitDuration: const Duration(milliseconds: 600),
      child: Padding(
        padding: const EdgeInsets.only(left: 10),
        child: Row(
          children: [
            Icon(missing ? Icons.link_off : Icons.folder_open, size: 18, color: C.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                missing ? '${p.basename(path)} · 연결 안 됨' : p.basename(path).isEmpty ? path : p.basename(path),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: missing ? C.destructive : C.textSecondary),
              ),
            ),
            IconButton(
              tooltip: '목록에서 빼기', iconSize: 16, visualDensity: VisualDensity.compact, icon: const Icon(Icons.close),
              onPressed: () => _removeFolder(desk, path),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _folderMenu(Desk desk) async {
    final library = desk.library, box = context.findRenderObject()! as RenderBox, right = box.localToGlobal(Offset(box.size.width, 0));
    final pick = await showMenu<String>(
      context: context, color: C.elevated, position: RelativeRect.fromLTRB(right.dx, right.dy + 120, right.dx, 0),
      items: [
        const PopupMenuItem(value: '+', child: Text('폴더 더하기')),
        const PopupMenuItem(value: 'r', child: Text('폴더 다시 읽기 (F5)')),
        for (final folder in library.folders)
          PopupMenuItem(value: folder, child: Text('목록에서 빼기: ${p.basename(folder)}${library.missingFolders.contains(folder) ? ' (연결 안 됨)' : ''}')),
      ],
    );
    if (!mounted || pick == null) return;
    if (pick == '+') return pickFolder(desk, _chooseFolder);
    pick == 'r' ? unawaited(library.scan()) : await _removeFolder(desk, pick);
  }

  Future<void> _removeFolder(Desk desk, String path) async {
    final ok = await confirm(
      context, title: '이 폴더를 목록에서 뺄까요?', action: '빼기',
      message: '$path\n\nZAKAR에서만 안 보이게 되고, 폴더와 사진 파일은 그대로 있습니다.',
    );
    if (ok) desk.library.removeFolder(path);
  }

  Widget _progress(BuildContext context, Library library) {
    final label = library.isScanning ? '사진 읽는 중… ${library.scannedCount}장' : '비슷한 사진 찾는 중… ${library.groups.length}개 그룹';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 10,
        children: [
          Tooltip(message: label, child: const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))),
          if (!widget.narrow) Expanded(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        ],
      ),
    );
  }

  Widget _account(BuildContext context, Desk desk) {
    Future<void> signOut() async {
      final ok = await confirm(
        context, title: '로그아웃할까요?', action: '로그아웃',
        message: desk.archive.isUploading ? '지금 올리는 파일까지만 올라가고 나머지는 멈춥니다.' : '다시 쓰려면 로그인해야 합니다.',
      );
      if (ok) await desk.auth.signOut();
    }

    Widget tool(String name, IconData icon, VoidCallback onPressed) => IconButton(
      tooltip: name, onPressed: onPressed, icon: Icon(icon, size: 18, color: C.textSecondary),
      padding: EdgeInsets.zero, constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    );
    final tools = [
      tool('되돌리기 (Ctrl+Z)', Icons.undo, desk.undo),
      if (!widget.narrow) tool('다시 실행 (Ctrl+Y)', Icons.redo, desk.redo),
      tool('단축키 (F1)', Icons.keyboard_outlined, () => showShortcuts(context)),
      tool('로그아웃', Icons.logout, signOut),
    ];
    return Container(
      padding: EdgeInsets.fromLTRB(widget.narrow ? 0 : 14, 6, widget.narrow ? 0 : 6, 6),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.hairline))),
      child: widget.narrow
          ? Center(child: Column(children: tools))
          : Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(desk.auth.user?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(desk.auth.user?.department ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                ...tools,
              ],
            ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.icon, required this.label, required this.narrow, required this.onTap, this.count = '', this.selected = false,
    this.highlighted = false, this.badge = false, this.quiet = false, this.iconKey, this.onMenu, this.tooltip, this.keyHint,
  });
  final IconData icon;
  final String label, count;
  final bool narrow, selected, highlighted, badge, quiet;
  final GlobalKey? iconKey;
  final VoidCallback onTap;
  final void Function(Offset)? onMenu;
  final String? tooltip, keyHint;

  @override
  Widget build(BuildContext context) {
    final color = selected ? C.accent : quiet ? C.textSecondary : C.text;
    final number = badge && count.isNotEmpty
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(10)),
            child: Text(count, style: const TextStyle(color: C.onAccent, fontSize: 12, fontWeight: FontWeight.w700)),
          )
        : Text(count, style: const TextStyle(color: C.textSecondary, fontSize: 12));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Tooltip(
        message: tooltip ?? (narrow ? label : ''), waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: selected || highlighted ? C.elevated : Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: highlighted ? C.accent : Colors.transparent, width: 2)),
          child: InkWell(
            borderRadius: BorderRadius.circular(10), onTap: onTap,
            onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: narrow ? 0 : 10, vertical: 9),
              child: narrow
                  ? Column(spacing: 2, children: [Icon(icon, key: iconKey, size: 20, color: color), if (badge && count.isNotEmpty) FittedBox(child: number)])
                  : Row(
                      spacing: 10,
                      children: [
                        Icon(icon, key: iconKey, size: 20, color: color),
                        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontWeight: selected ? FontWeight.w600 : null))),
                        if (keyHint != null) Text(keyHint!, style: const TextStyle(color: C.textSecondary, fontSize: 11)),
                        number,
                        if (onMenu != null)
                          Builder(
                            builder: (context) => InkWell(
                              onTap: () => onMenu!((context.findRenderObject()! as RenderBox).localToGlobal(Offset.zero)),
                              child: const Icon(Icons.more_horiz, size: 18, color: C.textSecondary, semanticLabel: '앨범 메뉴'),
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
}
