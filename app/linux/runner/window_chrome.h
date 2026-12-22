#ifndef RUNNER_WINDOW_CHROME_H_
#define RUNNER_WINDOW_CHROME_H_

#include <gtk/gtk.h>

#include "window_chrome_geometry.h"

namespace keeva::linux_host {

void ConfigureFramelessWindow(GtkWindow* window);
WindowChromeInsets ComputeGtkWindowChromeInsets(
    GtkWindow* window, GtkWidget* content_view = nullptr);
void RegisterChromeWindow(GtkWindow* window, GtkWidget* content_view = nullptr);
void UnregisterChromeWindow(GtkWindow* window);
void BeginWindowMoveDrag(GtkWindow* window);

}  // namespace keeva::linux_host

#endif  // RUNNER_WINDOW_CHROME_H_
