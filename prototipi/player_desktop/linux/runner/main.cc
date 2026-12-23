#include "my_application.h"

int main(int argc, char** argv) {
  // mpv --wid richiede X11: su Wayland la modalita' nativa passa da XWayland.
  for (int i = 1; i < argc; i++) {
    if (g_strcmp0(argv[i], "--motore=nativo") == 0) {
      gdk_set_allowed_backends("x11");
    }
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
