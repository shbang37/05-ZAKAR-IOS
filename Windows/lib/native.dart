import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

enum RecycleResult { recycled, noRecycleBin, failed }

class Pixels {
  Pixels(this.bgra, this.width, this.height);
  final Uint8List bgra;
  final int width, height;
}

/// Windows에만 있는 기능. 맥(개발·시험)에서는 아무 일도 하지 않는다.
class Native {
  static Native instance = Platform.isWindows ? _WindowsNative() : Native();

  /// Windows 휴지통으로 보낸다. 휴지통이 없는 곳이면 지우지 않는다.
  Future<RecycleResult> recycle(String path) async => RecycleResult.failed;

  /// 탐색기 미리보기 (HEIC·RAW처럼 앱이 직접 그리지 못하는 사진)
  Future<Pixels?> thumbnail(String path, int size) async => null;

  String? picturesFolder() => null;

  /// 끄면 한글 입력 상태에서도 글자 단축키가 먹는다.
  void inputMethod(bool enabled) {}
}

class _WindowsNative extends Native {
  int _busy = 0;

  @override
  Future<RecycleResult> recycle(String path) async => RecycleResult.values[await Isolate.run(() => _recycle(path))];

  @override
  Future<Pixels?> thumbnail(String path, int size) async {
    while (_busy >= 3) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    _busy++;
    try {
      return await Isolate.run(() => _thumbnail(path, size));
    } finally {
      _busy--;
    }
  }

  @override
  String? picturesFolder() => using((arena) {
    final out = arena<Uint16>(1024).cast<Utf16>();
    final get = DynamicLibrary.executable()
        .lookupFunction<Int32 Function(Pointer<Utf16>, Int32), int Function(Pointer<Utf16>, int)>('zakar_pictures');
    return get(out, 1024) == 1 ? out.toDartString() : null;
  });

  @override
  void inputMethod(bool enabled) => DynamicLibrary.executable()
      .lookupFunction<Void Function(Int32), void Function(int)>('zakar_input_method')(enabled ? 1 : 0);
}

int _recycle(String path) => using((arena) => DynamicLibrary.executable()
    .lookupFunction<Int32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('zakar_recycle')(
      path.toNativeUtf16(allocator: arena),
    ));

Pixels? _thumbnail(String path, int size) => using((arena) {
  final out = arena<Uint8>(size * size * 4), width = arena<Int32>(), height = arena<Int32>();
  final get = DynamicLibrary.executable().lookupFunction<
    Int32 Function(Pointer<Utf16>, Int32, Pointer<Uint8>, Pointer<Int32>, Pointer<Int32>),
    int Function(Pointer<Utf16>, int, Pointer<Uint8>, Pointer<Int32>, Pointer<Int32>)
  >('zakar_thumbnail');
  if (get(path.toNativeUtf16(allocator: arena), size, out, width, height) != 1) return null;
  return Pixels(Uint8List.fromList(out.asTypedList(width.value * height.value * 4)), width.value, height.value);
});

/// OneDrive 같은 클라우드 자리 표시 파일이면 폴더인지 알려 주고, 바로 가기·연결 폴더면 null.
({bool folder})? cloudLink(String path) {
  if (!Platform.isWindows) return null;
  final kernel = DynamicLibrary.open('kernel32.dll');
  final find = kernel.lookupFunction<IntPtr Function(Pointer<Utf16>, Pointer<Uint32>), int Function(Pointer<Utf16>, Pointer<Uint32>)>('FindFirstFileW');
  final close = kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>('FindClose');
  return using((arena) {
    final data = arena<Uint32>(160); // WIN32_FIND_DATAW (592바이트): [0] 속성, [9] 연결 종류
    final handle = find(path.toNativeUtf16(allocator: arena), data);
    if (handle == -1) return null;
    close(handle);
    return data[9] & 0xffff0fff == 0x9000001a ? (folder: data[0] & 0x10 != 0) : null; // IO_REPARSE_TAG_CLOUD*
  });
}

const _offline = 0x1000, _recallOnOpen = 0x40000, _recallOnDataAccess = 0x400000, _hidden = 0x2;

/// 파일 속성을 읽는 함수. 아이솔레이트 안에서 한 번 찾아 여러 번 쓴다.
({bool cloudOnly, bool hidden}) Function(String) fileAttributes() {
  if (!Platform.isWindows) return (_) => (cloudOnly: false, hidden: false);
  final get = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Uint32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('GetFileAttributesW');
  return (path) => using((arena) {
    final flags = get(path.toNativeUtf16(allocator: arena));
    if (flags == 0xffffffff) return (cloudOnly: false, hidden: false);
    return (
      cloudOnly: flags & (_offline | _recallOnOpen | _recallOnDataAccess) != 0,
      hidden: flags & _hidden != 0,
    );
  });
}
