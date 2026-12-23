#ifndef RUNNER_VIDEO_WINDOW_H_
#define RUNNER_VIDEO_WINDOW_H_

#include "win32_window.h"

// Finestra principale della modalita' nativa. mpv ci disegna tramite --wid;
// Flutter vive in un popup trasparente posseduto da questa finestra.
class VideoWindow : public Win32Window {
 public:
  // |overlay| deve vivere quanto questa finestra.
  void SetOverlay(Win32Window* overlay);

  // Porta l'overlay esattamente sopra l'area client.
  void SyncOverlay();

 protected:
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  Win32Window* overlay_ = nullptr;
};

#endif  // RUNNER_VIDEO_WINDOW_H_
