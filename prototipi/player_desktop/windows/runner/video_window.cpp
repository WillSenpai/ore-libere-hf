#include "video_window.h"

namespace {
constexpr UINT kFocusOverlay = WM_APP + 1;
}

void VideoWindow::SetOverlay(Win32Window* overlay) {
  overlay_ = overlay;
  SyncOverlay();
}

void VideoWindow::SyncOverlay() {
  HWND video = GetHandle();
  HWND overlay = overlay_ ? overlay_->GetHandle() : nullptr;
  if (!video || !overlay || IsIconic(video)) return;
  RECT area = GetClientArea();
  POINT origin = {0, 0};
  ClientToScreen(video, &origin);
  SetWindowPos(overlay, nullptr, origin.x, origin.y, area.right, area.bottom,
               SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

LRESULT VideoWindow::MessageHandler(HWND hwnd, UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  switch (message) {
    case WM_ERASEBKGND: {
      RECT area = GetClientArea();
      FillRect(reinterpret_cast<HDC>(wparam), &area,
               static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
      return 1;
    }

    case WM_WINDOWPOSCHANGED: {
      LRESULT result =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      SyncOverlay();
      return result;
    }

    // La tastiera deve arrivare a Flutter. Con un clic sulla cornice si
    // aspetta la fine del trascinamento, altrimenti verrebbe interrotto.
    case WM_ACTIVATE:
      if (LOWORD(wparam) == WA_ACTIVE) {
        PostMessage(hwnd, kFocusOverlay, 0, 0);
      }
      break;

    case WM_NCLBUTTONDOWN: {
      LRESULT result =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      PostMessage(hwnd, kFocusOverlay, 0, 0);
      return result;
    }

    case kFocusOverlay: {
      HWND overlay = overlay_ ? overlay_->GetHandle() : nullptr;
      if (overlay && IsWindowVisible(overlay) && !IsIconic(hwnd)) {
        SetForegroundWindow(overlay);
      }
      return 0;
    }
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
