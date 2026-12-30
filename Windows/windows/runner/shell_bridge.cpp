#include "shell_bridge.h"

#include <imm.h>
#include <objbase.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <atomic>
#include <cstdint>
#include <cstring>

using Microsoft::WRL::ComPtr;

#define ZAKAR_API extern "C" __declspec(dllexport)

namespace {

std::atomic<HWND> g_window{nullptr};

class ComScope {
 public:
  ComScope() : result_(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)) {}
  ~ComScope() {
    if (SUCCEEDED(result_)) ::CoUninitialize();
  }

 private:
  HRESULT result_;
};

// 휴지통에 넣을 수 없는 파일(USB, 네트워크 등)은 Windows가 말없이 완전히 지운다.
// 지우기 직전에 휴지통으로 갈 수 있는지 보고, 아니면 멈춘다.
class RecycleOnlySink final : public IFileOperationProgressSink {
 public:
  bool refused = false, recycled = false;

  IFACEMETHODIMP QueryInterface(REFIID id, void** out) override {
    if (id == IID_IUnknown || id == IID_IFileOperationProgressSink) {
      *out = static_cast<IFileOperationProgressSink*>(this);
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  // 스택에 두고 쓰므로 수를 세지 않는다. Unadvise 뒤에 없어진다.
  IFACEMETHODIMP_(ULONG) AddRef() override { return 2; }
  IFACEMETHODIMP_(ULONG) Release() override { return 1; }

  IFACEMETHODIMP PreDeleteItem(DWORD flags, IShellItem*) override {
    if (flags & TSF_DELETE_RECYCLE_IF_POSSIBLE) return S_OK;
    refused = true;
    return E_ABORT;
  }

  IFACEMETHODIMP StartOperations() override { return S_OK; }
  IFACEMETHODIMP FinishOperations(HRESULT) override { return S_OK; }
  IFACEMETHODIMP PreRenameItem(DWORD, IShellItem*, LPCWSTR) override { return S_OK; }
  IFACEMETHODIMP PostRenameItem(DWORD, IShellItem*, LPCWSTR, HRESULT, IShellItem*) override { return S_OK; }
  IFACEMETHODIMP PreMoveItem(DWORD, IShellItem*, IShellItem*, LPCWSTR) override { return S_OK; }
  IFACEMETHODIMP PostMoveItem(DWORD, IShellItem*, IShellItem*, LPCWSTR, HRESULT, IShellItem*) override { return S_OK; }
  IFACEMETHODIMP PreCopyItem(DWORD, IShellItem*, IShellItem*, LPCWSTR) override { return S_OK; }
  IFACEMETHODIMP PostCopyItem(DWORD, IShellItem*, IShellItem*, LPCWSTR, HRESULT, IShellItem*) override { return S_OK; }
  // 휴지통으로 갔으면 휴지통 안의 새 항목을 알려 준다.
  IFACEMETHODIMP PostDeleteItem(DWORD, IShellItem*, HRESULT result, IShellItem* created) override {
    recycled = SUCCEEDED(result) && created != nullptr;
    return S_OK;
  }
  IFACEMETHODIMP PreNewItem(DWORD, IShellItem*, LPCWSTR) override { return S_OK; }
  IFACEMETHODIMP PostNewItem(DWORD, IShellItem*, LPCWSTR, LPCWSTR, DWORD, HRESULT, IShellItem*) override { return S_OK; }
  IFACEMETHODIMP UpdateProgress(UINT, UINT) override { return S_OK; }
  IFACEMETHODIMP ResetTimer() override { return S_OK; }
  IFACEMETHODIMP PauseTimer() override { return S_OK; }
  IFACEMETHODIMP ResumeTimer() override { return S_OK; }
};

}  // namespace

void SetBridgeWindow(HWND window) { g_window = window; }

void ApplyInputMethod(HWND view, bool enabled) {
  ::ImmAssociateContextEx(view, nullptr, enabled ? IACE_DEFAULT : 0);
}

// 한글 입력 상태에서는 글자 키(F·R·S·A)가 입력기로 가서 단축키가 먹지 않는다.
// 정리 화면에 있는 동안만 입력기를 뗀다.
ZAKAR_API void zakar_input_method(int32_t enabled) {
  if (HWND window = g_window) ::PostMessage(window, kInputMethodMessage, enabled, 0);
}

// 0 = 휴지통으로 보냄, 1 = 휴지통을 쓸 수 없는 곳이라 지우지 않음, 2 = 실패
ZAKAR_API int32_t zakar_recycle(const wchar_t* path) {
  ComScope com;
  ComPtr<IFileOperation> operation;
  ComPtr<IShellItem> item;
  if (FAILED(::CoCreateInstance(CLSID_FileOperation, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&operation))) ||
      FAILED(operation->SetOperationFlags(FOF_NO_UI | FOF_ALLOWUNDO | FOF_WANTNUKEWARNING | FOFX_RECYCLEONDELETE | FOFX_EARLYFAILURE)) ||
      FAILED(::SHCreateItemFromParsingName(path, nullptr, IID_PPV_ARGS(&item)))) {
    return 2;
  }
  RecycleOnlySink sink;
  DWORD cookie = 0;
  if (FAILED(operation->Advise(&sink, &cookie))) return 2;
  HRESULT result = operation->DeleteItem(item.Get(), nullptr);
  if (SUCCEEDED(result)) result = operation->PerformOperations();
  BOOL aborted = FALSE;
  operation->GetAnyOperationsAborted(&aborted);
  operation->Unadvise(cookie);
  if (sink.refused) return 1;
  if (FAILED(result) || aborted) return 2;
  return sink.recycled ? 0 : 2;
}

// 탐색기가 보여 주는 미리보기 (HEIC·RAW 등 앱이 직접 그리지 못하는 형식).
// out에는 size*size*4 바이트가 있어야 한다. BGRA로 채우고 1을 돌려준다.
ZAKAR_API int32_t zakar_thumbnail(const wchar_t* path, int32_t size, uint8_t* out, int32_t* width, int32_t* height) {
  ComScope com;
  ComPtr<IShellItemImageFactory> factory;
  HBITMAP bitmap = nullptr;
  if (FAILED(::SHCreateItemFromParsingName(path, nullptr, IID_PPV_ARGS(&factory))) ||
      FAILED(factory->GetImage(SIZE{size, size}, SIIGBF_THUMBNAILONLY, &bitmap)) || !bitmap) {
    return 0;
  }
  BITMAP info = {};
  int32_t done = 0;
  if (::GetObject(bitmap, sizeof(info), &info) && info.bmWidth > 0 && info.bmWidth <= size) {
    const int rows = info.bmHeight < 0 ? -info.bmHeight : info.bmHeight;
    if (rows > 0 && rows <= size) {
      BITMAPINFO format = {};
      format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
      format.bmiHeader.biWidth = info.bmWidth;
      format.bmiHeader.biHeight = -rows;
      format.bmiHeader.biPlanes = 1;
      format.bmiHeader.biBitCount = 32;
      format.bmiHeader.biCompression = BI_RGB;
      HDC dc = ::GetDC(nullptr);
      if (::GetDIBits(dc, bitmap, 0, rows, out, &format, DIB_RGB_COLORS) == rows) {
        for (int i = 0; i < info.bmWidth * rows; i++) out[i * 4 + 3] = 255;
        *width = info.bmWidth;
        *height = rows;
        done = 1;
      }
      ::ReleaseDC(nullptr, dc);
    }
  }
  ::DeleteObject(bitmap);
  return done;
}

// '사진' 폴더의 실제 위치. OneDrive로 옮겨져 있어도 맞는 곳을 준다.
ZAKAR_API int32_t zakar_pictures(wchar_t* out, int32_t capacity) {
  PWSTR path = nullptr;
  int32_t done = 0;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_Pictures, KF_FLAG_DEFAULT, nullptr, &path)) &&
      ::wcslen(path) < static_cast<size_t>(capacity)) {
    ::wcscpy_s(out, capacity, path);
    done = 1;
  }
  ::CoTaskMemFree(path);
  return done;
}
