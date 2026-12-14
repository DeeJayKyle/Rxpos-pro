#include "window_place.h"

namespace window_place {

namespace {
constexpr wchar_t kKey[] = L"Software\\RxPos Pro";
constexpr wchar_t kValue[] = L"WindowPlacement";
}  // namespace

int Restore(HWND window) {
  WINDOWPLACEMENT place{};
  DWORD size = sizeof(place);
  if (::RegGetValueW(HKEY_CURRENT_USER, kKey, kValue, RRF_RT_REG_BINARY, nullptr, &place, &size) != ERROR_SUCCESS ||
      size != sizeof(place)) {
    return SW_SHOWNORMAL;
  }
  place.length = sizeof(place);
  // A monitor that has been unplugged since: open on the main one, as on the first day.
  if (::MonitorFromRect(&place.rcNormalPosition, MONITOR_DEFAULTTONULL) == nullptr) return SW_SHOWNORMAL;
  const RECT& r = place.rcNormalPosition;
  if (r.right - r.left < 400 || r.bottom - r.top < 300) return SW_SHOWNORMAL;
  const bool full = place.showCmd == SW_SHOWMAXIMIZED || (place.flags & WPF_RESTORETOMAXIMIZED) != 0;
  place.showCmd = SW_HIDE;  // shown later, once Flutter has drawn the first frame
  place.flags = 0;
  ::SetWindowPlacement(window, &place);
  return full ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
}

void Save(HWND window) {
  WINDOWPLACEMENT place{};
  place.length = sizeof(place);
  if (!::GetWindowPlacement(window, &place)) return;
  // Closed while minimized: keep how it was before, not the taskbar.
  if (place.showCmd == SW_SHOWMINIMIZED) place.showCmd = (place.flags & WPF_RESTORETOMAXIMIZED) ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  HKEY key;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kKey, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) return;
  ::RegSetValueExW(key, kValue, 0, REG_BINARY, reinterpret_cast<const BYTE*>(&place), sizeof(place));
  ::RegCloseKey(key);
}

}  // namespace window_place
