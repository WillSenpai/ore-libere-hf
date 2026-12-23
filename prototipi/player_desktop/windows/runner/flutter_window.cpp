#include "flutter_window.h"

#include <dwmapi.h>
#include <dxgi1_6.h>
#include <flutter/standard_method_codec.h>
#include <wrl/client.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

using Microsoft::WRL::ComPtr;

// Rende effettivo il canale alfa disegnato da Flutter: una regione di blur
// vuota chiede a DWM la trasparenza per pixel senza alcuna sfocatura.
void EnableTransparency(HWND window) {
  HRGN region = CreateRectRgn(0, 0, -1, -1);
  DWM_BLURBEHIND blur = {};
  blur.dwFlags = DWM_BB_ENABLE | DWM_BB_BLURREGION;
  blur.fEnable = TRUE;
  blur.hRgnBlur = region;
  DwmEnableBlurBehindWindow(window, &blur);
  DeleteObject(region);
}

// Vero se il monitor di |window| ha l'HDR attivo nelle impostazioni Windows.
bool IsHdrActive(HWND window) {
  HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT a = 0; SUCCEEDED(factory->EnumAdapters1(a, &adapter)); a++) {
    ComPtr<IDXGIOutput> output;
    for (UINT o = 0; SUCCEEDED(adapter->EnumOutputs(o, &output)); o++) {
      ComPtr<IDXGIOutput6> output6;
      DXGI_OUTPUT_DESC1 desc;
      if (SUCCEEDED(output.As(&output6)) &&
          SUCCEEDED(output6->GetDesc1(&desc)) && desc.Monitor == monitor) {
        return desc.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020;
      }
    }
  }
  return false;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             Win32Window* video)
    : project_(project), video_(video) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  if (video_) EnableTransparency(GetHandle());

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "studio/finestra",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  Win32Window* target = video_ ? video_ : this;
  if (call.method_name() == "idFinestraVideo") {
    if (!video_ || !video_->GetHandle()) {
      result->Success();
      return;
    }
    // Gli HWND usano solo 32 bit; mpv vuole un valore senza segno.
    result->Success(flutter::EncodableValue(static_cast<int64_t>(
        static_cast<uint32_t>(
            reinterpret_cast<uintptr_t>(video_->GetHandle())))));
  } else if (call.method_name() == "schermoIntero") {
    result->Success(flutter::EncodableValue(target->ToggleFullscreen()));
  } else if (call.method_name() == "hdrAttivo") {
    result->Success(flutter::EncodableValue(IsHdrActive(target->GetHandle())));
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::OnDestroy() {
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (video_) {
    switch (message) {
      case WM_CLOSE:  // Alt+F4 sull'overlay chiude l'app intera.
        PostMessage(video_->GetHandle(), WM_CLOSE, 0, 0);
        return 0;
      case WM_DPICHANGED:  // Le dimensioni le decide la finestra video.
        return 0;
      case WM_ACTIVATE: {
        // La barra del titolo resta "attiva" mentre il focus e' sull'overlay.
        HWND video = video_->GetHandle();
        const bool active = LOWORD(wparam) != WA_INACTIVE ||
                            reinterpret_cast<HWND>(lparam) == video;
        if (video) SendMessage(video, WM_NCACTIVATE, active, 0);
        break;
      }
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
