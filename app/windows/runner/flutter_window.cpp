#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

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

// Lega un processo alla vita di Studio: quando Studio finisce, anche per un
// errore, Windows chiude il job e termina il processo.
bool TieProcess(DWORD pid) {
  // Resta aperto apposta: lo chiude Windows all'uscita.
  static const HANDLE job = [] {
    HANDLE created = CreateJobObject(nullptr, nullptr);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (created &&
        !SetInformationJobObject(created, JobObjectExtendedLimitInformation,
                                 &limits, sizeof(limits))) {
      CloseHandle(created);
      created = nullptr;
    }
    return created;
  }();
  if (!job) return false;
  HANDLE process =
      OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, FALSE, pid);
  if (!process) return false;
  const bool tied = AssignProcessToJobObject(job, process);
  CloseHandle(process);
  return tied;
}

// I numeri della chiamata, qualunque tipo abbia scelto il codec.
std::vector<int32_t> Numbers(const flutter::EncodableValue* value) {
  const auto* list = std::get_if<std::vector<int32_t>>(value);
  return list ? *list : std::vector<int32_t>();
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

void FlutterWindow::RaiseOverlay(HWND level) {
  // Se Studio non e' l'app attiva, Windows alza la finestra video sopra il suo
  // overlay: i comandi sparirebbero.
  if (video_) {
    SetWindowPos(GetHandle(), level, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
  }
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
  } else if (call.method_name() == "riquadro") {
    // Larghezza e altezza del video, poi sinistra, alto, destra e basso.
    const auto n = Numbers(call.arguments());
    const bool done = n.size() == 6 && n[1] > 0 &&
                      target->EnterPip(static_cast<double>(n[0]) / n[1],
                                       {n[2], n[3], n[4], n[5]});
    if (done) RaiseOverlay(HWND_TOPMOST);
    result->Success(flutter::EncodableValue(done));
  } else if (call.method_name() == "finestra") {
    const auto* minimize = std::get_if<bool>(call.arguments());
    target->ExitPip(minimize && *minimize);
    RaiseOverlay(HWND_NOTOPMOST);
    result->Success();
  } else if (call.method_name() == "trascina") {
    const auto* edge = std::get_if<int32_t>(call.arguments());
    target->DragPip(edge ? *edge : 0);
    RECT box = {};
    // La finestra puo' essere stata chiusa durante il trascinamento.
    if (target->GetHandle()) GetWindowRect(target->GetHandle(), &box);
    result->Success(flutter::EncodableValue(
        std::vector<int32_t>{box.left, box.top, box.right, box.bottom}));
  } else if (call.method_name() == "sveglio") {
    // Lo schermo puo' spegnersi, il PC no: la TV riceve il video da qui.
    const auto* awake = std::get_if<bool>(call.arguments());
    SetThreadExecutionState(ES_CONTINUOUS |
                            (awake && *awake ? ES_SYSTEM_REQUIRED : 0));
    result->Success();
  } else if (call.method_name() == "legaProcesso") {
    // Il codec manda i numeri piccoli a 32 bit e gli altri a 64.
    result->Success(flutter::EncodableValue(
        call.arguments() &&
        TieProcess(static_cast<DWORD>(call.arguments()->LongValue()))));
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
  // Con due finestre Flutter si crede inattivo anche quando l'app e' davanti:
  // questo messaggio riguarda l'app intera.
  if (message == WM_ACTIVATEAPP && channel_) {
    channel_->InvokeMethod("inPrimoPiano",
                           std::make_unique<flutter::EncodableValue>(wparam != 0));
  }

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
