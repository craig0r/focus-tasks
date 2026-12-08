#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication,
                     my_application,
                     MY,
                     APPLICATION,
                     GtkApplication)

/**
 * my_application_new:
 *
 * Creates a new Flutter-based application.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new();

/**
 * my_application_set_clear_gdk_gl:
 *
 * Asks startup to unset GDK_GL once GTK has read it (main() set it).
 */
void my_application_set_clear_gdk_gl(MyApplication* self, gboolean clear);

#endif  // FLUTTER_MY_APPLICATION_H_
