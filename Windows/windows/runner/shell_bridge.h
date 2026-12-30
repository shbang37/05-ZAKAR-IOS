#ifndef RUNNER_SHELL_BRIDGE_H_
#define RUNNER_SHELL_BRIDGE_H_

#include <windows.h>

// Dart(FFI)가 부르는 Windows 기능: 휴지통, 탐색기 미리보기, 사진 폴더, 입력기.
// 입력기는 창을 만든 스레드에서만 바꿀 수 있어 메시지로 넘긴다.
constexpr UINT kInputMethodMessage = WM_APP + 77;

void SetBridgeWindow(HWND window);
void ApplyInputMethod(HWND view, bool enabled);

#endif  // RUNNER_SHELL_BRIDGE_H_
