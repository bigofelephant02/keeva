#include "my_application.h"
#include "content_actions.h"
#include "session_events.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Persist bounded opaque application data in the user’s XDG state directory.
static void app_state(FlMethodCall* call, const gchar* filename, bool write) {
  constexpr gsize max_size = 64 * 1024;
  g_autofree gchar* directory =
      g_build_filename(g_get_user_state_dir(), "keelune", nullptr);
  g_autofree gchar* path = g_build_filename(directory, filename, nullptr);
  if (write) {
    auto* argument = fl_method_call_get_args(call);
    if (argument != nullptr && fl_value_get_type(argument) == FL_VALUE_TYPE_STRING) {
      const gchar* value = fl_value_get_string(argument);
      const gsize size = strlen(value);
      if (size <= max_size && g_mkdir_with_parents(directory, 0700) == 0 &&
          g_file_set_contents_full(
              path, value, size,
              static_cast<GFileSetContentsFlags>(
                  G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE),
              0600, nullptr)) {
        fl_method_call_respond_success(call, nullptr, nullptr);
        return;
      }
    }
  } else {
    g_autoptr(GFile) file = g_file_new_for_path(path);
    g_autoptr(GError) error = nullptr;
    g_autoptr(GFileInputStream) stream = g_file_read(file, nullptr, &error);
    if (stream == nullptr && g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NOT_FOUND)) {
      fl_method_call_respond_success(call, nullptr, nullptr);
      return;
    }
    g_autofree gchar* contents = static_cast<gchar*>(g_malloc(max_size + 1));
    gsize size = 0;
    if (stream != nullptr &&
        g_input_stream_read_all(G_INPUT_STREAM(stream), contents, max_size + 1,
                                &size, nullptr, nullptr) &&
        size <= max_size && g_utf8_validate(contents, size, nullptr)) {
      contents[size] = '\0';
      g_autoptr(FlValue) value = fl_value_new_string(contents);
      fl_method_call_respond_success(call, value, nullptr);
      return;
    }
  }
  fl_method_call_respond_error(call, "app_state", nullptr, nullptr, nullptr);
}

static void on_document_call(FlMethodChannel*, FlMethodCall* call,
                             gpointer user_data) {
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "readRecent") == 0 || g_strcmp0(method, "writeRecent") == 0) {
    app_state(call, "recent.json", g_strcmp0(method, "writeRecent") == 0);
    return;
  }
  if (g_strcmp0(method, "readPreferences") == 0 ||
      g_strcmp0(method, "writePreferences") == 0) {
    app_state(call, "preferences.json", g_strcmp0(method, "writePreferences") == 0);
    return;
  }
  if (g_strcmp0(method, "entryMetadataDirectory") == 0) {
    g_autofree gchar* path = g_build_filename(
        g_get_user_state_dir(), "keelune", "entries", nullptr);
    if (g_mkdir_with_parents(path, 0700) != 0) {
      fl_method_call_respond_error(call, "metadata_unavailable", nullptr, nullptr, nullptr);
    } else {
      g_autoptr(FlValue) value = fl_value_new_string(path);
      fl_method_call_respond_success(call, value, nullptr);
    }
    return;
  }
  if (g_strcmp0(method, "choose") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }

  auto* window = GTK_WINDOW(user_data);
  g_autoptr(GtkFileChooserNative) chooser = gtk_file_chooser_native_new(
      "打开密码库", window, GTK_FILE_CHOOSER_ACTION_OPEN, "打开", "取消");
  gtk_file_chooser_set_local_only(GTK_FILE_CHOOSER(chooser), TRUE);
  auto* filter = gtk_file_filter_new();
  gtk_file_filter_set_name(filter, "KeePass 密码库");
  gtk_file_filter_add_pattern(filter, "*.[kK][dD][bB][xX]");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(chooser), filter);

  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser)) != GTK_RESPONSE_ACCEPT) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  g_autofree gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
  g_autofree gchar* utf8 = path == nullptr
      ? nullptr : g_filename_to_utf8(path, -1, nullptr, nullptr, nullptr);
  if (utf8 == nullptr || g_strcmp0(path, utf8) != 0) {
    fl_method_call_respond_error(call, "file_access", nullptr, nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_string(utf8);
  fl_method_call_respond_success(call, value, nullptr);
}

static void set_window_icon(GtkWindow* window) {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) {
    return;
  }
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* icon = g_build_filename(directory, "data", "keelune.png",
                                           nullptr);
  gtk_window_set_icon_from_file(window, icon, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Keelune");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Keelune");
  }

  gtk_window_set_default_size(window, 1120, 760);
  set_window_icon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  register_content_actions(view);
  register_session_events(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* documents = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.keeplune/linux-documents", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(documents, on_document_call,
                                            window, nullptr);
  g_object_set_data_full(G_OBJECT(window), "keelune-documents", documents,
                         g_object_unref);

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
