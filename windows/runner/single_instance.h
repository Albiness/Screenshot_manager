#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

// Allows only one running copy of the application per user session.
//
// The lock is a named mutex owned by the main thread. Windows releases it when
// the process ends for any reason, so a crash never blocks the next start.
class SingleInstance {
 public:
  SingleInstance() = default;
  ~SingleInstance();

  SingleInstance(const SingleInstance&) = delete;
  SingleInstance& operator=(const SingleInstance&) = delete;

  // Returns true if this process should run. Otherwise asks the running copy
  // to show its window and returns false.
  bool AcquireOrActivateExisting();

  // Marks |window| as the main window, so that other copies can find it even
  // when it is hidden or minimized.
  static void MarkMainWindow(HWND window);
  static void UnmarkMainWindow(HWND window);

  // Message sent by a second copy; the main window must call ShowMainWindow
  // and return kActivated.
  static constexpr LRESULT kActivated = 1;
  static UINT ActivationMessage();
  static void ShowMainWindow(HWND window);

 private:
  HANDLE mutex_ = nullptr;
  bool owned_ = false;
};

#endif  // RUNNER_SINGLE_INSTANCE_H_
