#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <unistd.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "linux_video_player.h"

struct _IrPick;
typedef struct _IrPick IrPick;

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  FlMethodChannel* lite_audio_channel;
  FlMethodChannel* launch_channel;
  LinuxVideoHost* video_host;
  struct _IrPick* pending_ir_pick;
  gboolean fullscreen;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

struct _IrPick {
  MyApplication* self;
  GtkWidget* dialog;
  FlMethodCall* call;
  gboolean responded;
};

static void window_destroyed_cb(GtkWidget* widget, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->pending_ir_pick != nullptr) {
    gtk_widget_destroy(self->pending_ir_pick->dialog);
  }
  if (self->window == GTK_WINDOW(widget)) {
    self->window = nullptr;
  }
}

static gboolean window_state_event_cb(GtkWidget* widget,
                                      GdkEventWindowState* event,
                                      gpointer user_data) {
  (void)widget;
  MyApplication* self = MY_APPLICATION(user_data);
  self->fullscreen =
      (event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
  return FALSE;
}

static void toggle_fullscreen(MyApplication* self) {
  GtkWindow* window = self->window;
  if (window == nullptr) {
    return;
  }
  self->fullscreen = !self->fullscreen;
  if (self->fullscreen) {
    gtk_window_fullscreen(window);
  } else {
    gtk_window_unfullscreen(window);
  }
}

static void fullscreen_action_cb(GSimpleAction* action,
                                 GVariant* parameter,
                                 gpointer user_data) {
  (void)action;
  (void)parameter;
  toggle_fullscreen(MY_APPLICATION(user_data));
}

static void respond_method_error(FlMethodCall* method_call,
                                 const gchar* code,
                                 const gchar* message) {
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
      fl_method_error_response_new(code, message, nullptr));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Linux method channel failed to respond: %s", error->message);
  }
}

static void respond_method_value(FlMethodCall* method_call, FlValue* result) {
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Linux method channel failed to respond: %s", error->message);
  }
}

static void respond_method_bool(FlMethodCall* method_call, gboolean value) {
  g_autoptr(FlValue) result = fl_value_new_bool(value);
  respond_method_value(method_call, result);
}

static void respond_method_empty_list(FlMethodCall* method_call) {
  g_autoptr(FlValue) result = fl_value_new_list();
  respond_method_value(method_call, result);
}

static gchar* full_host_executable() {
  const gchar* override_path = g_getenv("RHINE_FULL_EXECUTABLE");
  if (override_path != nullptr && override_path[0] != '\0') {
    return g_strdup(override_path);
  }
  g_autofree gchar* executable =
      g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) {
    return nullptr;
  }
  g_autofree gchar* executable_dir = g_path_get_dirname(executable);
  return g_build_filename(executable_dir, "bin", "rhine-fullmode", nullptr);
}

// FullMode must outlive the Flutter launcher and any controlling terminal.
static void detach_child_session(gpointer user_data) {
  (void)user_data;
  (void)setsid();
}

static void launch_mode_method_call_cb(FlMethodChannel* channel,
                                       FlMethodCall* method_call,
                                       gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "start") != 0) {
    g_autoptr(GError) error = nullptr;
    if (!fl_method_call_respond_not_implemented(method_call, &error)) {
      g_warning("Linux launch channel failed to reject method: %s",
                error->message);
    }
    return;
  }

  FlValue* arguments = fl_method_call_get_args(method_call);
  const gchar* mode =
      arguments != nullptr &&
              fl_value_get_type(arguments) == FL_VALUE_TYPE_STRING
          ? fl_value_get_string(arguments)
          : nullptr;
  if (g_strcmp0(mode, "full") != 0) {
    respond_method_error(method_call, "INVALID_MODE",
                         "Only FullMode hands off to the Qt host");
    return;
  }

  g_autofree gchar* executable = full_host_executable();
  if (executable == nullptr ||
      !g_file_test(executable, G_FILE_TEST_IS_EXECUTABLE)) {
    respond_method_error(
        method_call, "FULL_HOST_MISSING",
        "Bundled Qt FullMode executable is missing: bin/rhine-fullmode");
    return;
  }

  g_autoptr(GPtrArray) argv = g_ptr_array_new_with_free_func(g_free);
  g_ptr_array_add(argv, g_strdup(executable));
  if (self->dart_entrypoint_arguments != nullptr) {
    for (gchar** argument = self->dart_entrypoint_arguments; *argument != nullptr;
         ++argument) {
      g_ptr_array_add(argv, g_strdup(*argument));
    }
  }
  g_ptr_array_add(argv, nullptr);

  g_autofree gchar* executable_dir = g_path_get_dirname(executable);
  g_autofree gchar* working_directory = g_path_get_dirname(executable_dir);
  g_autoptr(GError) spawn_error = nullptr;
  if (!g_spawn_async(working_directory, reinterpret_cast<gchar**>(argv->pdata),
                     nullptr,
                     static_cast<GSpawnFlags>(G_SPAWN_DEFAULT |
                                              G_SPAWN_STDIN_FROM_DEV_NULL),
                     detach_child_session, nullptr, nullptr, &spawn_error)) {
    respond_method_error(
        method_call, "LAUNCH_FAILED",
        spawn_error != nullptr ? spawn_error->message
                               : "Could not launch the Qt FullMode host");
    return;
  }
  respond_method_bool(method_call, TRUE);
}

static void window_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  GtkWindow* window = self->window;
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "isFullscreen") == 0) {
    respond_method_bool(method_call, window != nullptr && self->fullscreen);
    return;
  }
  if (g_strcmp0(method, "toggleFullscreen") == 0) {
    if (window == nullptr) {
      respond_method_error(method_call, "NO_WINDOW", "Window is unavailable");
      return;
    }
    toggle_fullscreen(self);
    respond_method_bool(method_call, TRUE);
    return;
  }
  if (g_strcmp0(method, "raise") == 0) {
    if (window != nullptr) {
      gtk_window_present(window);
      respond_method_bool(method_call, TRUE);
    } else {
      respond_method_bool(method_call, FALSE);
    }
    return;
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_not_implemented(method_call, &error)) {
    g_warning("Linux method channel failed to reject method: %s",
              error->message);
  }
}

static void ir_picker_response_cb(GtkDialog* dialog,
                                  gint response_id,
                                  gpointer user_data) {
  IrPick* pick = static_cast<IrPick*>(user_data);
  if (pick->responded) {
    return;
  }
  pick->responded = TRUE;
  if (pick->self->pending_ir_pick == pick) {
    pick->self->pending_ir_pick = nullptr;
  }
  if (response_id == GTK_RESPONSE_ACCEPT) {
    g_autofree gchar* filename =
        gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (filename != nullptr) {
      g_autofree gchar* name = g_path_get_basename(filename);
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "path",
                               fl_value_new_string(filename));
      fl_value_set_string_take(result, "name", fl_value_new_string(name));
      respond_method_value(pick->call, result);
      gtk_widget_destroy(GTK_WIDGET(dialog));
      return;
    }
  }
  respond_method_value(pick->call, nullptr);
  gtk_widget_destroy(GTK_WIDGET(dialog));
}

static void ir_picker_destroy_cb(GtkWidget* widget, gpointer user_data) {
  (void)widget;
  IrPick* pick = static_cast<IrPick*>(user_data);
  if (!pick->responded) {
    pick->responded = TRUE;
    if (pick->self->pending_ir_pick == pick) {
      pick->self->pending_ir_pick = nullptr;
    }
    respond_method_value(pick->call, nullptr);
  }
  g_clear_object(&pick->call);
  g_free(pick);
}

static void pick_ir_file(MyApplication* self, FlMethodCall* method_call) {
  if (self->pending_ir_pick != nullptr) {
    respond_method_error(method_call, "PICKER_BUSY",
                         "Another impulse response picker is open");
    return;
  }
  if (self->window == nullptr) {
    respond_method_error(method_call, "NO_WINDOW", "Window is unavailable");
    return;
  }
  GtkWidget* dialog = gtk_file_chooser_dialog_new(
      "Select impulse response", self->window, GTK_FILE_CHOOSER_ACTION_OPEN,
      "_Cancel", GTK_RESPONSE_CANCEL, "_Open", GTK_RESPONSE_ACCEPT, nullptr);
  gtk_window_set_modal(GTK_WINDOW(dialog), TRUE);
  gtk_window_set_destroy_with_parent(GTK_WINDOW(dialog), TRUE);
  GtkFileFilter* audio = gtk_file_filter_new();
  gtk_file_filter_set_name(audio, "WAV / FLAC / AIFF");
  static const gchar* const mime_types[] = {
      "audio/wav", "audio/x-wav", "audio/flac", "audio/x-flac",
      "audio/aiff", "audio/x-aiff"};
  for (const gchar* mime_type : mime_types) {
    gtk_file_filter_add_mime_type(audio, mime_type);
  }
  static const gchar* const patterns[] = {
      "*.wav", "*.flac", "*.aiff", "*.aif"};
  for (const gchar* pattern : patterns) {
    gtk_file_filter_add_pattern(audio, pattern);
  }
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), audio);
  GtkFileFilter* all = gtk_file_filter_new();
  gtk_file_filter_set_name(all, "All files");
  gtk_file_filter_add_pattern(all, "*");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), all);

  IrPick* pick = g_new0(IrPick, 1);
  pick->self = self;
  pick->dialog = dialog;
  pick->call = FL_METHOD_CALL(g_object_ref(method_call));
  self->pending_ir_pick = pick;
  g_signal_connect(dialog, "response", G_CALLBACK(ir_picker_response_cb), pick);
  g_signal_connect(dialog, "destroy", G_CALLBACK(ir_picker_destroy_cb), pick);
  gtk_window_present(GTK_WINDOW(dialog));
}

static void lite_audio_method_call_cb(FlMethodChannel* channel,
                                      FlMethodCall* method_call,
                                      gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  if (g_strcmp0(method, "pickIrFile") == 0) {
    pick_ir_file(self, method_call);
    return;
  }
  // Linux uses the Flick Rust DSP path and has no Android USB routing bridge.
  // Settings still need to commit so they can be persisted and applied.
  if (g_strcmp0(method, "uac2Devices") == 0) {
    respond_method_empty_list(method_call);
    return;
  }
  if (g_strcmp0(method, "uac2Settings") == 0) {
    respond_method_value(method_call, nullptr);
    return;
  }
  static const gchar* const control_methods[] = {
      "uac2Permission",
      "uac2SetVolume",
      "uac2SetMuted",
      "uac2SetPlaybackActive",
      "uac2SetExclusiveMode",
  };
  for (const gchar* name : control_methods) {
    if (g_strcmp0(method, name) == 0) {
      respond_method_bool(method_call, FALSE);
      return;
    }
  }
  static const gchar* const route_methods[] = {
      "uac2Route",
      "uac2ClearRoute",
      "uac2GetVolume",
      "uac2GetMuted",
      "uac2Status",
  };
  for (const gchar* name : route_methods) {
    if (g_strcmp0(method, name) == 0) {
      respond_method_value(method_call, nullptr);
      return;
    }
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_not_implemented(method_call, &error)) {
    g_warning("Linux lite audio channel failed to reject method: %s",
              error->message);
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroyed_cb), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(window_state_event_cb),
                   self);

  if (g_action_map_lookup_action(G_ACTION_MAP(application), "fullscreen") ==
      nullptr) {
    GSimpleAction* action = g_simple_action_new("fullscreen", nullptr);
    g_signal_connect(action, "activate", G_CALLBACK(fullscreen_action_cb),
                     self);
    g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(action));
    g_object_unref(action);
    const gchar* accels[] = {"F11", nullptr};
    gtk_application_set_accels_for_action(GTK_APPLICATION(application),
                                          "app.fullscreen", accels);
  }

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
    gtk_header_bar_set_title(header_bar, "RHINE Music Database");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "RHINE Music Database");
  }

  gtk_window_set_default_size(window, 1280, 720);
  g_autofree gchar* executable =
      g_file_read_link("/proc/self/exe", nullptr);
  if (executable != nullptr) {
    g_autofree gchar* executable_dir = g_path_get_dirname(executable);
    g_autofree gchar* icon_path = g_build_filename(
        executable_dir, "data", "icons", "icon-256.png", nullptr);
    gtk_window_set_icon_from_file(window, icon_path, nullptr);
  }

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

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  linux_video_host_free(self->video_host);
  self->video_host = linux_video_host_new(
      messenger, fl_engine_get_texture_registrar(engine));
  g_clear_object(&self->window_channel);
  self->window_channel = fl_method_channel_new(
      messenger, "rhine.music/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_method_call_cb, self, nullptr);
  g_clear_object(&self->lite_audio_channel);
  self->lite_audio_channel = fl_method_channel_new(
      messenger, "rhine.music.database/lite_audio", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->lite_audio_channel, lite_audio_method_call_cb, self, nullptr);
  g_clear_object(&self->launch_channel);
  self->launch_channel = fl_method_channel_new(
      messenger, "rhine.music/launch", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->launch_channel, launch_mode_method_call_cb, self, nullptr);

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
  MyApplication* self = MY_APPLICATION(application);
  linux_video_host_free(self->video_host);
  self->video_host = nullptr;

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->pending_ir_pick != nullptr) {
    gtk_widget_destroy(self->pending_ir_pick->dialog);
  }
  linux_video_host_free(self->video_host);
  self->video_host = nullptr;
  g_clear_object(&self->window_channel);
  g_clear_object(&self->lite_audio_channel);
  g_clear_object(&self->launch_channel);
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
