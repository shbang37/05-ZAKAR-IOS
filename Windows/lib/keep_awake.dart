import 'dart:ffi';
import 'dart:io';

const _continuous = 0x80000000, _systemRequired = 0x00000001;

/// 올리는 동안 PC가 저절로 잠들지 않게 한다. 노트북 덮개를 닫으면 잠들 수 있다.
void keepAwake(bool on) {
  if (!Platform.isWindows) return;
  DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Uint32 Function(Uint32), int Function(int)>('SetThreadExecutionState')(
        on ? _continuous | _systemRequired : _continuous,
      );
}
