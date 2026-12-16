#ifndef SCREEN_CAST_PORTAL_H_
#define SCREEN_CAST_PORTAL_H_

#include <glib.h>

// Adjusts how WebRTC uses the ScreenCast portal, which is the only way to
// capture the screen on Wayland. WebRTC has no options for any of this:
//
// - It only asks for screens. Windows are offered as well here.
// - It restores the previous choice without asking again.
// - It opens a session just for listing the sources, which is never closed.
//   There is nothing to list on Wayland, so this session is refused.
//
// This works by overriding g_dbus_proxy_call() for the whole process.

typedef struct {
  // The user has chosen a source, or has cancelled the dialog.
  void (*selected)(const gchar* session, gboolean success, gpointer user_data);
  // The desktop ended the session, e.g. because the window was closed.
  void (*closed)(const gchar* session, gpointer user_data);
} ScreenCastPortalCallbacks;

// The callbacks are called on the main thread. Pass nullptr to remove them.
void screen_cast_portal_set_callbacks(
    const ScreenCastPortalCallbacks* callbacks, gpointer user_data);

#endif  // SCREEN_CAST_PORTAL_H_
