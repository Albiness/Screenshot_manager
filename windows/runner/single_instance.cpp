#include "single_instance.h"

namespace {

constexpr const wchar_t kMutexName[] =
    L"Local\\SmartScreenshotManager.SingleInstance";
constexpr const wchar_t kWindowProperty[] =
    L"SmartScreenshotManager.MainWindow";
constexpr const wchar_t kActivationMessage[] =
    L"SmartScreenshotManager.Activate";

// The running copy may still be starting or already closing.
constexpr ULONGLONG kGiveUpAfterMs = 8000;
constexpr DWORD kRetryDelayMs = 100;
constexpr UINT kReplyTimeoutMs = 2000;

// "Smart Screenshot Manager is already running but does not respond. End it in
// Task Manager and start it again." (Russian, as the rest of the UI)
constexpr const wchar_t kNotResponding[] =
    L"Smart Screenshot Manager \x0443\x0436\x0435 "
    L"\x0437\x0430\x043F\x0443\x0449\x0435\x043D, \x043D\x043E "
    L"\x043D\x0435 \x043E\x0442\x0432\x0435\x0447\x0430\x0435\x0442. "
    L"\x0417\x0430\x0432\x0435\x0440\x0448\x0438\x0442\x0435 \x0435\x0433"
    L"\x043E \x0432 \x0434\x0438\x0441\x043F\x0435\x0442\x0447\x0435\x0440"
    L"\x0435 \x0437\x0430\x0434\x0430\x0447 \x0438 "
    L"\x0437\x0430\x043F\x0443\x0441\x0442\x0438\x0442\x0435 "
    L"\x0441\x043D\x043E\x0432\x0430.";

BOOL CALLBACK FindMarkedWindow(HWND window, LPARAM result) {
  if (::GetPropW(window, kWindowProperty) != nullptr) {
    *reinterpret_cast<HWND*>(result) = window;
    return FALSE;
  }
  return TRUE;
}

}  // namespace

SingleInstance::~SingleInstance() {
  if (mutex_ != nullptr) {
    if (owned_) {
      ::ReleaseMutex(mutex_);
    }
    ::CloseHandle(mutex_);
  }
}

bool SingleInstance::AcquireOrActivateExisting() {
  mutex_ = ::CreateMutexW(nullptr, FALSE, kMutexName);
  if (mutex_ == nullptr) {
    // Never refuse to start because of the lock itself.
    return true;
  }

  const ULONGLONG started = ::GetTickCount64();
  DWORD delay = 0;
  while (::GetTickCount64() - started < kGiveUpAfterMs) {
    const DWORD wait = ::WaitForSingleObject(mutex_, delay);
    delay = kRetryDelayMs;
    // WAIT_ABANDONED: the previous copy crashed, the lock is ours now.
    if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) {
      owned_ = true;
      return true;
    }

    HWND window = nullptr;
    ::EnumWindows(FindMarkedWindow, reinterpret_cast<LPARAM>(&window));
    if (window != nullptr) {
      DWORD process_id = 0;
      ::GetWindowThreadProcessId(window, &process_id);
      ::AllowSetForegroundWindow(process_id);
      // Leave only after the window has confirmed: it may be closing, and then
      // this copy has to take over.
      DWORD_PTR reply = 0;
      if (::SendMessageTimeoutW(window, ActivationMessage(), 0, 0,
                                SMTO_ABORTIFHUNG, kReplyTimeoutMs, &reply) &&
          reply == static_cast<DWORD_PTR>(kActivated)) {
        return false;
      }
    }
  }
  ::MessageBoxW(nullptr, kNotResponding, L"Smart Screenshot Manager",
                MB_OK | MB_ICONWARNING | MB_SETFOREGROUND);
  return false;
}

// static
void SingleInstance::MarkMainWindow(HWND window) {
  ::SetPropW(window, kWindowProperty, reinterpret_cast<HANDLE>(1));
}

// static
void SingleInstance::UnmarkMainWindow(HWND window) {
  ::RemovePropW(window, kWindowProperty);
}

// static
UINT SingleInstance::ActivationMessage() {
  static const UINT message = ::RegisterWindowMessageW(kActivationMessage);
  return message;
}

// static
void SingleInstance::ShowMainWindow(HWND window) {
  // A window can be hidden and minimized at the same time.
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}
