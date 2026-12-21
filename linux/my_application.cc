#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

#ifdef HAVE_XAPP
#include <libxapp/xapp-status-icon.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "screen_cast_portal.h"
#include "status_notifier.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  StatusNotifier* notifier;
  GtkStatusIcon* tray_icon;
#ifdef HAVE_XAPP
  XAppStatusIcon* xapp_icon;
#endif
  GtkWidget* tray_menu;
  GtkWidget* tray_show_item;
  GtkWidget* tray_quit_item;
  FlMethodChannel* tray_channel;
  FlMethodChannel* screen_cast_channel;
  gchar* tray_icon_dir;
  gchar* tray_path;
  gchar* tray_tooltip;
  gboolean start_hidden;
  gboolean tray_enabled;
  gint64 last_focus_out;
  gboolean awaiting_focus;
  gboolean quitting;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static gchar* tray_icon_path(MyApplication* self, const gchar* name) {
  return g_build_filename(self->tray_icon_dir, name, nullptr);
}

static void notify_dart(MyApplication* self, const gchar* method) {
  if (self->tray_channel == nullptr) {
    return;
  }

  fl_method_channel_invoke_method(self->tray_channel, method, nullptr, nullptr,
                                  nullptr, nullptr);
}

static void notify_window_shown(MyApplication* self) {
  notify_dart(self, "windowShown");
}

static guint32 resolve_event_time(MyApplication* self, guint32 time) {
  if (time != GDK_CURRENT_TIME) {
    return time;
  }

  guint32 current = gtk_get_current_event_time();
  if (current != GDK_CURRENT_TIME) {
    return current;
  }

#ifdef GDK_WINDOWING_X11
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (gdk_window != nullptr && GDK_IS_X11_WINDOW(gdk_window)) {
    return gdk_x11_get_server_time(gdk_window);
  }
#endif

  return GDK_CURRENT_TIME;
}

static void show_window_with_time(MyApplication* self, guint32 time) {
  if (self->window == nullptr) {
    return;
  }

  self->start_hidden = FALSE;
  gtk_widget_realize(GTK_WIDGET(self->window));
  guint32 event_time = resolve_event_time(self, time);

  if (!gtk_window_is_active(self->window)) {
    self->awaiting_focus = TRUE;
  }
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_deiconify(self->window);
  gtk_window_present_with_time(self->window, event_time);
  notify_window_shown(self);
}

static void show_window(MyApplication* self) {
  show_window_with_time(self, GDK_CURRENT_TIME);
}

static void hide_window(MyApplication* self) {
  if (self->window == nullptr) {
    return;
  }

  self->awaiting_focus = FALSE;
  gtk_widget_hide(GTK_WIDGET(self->window));
  notify_dart(self, "windowHidden");
}

static gboolean window_was_active(MyApplication* self) {
  if (gtk_window_is_active(self->window)) {
    return TRUE;
  }
  if (self->awaiting_focus) {
    return TRUE;
  }

  return g_get_monotonic_time() - self->last_focus_out < 300000;
}

static void toggle_window(MyApplication* self, guint32 time) {
  if (self->window == nullptr) {
    return;
  }

  gboolean visible = gtk_widget_get_visible(GTK_WIDGET(self->window));
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(self->window));
  gboolean iconified =
      gdk_window != nullptr &&
      (gdk_window_get_state(gdk_window) & GDK_WINDOW_STATE_ICONIFIED);

  if (visible && !iconified && window_was_active(self)) {
    hide_window(self);
    return;
  }

  show_window_with_time(self, time);
}

static gboolean on_focus_in(GtkWidget* widget, GdkEvent* event,
                            gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->awaiting_focus = FALSE;
  return FALSE;
}

static gboolean on_focus_out(GtkWidget* widget, GdkEvent* event,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->last_focus_out = g_get_monotonic_time();
  return FALSE;
}

static gboolean tray_visible(MyApplication* self) {
  if (self->notifier != nullptr && status_notifier_is_visible(self->notifier)) {
    return TRUE;
  }

#ifdef HAVE_XAPP
  if (self->xapp_icon != nullptr) {
    return xapp_status_icon_get_visible(self->xapp_icon) &&
           xapp_status_icon_get_state(self->xapp_icon) !=
               XAPP_STATUS_ICON_STATE_NO_SUPPORT;
  }
#endif

  if (self->tray_icon == nullptr) {
    return FALSE;
  }

  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  gboolean embedded = gtk_status_icon_is_embedded(self->tray_icon);
  G_GNUC_END_IGNORE_DEPRECATIONS
  return embedded;
}

static gboolean on_delete_event(GtkWidget* widget, GdkEvent* event,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->tray_enabled) {
    return FALSE;
  }
  if (!tray_visible(self)) {
    return FALSE;
  }

  hide_window(self);
  notify_dart(self, "windowClosed");
  return TRUE;
}

static gboolean quit_timeout(gpointer user_data) {
  g_application_quit(G_APPLICATION(user_data));
  return G_SOURCE_REMOVE;
}

static void on_ready_to_quit(GObject* object, GAsyncResult* result,
                             gpointer user_data) {
  g_autoptr(MyApplication) self = MY_APPLICATION(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(object), result, &error);
  if (response == nullptr) {
    g_warning("Failed to prepare quitting: %s", error->message);
  }

  g_application_quit(G_APPLICATION(self));
}

// Quits once the Dart side has left active calls.
static void quit_application(MyApplication* self) {
  if (self->quitting) {
    return;
  }

  self->quitting = TRUE;
  if (!self->tray_enabled) {
    g_application_quit(G_APPLICATION(self));
    return;
  }

  hide_window(self);
  // Do not hang when there is no connection.
  g_timeout_add_seconds(6, quit_timeout, self);
  fl_method_channel_invoke_method(self->tray_channel, "prepareQuit", nullptr,
                                  nullptr, on_ready_to_quit,
                                  g_object_ref(self));
}

// Lets the compositor focus the window for a click on the tray icon.
static void apply_activation_token(const gchar* token) {
#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay* display = gdk_display_get_default();
  if (token != nullptr && GDK_IS_WAYLAND_DISPLAY(display)) {
    gdk_wayland_display_set_startup_notification_id(display, token);
  }
#endif
}

static void on_notifier_activate(const gchar* token, gpointer user_data) {
  apply_activation_token(token);
  toggle_window(MY_APPLICATION(user_data), GDK_CURRENT_TIME);
}

static void on_notifier_show(const gchar* token, gpointer user_data) {
  apply_activation_token(token);
  show_window(MY_APPLICATION(user_data));
}

static void on_notifier_quit(gpointer user_data) {
  quit_application(MY_APPLICATION(user_data));
}

static void on_tray_show_item(GtkMenuItem* item, gpointer user_data) {
  show_window(MY_APPLICATION(user_data));
}

static void on_tray_quit_item(GtkMenuItem* item, gpointer user_data) {
  quit_application(MY_APPLICATION(user_data));
}

#ifdef HAVE_XAPP
static void on_xapp_activate(XAppStatusIcon* icon, guint button, guint time,
                             gpointer user_data) {
  toggle_window(MY_APPLICATION(user_data), time);
}
#else
static void on_tray_activate(GtkStatusIcon* icon, gpointer user_data) {
  toggle_window(MY_APPLICATION(user_data), GDK_CURRENT_TIME);
}

static void on_tray_popup_menu(GtkStatusIcon* icon, guint button,
                               guint activate_time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gtk_menu_popup_at_pointer(GTK_MENU(self->tray_menu), nullptr);
}
#endif

static gboolean legacy_tray_exists(MyApplication* self) {
#ifdef HAVE_XAPP
  if (self->xapp_icon != nullptr) {
    return TRUE;
  }
#endif

  return self->tray_icon != nullptr;
}

static void legacy_tray_create(MyApplication* self) {
#ifdef HAVE_XAPP
  self->xapp_icon = xapp_status_icon_new_with_name("org.bonitochat.BonitoChat");
  xapp_status_icon_set_secondary_menu(self->xapp_icon,
                                      GTK_MENU(self->tray_menu));
  g_signal_connect(self->xapp_icon, "activate", G_CALLBACK(on_xapp_activate),
                   self);
#else
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  self->tray_icon = gtk_status_icon_new();
  gtk_status_icon_set_title(self->tray_icon, "BonitoChat");
  G_GNUC_END_IGNORE_DEPRECATIONS

  g_signal_connect(self->tray_icon, "activate", G_CALLBACK(on_tray_activate),
                   self);
  g_signal_connect(self->tray_icon, "popup-menu",
                   G_CALLBACK(on_tray_popup_menu), self);
#endif
}

static void legacy_tray_update(MyApplication* self) {
#ifdef HAVE_XAPP
  if (self->xapp_icon != nullptr) {
    xapp_status_icon_set_icon_name(self->xapp_icon, self->tray_path);
    xapp_status_icon_set_tooltip_text(self->xapp_icon, self->tray_tooltip);
    return;
  }
#endif

  if (self->tray_icon == nullptr) {
    return;
  }

  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  gtk_status_icon_set_from_file(self->tray_icon, self->tray_path);
  gtk_status_icon_set_tooltip_text(self->tray_icon, self->tray_tooltip);
  G_GNUC_END_IGNORE_DEPRECATIONS
}

static void legacy_tray_set_visible(MyApplication* self, gboolean visible) {
  if (!legacy_tray_exists(self)) {
    if (!visible) {
      return;
    }
    legacy_tray_create(self);
    legacy_tray_update(self);
  }

#ifdef HAVE_XAPP
  if (self->xapp_icon != nullptr) {
    xapp_status_icon_set_visible(self->xapp_icon, visible);
    return;
  }
#endif

  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  gtk_status_icon_set_visible(self->tray_icon, visible);
  G_GNUC_END_IGNORE_DEPRECATIONS
}

static void on_notifier_available_changed(gboolean available,
                                          gpointer user_data) {
  legacy_tray_set_visible(MY_APPLICATION(user_data), !available);
}

static void tray_update(MyApplication* self, const gchar* icon,
                        const gchar* tooltip) {
  g_free(self->tray_path);
  g_free(self->tray_tooltip);
  self->tray_path = tray_icon_path(self, icon);
  self->tray_tooltip = g_strdup(tooltip);

  if (self->notifier != nullptr) {
    status_notifier_set_icon(self->notifier, self->tray_path);
    status_notifier_set_tooltip(self->notifier, self->tray_tooltip);
  }
  legacy_tray_update(self);
}

// StatusNotifierItem is what most desktops use and the only protocol working on
// Wayland. The legacy icon is used while no StatusNotifierItem tray is running,
// and on Cinnamon, which has native support for XApp icons.
static void tray_create(MyApplication* self) {
#ifdef HAVE_XAPP
  const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  if (desktop != nullptr && g_strrstr(desktop, "Cinnamon") != nullptr) {
    legacy_tray_set_visible(self, TRUE);
    return;
  }
#endif

  static const StatusNotifierCallbacks callbacks = {
      on_notifier_activate, on_notifier_show, on_notifier_quit,
      on_notifier_available_changed};
  self->notifier =
      status_notifier_new(APPLICATION_ID, "BonitoChat", &callbacks, self);
  status_notifier_set_icon(self->notifier, self->tray_path);
  status_notifier_set_tooltip(self->notifier, self->tray_tooltip);
}

static const gchar* map_string(FlValue* args, const gchar* key,
                               const gchar* fallback) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }

  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return fallback;
  }

  return fl_value_get_string(value);
}

static gboolean hidden_start_tray_check(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->window == nullptr) {
    return G_SOURCE_REMOVE;
  }
  if (gtk_widget_get_visible(GTK_WIDGET(self->window))) {
    return G_SOURCE_REMOVE;
  }
  if (tray_visible(self)) {
    return G_SOURCE_REMOVE;
  }

  g_message("No system tray found, showing the window instead.");
  show_window(self);
  return G_SOURCE_REMOVE;
}

static void finish_hidden_start(MyApplication* self) {
  if (!self->start_hidden) {
    return;
  }

  self->start_hidden = FALSE;
  notify_dart(self, "windowHidden");
  g_timeout_add_seconds(3, hidden_start_tray_check, self);
}

static gboolean hidden_start_timeout(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->start_hidden || self->window == nullptr) {
    return G_SOURCE_REMOVE;
  }

  self->start_hidden = FALSE;
  show_window(self);
  return G_SOURCE_REMOVE;
}

static gchar* config_file_path(const gchar* name) {
  return g_build_filename(g_get_user_config_dir(), "bonitochat", name,
                          nullptr);
}

static gboolean should_start_hidden() {
  g_autofree gchar* marker = config_file_path("start-visible");
  return !g_file_test(marker, G_FILE_TEST_EXISTS);
}

// Exists while the window is maximized, so the next start can restore it.
static gchar* maximized_marker_path() {
  return config_file_path("window-maximized");
}

static void save_maximized(gboolean maximized) {
  g_autofree gchar* marker = maximized_marker_path();
  if (!maximized) {
    g_remove(marker);
    return;
  }

  g_autofree gchar* dir = g_path_get_dirname(marker);
  g_mkdir_with_parents(dir, 0700);
  g_file_set_contents(marker, "1", -1, nullptr);
}

// The Dart side writes "maximized" or "windowed" to window-start-mode, and
// removes the file to restore the state from when the window was last closed.
static gboolean should_start_maximized() {
  g_autofree gchar* mode_path = config_file_path("window-start-mode");
  g_autofree gchar* mode = nullptr;
  if (g_file_get_contents(mode_path, &mode, nullptr, nullptr)) {
    g_strstrip(mode);
    if (g_strcmp0(mode, "maximized") == 0) {
      return TRUE;
    }
    if (g_strcmp0(mode, "windowed") == 0) {
      return FALSE;
    }
  }

  g_autofree gchar* marker = maximized_marker_path();
  return g_file_test(marker, G_FILE_TEST_EXISTS);
}

static gboolean on_window_state(GtkWidget* widget, GdkEventWindowState* event,
                                gpointer user_data) {
  if ((event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) == 0) {
    return FALSE;
  }
  // Hiding to the tray or quitting must not count as unmaximizing.
  if (!gtk_widget_get_visible(widget) ||
      (event->new_window_state & GDK_WINDOW_STATE_WITHDRAWN) != 0) {
    return FALSE;
  }

  save_maximized((event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0);
  return FALSE;
}

static gchar* app_icon_path() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) {
    return g_strdup("data/flutter_assets/assets/tray/app_icon.png");
  }

  g_autofree gchar* dir = g_path_get_dirname(exe);
  return g_build_filename(dir, "data", "flutter_assets", "assets", "tray",
                          "app_icon.png", nullptr);
}

static void on_window_destroy(GtkWidget* widget, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->window = nullptr;
}

static void tray_init(MyApplication* self, FlValue* args) {
  const gchar* show_label = map_string(args, "showLabel", "Open");
  const gchar* quit_label = map_string(args, "quitLabel", "Quit");
  const gchar* tooltip = map_string(args, "tooltip", "BonitoChat");

  tray_update(self, "tray.png", tooltip);

  if (self->tray_menu == nullptr) {
    self->tray_menu = gtk_menu_new();
    self->tray_show_item = gtk_menu_item_new_with_label(show_label);
    self->tray_quit_item = gtk_menu_item_new_with_label(quit_label);
    g_signal_connect(self->tray_show_item, "activate",
                     G_CALLBACK(on_tray_show_item), self);
    g_signal_connect(self->tray_quit_item, "activate",
                     G_CALLBACK(on_tray_quit_item), self);
    gtk_menu_shell_append(GTK_MENU_SHELL(self->tray_menu),
                          self->tray_show_item);
    gtk_menu_shell_append(GTK_MENU_SHELL(self->tray_menu),
                          gtk_separator_menu_item_new());
    gtk_menu_shell_append(GTK_MENU_SHELL(self->tray_menu),
                          self->tray_quit_item);
    gtk_widget_show_all(self->tray_menu);
    tray_create(self);
  }

  gtk_menu_item_set_label(GTK_MENU_ITEM(self->tray_show_item), show_label);
  gtk_menu_item_set_label(GTK_MENU_ITEM(self->tray_quit_item), quit_label);

  if (self->notifier != nullptr) {
    status_notifier_set_labels(self->notifier, show_label, quit_label);
  }

  self->tray_enabled = TRUE;
  finish_hidden_start(self);
}

static void tray_set_unread(MyApplication* self, FlValue* args) {
  if (!self->tray_enabled) {
    return;
  }

  const gchar* icon = map_string(args, "icon", "tray.png");
  const gchar* tooltip = map_string(args, "tooltip", "BonitoChat");
  if (g_strcmp0(icon, "tray.png") != 0 &&
      g_strcmp0(icon, "tray_unread.png") != 0 &&
      g_strcmp0(icon, "tray_dnd.png") != 0) {
    icon = "tray.png";
  }

  tray_update(self, icon, tooltip);
}

static void set_window_title(MyApplication* self, FlValue* args) {
  if (self->window == nullptr) {
    return;
  }

  const gchar* title = "BonitoChat";
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* value = fl_value_lookup_string(args, "title");
    if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
      title = fl_value_get_string(value);
    }
  }

  gtk_window_set_title(self->window, title);

  GtkWidget* titlebar = gtk_window_get_titlebar(self->window);
  if (titlebar != nullptr && GTK_IS_HEADER_BAR(titlebar)) {
    gtk_header_bar_set_title(GTK_HEADER_BAR(titlebar), title);
  }
}

static void tray_method_call_cb(FlMethodChannel* channel,
                                FlMethodCall* method_call,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "init") == 0) {
    tray_init(self, args);
  } else if (g_strcmp0(method, "setUnread") == 0) {
    tray_set_unread(self, args);
  } else if (g_strcmp0(method, "showWindow") == 0) {
    show_window(self);
  } else if (g_strcmp0(method, "hideWindow") == 0) {
    hide_window(self);
  } else if (g_strcmp0(method, "setTitle") == 0) {
    set_window_title(self, args);
  } else if (g_strcmp0(method, "quit") == 0) {
    quit_application(self);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }

  fl_method_call_respond_success(method_call, nullptr, nullptr);
}

static void on_screen_cast_selected(const gchar* session, gboolean success,
                                    gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "session", fl_value_new_string(session));
  fl_value_set_string_take(args, "success", fl_value_new_bool(success));
  fl_method_channel_invoke_method(self->screen_cast_channel, "selected", args,
                                  nullptr, nullptr, nullptr);
}

static void on_screen_cast_closed(const gchar* session, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "session", fl_value_new_string(session));
  fl_method_channel_invoke_method(self->screen_cast_channel, "closed", args,
                                  nullptr, nullptr, nullptr);
}

static gchar* resolve_tray_icon_dir() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr) {
    return g_strdup("data/flutter_assets/assets/tray");
  }

  g_autofree gchar* dir = g_path_get_dirname(exe);
  return g_build_filename(dir, "data", "flutter_assets", "assets", "tray",
                          nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->window != nullptr) {
    show_window(self);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland use a header bar, unless the compositor prefers to
  // draw the title bar itself, e.g. on KDE.
  gboolean use_header_bar = TRUE;
  // Lines added to the template start
  // Please re-add these lines after updating the linux build files
  // If the user explicitly requests to disable the header bar, switch back to
  // using a traditional title bar
  const gchar* gtk_csd_env = g_getenv("GTK_CSD");
  if (gtk_csd_env != nullptr && g_strcmp0(gtk_csd_env, "1") != 0)
    use_header_bar = FALSE;
#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (gtk_csd_env == nullptr && GDK_IS_WAYLAND_DISPLAY(display) &&
      gdk_wayland_display_prefers_ssd(display)) {
    use_header_bar = FALSE;
    // Disable libhandy, otherwise it adds its own header bar
    g_setenv("GTK_CSD", "0", TRUE);
  }
#endif
  // Lines added to the template end
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
      // Lines added to the template start
      // Please re-add these lines after updating the linux build files
      // Disable libhandy here, otherwise the close button disappears on KDE X11
      g_setenv("GTK_CSD", "0", TRUE);
      // Lines added to the template end
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "BonitoChat");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "BonitoChat");
  }

  gtk_window_set_default_size(window, 1280, 860);

  GdkGeometry geometry;
  geometry.min_width = 400;
  geometry.min_height = 500;
  gtk_window_set_geometry_hints(window, nullptr, &geometry, GDK_HINT_MIN_SIZE);
  gtk_window_set_position(window, GTK_WIN_POS_CENTER);
  gboolean maximized = should_start_maximized();
  // A window that opens windowed sends no state change, so the state from an
  // earlier start would be restored next time.
  save_maximized(maximized);
  if (maximized) {
    gtk_window_maximize(window);
  }

  g_signal_connect(window, "delete-event", G_CALLBACK(on_delete_event), self);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(on_focus_out), self);
  g_signal_connect(window, "focus-in-event", G_CALLBACK(on_focus_in), self);
  g_signal_connect(window, "destroy", G_CALLBACK(on_window_destroy), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_window_state),
                   nullptr);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  if (self->start_hidden) {
    // handy_window shows the window while registering.
    gtk_widget_hide(GTK_WIDGET(window));
  }

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->tray_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "bonitochat/tray", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->tray_channel,
                                            tray_method_call_cb, self, nullptr);

  static const ScreenCastPortalCallbacks screen_cast_callbacks = {
      on_screen_cast_selected, on_screen_cast_closed};
  self->screen_cast_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "bonitochat/screen_cast", FL_METHOD_CODEC(codec));
  screen_cast_portal_set_callbacks(&screen_cast_callbacks, self);

  g_autofree gchar* icon = app_icon_path();
  if (g_file_test(icon, G_FILE_TEST_EXISTS)) {
    gtk_window_set_icon_from_file(window, icon, nullptr);
    gtk_window_set_default_icon_from_file(icon, nullptr);
  }

  gtk_widget_show(GTK_WIDGET(view));
  if (self->start_hidden) {
    gtk_widget_realize(GTK_WIDGET(window));
    gtk_widget_realize(GTK_WIDGET(view));
    g_timeout_add_seconds(30, hidden_start_timeout, self);
    return;
  }

  gtk_widget_show(GTK_WIDGET(window));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  gboolean explicit_hidden = FALSE;
  gboolean explicit_show = FALSE;
  for (gchar** arg = *arguments + 1; *arg != nullptr; arg++) {
    if (g_strcmp0(*arg, "--hidden") == 0) {
      explicit_hidden = TRUE;
    } else if (g_strcmp0(*arg, "--show") == 0) {
      explicit_show = TRUE;
    }
  }
  self->start_hidden =
      explicit_hidden || (!explicit_show && should_start_hidden());

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  if (g_application_get_is_remote(application) && explicit_hidden) {
    *exit_status = 0;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->notifier, status_notifier_free);
  g_clear_pointer(&self->tray_icon_dir, g_free);
  g_clear_pointer(&self->tray_path, g_free);
  g_clear_pointer(&self->tray_tooltip, g_free);
  screen_cast_portal_set_callbacks(nullptr, nullptr);
  g_clear_object(&self->tray_channel);
  g_clear_object(&self->screen_cast_channel);
  g_clear_object(&self->tray_icon);
#ifdef HAVE_XAPP
  g_clear_object(&self->xapp_icon);
#endif
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->tray_icon_dir = resolve_tray_icon_dir();
}

MyApplication* my_application_new() {
  // The program name becomes the Wayland app ID and the X11 window class.
  // Desktops use it to find the .desktop file, and with it the window icon.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_DEFAULT_FLAGS,
                                     nullptr));
}
