#include <cstdlib>
#include <cstring>

#include "my_application.h"

// On Wayland, GTK's OpenGL presentation can deadlock with Flutter: the UI
// thread blocks in a resize until a frame of the new size is drawn, while
// the raster thread waits in EGL for the compositor's frame callback, which
// needs the UI thread to commit. Seen on Umbriel (wlroots), 2026-12-08.
// GDK_GL=disable makes GTK present Flutter's GPU-rendered frames without
// its own GL context, which avoids the wait.
//
// Applied only on Wayland, only if the user hasn't set GDK_GL, and not when
// FOCUS_TASKS_GTK_GL=1. Returns true if it set GDK_GL, so startup can clear
// it again before the app launches other programs.
static bool disable_gtk_gl_on_wayland() {
  const char* wayland = getenv("WAYLAND_DISPLAY");
  const char* backend = getenv("GDK_BACKEND");
  const char* keep = getenv("FOCUS_TASKS_GTK_GL");
  if (wayland == nullptr || *wayland == '\0') return false;
  if (backend != nullptr && strncmp(backend, "wayland", 7) != 0) return false;
  if (getenv("GDK_GL") != nullptr) return false;
  if (keep != nullptr && strcmp(keep, "1") == 0) return false;
  setenv("GDK_GL", "disable", 0);
  return true;
}

int main(int argc, char** argv) {
  const bool set_gdk_gl = disable_gtk_gl_on_wayland();
  g_autoptr(MyApplication) app = my_application_new();
  my_application_set_clear_gdk_gl(app, set_gdk_gl);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
