#ifndef RUNNER_WINDOW_PLACE_H_
#define RUNNER_WINDOW_PLACE_H_

#include <windows.h>

// Where the till's window was when it closed: its size, its place, which monitor and whether it filled the screen.
// Kept per Windows user under HKEY_CURRENT_USER\Software\RxPos Pro, so it opens there again.
namespace window_place {

// Puts a hidden window back where it was. Returns the way to show it (maximized or normal), or SW_SHOWNORMAL when
// nothing was kept or the monitor it was on is gone.
int Restore(HWND window);

// Keeps where the window is now. Call while closing, before the window is destroyed.
void Save(HWND window);

}  // namespace window_place

#endif  // RUNNER_WINDOW_PLACE_H_
