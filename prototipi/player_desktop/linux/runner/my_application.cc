#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;

  // Solo modalità nativa: finestra principale (video) e overlay (Flutter).
  GtkWidget* video_window;
  GtkWidget* video_area;
  GtkWidget* overlay_window;
  FlMethodChannel* channel;
  gboolean fullscreen;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Porta l'overlay esattamente sopra l'area video.
static void sync_overlay(MyApplication* self) {
  if (self->overlay_window == nullptr || self->video_area == nullptr) return;
  GdkWindow* area = gtk_widget_get_window(self->video_area);
  if (area == nullptr) return;
  gint x, y;
  gdk_window_get_origin(area, &x, &y);
  gtk_window_move(GTK_WINDOW(self->overlay_window), x, y);
  gtk_window_resize(GTK_WINDOW(self->overlay_window),
                    MAX(1, gdk_window_get_width(area)),
                    MAX(1, gdk_window_get_height(area)));
}

static gboolean video_configure_cb(GtkWidget*, GdkEvent*, gpointer data) {
  sync_overlay(MY_APPLICATION(data));
  return FALSE;
}

static void video_size_allocate_cb(GtkWidget*, GdkRectangle*, gpointer data) {
  sync_overlay(MY_APPLICATION(data));
}

// La tastiera deve sempre arrivare a Flutter, mai alla finestra video.
static gboolean video_focus_in_cb(GtkWidget*, GdkEvent*, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->overlay_window != nullptr &&
      gtk_widget_get_visible(self->overlay_window)) {
    gtk_window_present(GTK_WINDOW(self->overlay_window));
  }
  return FALSE;
}

static void video_destroy_cb(GtkWidget*, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->video_window = nullptr;
  self->video_area = nullptr;
  if (self->overlay_window != nullptr) {
    gtk_widget_destroy(self->overlay_window);
  }
}

static void overlay_destroy_cb(GtkWidget*, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->overlay_window = nullptr;
  if (self->video_window != nullptr) {
    gtk_widget_destroy(self->video_window);
  }
}

static void method_call_cb(FlMethodChannel*, FlMethodCall* call,
                           gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  GtkWidget* target = self->video_window != nullptr ? self->video_window
                                                    : self->overlay_window;
  if (g_strcmp0(method, "idFinestraVideo") == 0) {
    g_autoptr(FlValue) result = nullptr;
#ifdef GDK_WINDOWING_X11
    GdkWindow* area = self->video_area != nullptr
                          ? gtk_widget_get_window(self->video_area)
                          : nullptr;
    // Senza compositor l'overlay sarebbe opaco e coprirebbe il video.
    if (area != nullptr && GDK_IS_X11_WINDOW(area) &&
        gdk_screen_is_composited(gdk_window_get_screen(area))) {
      result = fl_value_new_int(static_cast<int64_t>(gdk_x11_window_get_xid(area)));
    }
#endif
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "schermoIntero") == 0) {
    self->fullscreen = !self->fullscreen;
    if (self->fullscreen) {
      gtk_window_fullscreen(GTK_WINDOW(target));
    } else {
      gtk_window_unfullscreen(GTK_WINDOW(target));
    }
    g_autoptr(FlValue) result = fl_value_new_bool(self->fullscreen);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

static gboolean wants_native_engine(MyApplication* self) {
  return g_strv_contains(self->dart_entrypoint_arguments, "--motore=nativo");
}

// Finestra decorata che ospita mpv tramite --wid.
static void create_video_window(MyApplication* self,
                                GApplication* application) {
  self->video_window =
      gtk_application_window_new(GTK_APPLICATION(application));
  gtk_window_set_default_size(GTK_WINDOW(self->video_window), 1280, 720);
  gtk_window_set_title(GTK_WINDOW(self->video_window), "player_desktop");

  self->video_area = gtk_drawing_area_new();
  gtk_container_add(GTK_CONTAINER(self->video_window), self->video_area);
  g_signal_connect(self->video_area, "draw",
                   G_CALLBACK(+[](GtkWidget*, cairo_t* cr, gpointer) -> gboolean {
                     cairo_set_source_rgb(cr, 0, 0, 0);
                     cairo_paint(cr);
                     return TRUE;
                   }),
                   nullptr);
  g_signal_connect(self->video_window, "configure-event",
                   G_CALLBACK(video_configure_cb), self);
  g_signal_connect_after(self->video_area, "size-allocate",
                         G_CALLBACK(video_size_allocate_cb), self);
  g_signal_connect(self->video_window, "focus-in-event",
                   G_CALLBACK(video_focus_in_cb), self);
  g_signal_connect(self->video_window, "destroy",
                   G_CALLBACK(video_destroy_cb), self);
  gtk_widget_show_all(self->video_window);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  const gboolean native_engine = wants_native_engine(self);

  if (native_engine) create_video_window(self, application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->overlay_window = GTK_WIDGET(window);
  gtk_window_set_default_size(window, 1280, 720);
  gtk_window_set_title(window, native_engine ? "player_desktop overlay"
                                             : "player_desktop");
  g_signal_connect(window, "destroy", G_CALLBACK(overlay_destroy_cb), self);

  if (native_engine) {
    GdkVisual* rgba =
        gdk_screen_get_rgba_visual(gtk_window_get_screen(window));
    if (rgba != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), rgba);
    gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
    gtk_window_set_decorated(window, FALSE);
    gtk_window_set_skip_taskbar_hint(window, TRUE);
    gtk_window_set_skip_pager_hint(window, TRUE);
    gtk_window_set_transient_for(window, GTK_WINDOW(self->video_window));
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color,
                 native_engine ? "rgba(0,0,0,0)" : "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "studio/finestra", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  sync_overlay(self);
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
