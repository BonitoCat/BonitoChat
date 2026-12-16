#ifndef STATUS_NOTIFIER_H_
#define STATUS_NOTIFIER_H_

#include <gtk/gtk.h>

// Tray icon using the org.kde.StatusNotifierItem D-Bus protocol. Unlike
// GtkStatusIcon (XEmbed) this also works on Wayland.
typedef struct _StatusNotifier StatusNotifier;

typedef struct {
  // activation_token is the xdg-activation token of the click, or nullptr.
  void (*activate)(const gchar* activation_token, gpointer user_data);
  void (*show)(const gchar* activation_token, gpointer user_data);
  void (*quit)(gpointer user_data);
  // Called whenever a tray that accepts the icon appears or goes away. Always
  // called at least once after creation.
  void (*available_changed)(gboolean available, gpointer user_data);
} StatusNotifierCallbacks;

StatusNotifier* status_notifier_new(const gchar* id, const gchar* title,
                                    const StatusNotifierCallbacks* callbacks,
                                    gpointer user_data);

void status_notifier_set_icon(StatusNotifier* self, const gchar* path);

void status_notifier_set_tooltip(StatusNotifier* self, const gchar* tooltip);

void status_notifier_set_labels(StatusNotifier* self, const gchar* show_label,
                                const gchar* quit_label);

gboolean status_notifier_is_visible(StatusNotifier* self);

void status_notifier_free(StatusNotifier* self);

#endif  // STATUS_NOTIFIER_H_
