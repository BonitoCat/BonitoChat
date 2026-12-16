#include "screen_cast_portal.h"

#include <dlfcn.h>
#include <gio/gio.h>

static const gchar kPortalName[] = "org.freedesktop.portal.Desktop";
static const gchar kScreenCastInterface[] = "org.freedesktop.portal.ScreenCast";
static const gchar kRequestInterface[] = "org.freedesktop.portal.Request";
static const gchar kSessionInterface[] = "org.freedesktop.portal.Session";

static const guint32 kSourceTypeMonitor = 1;
static const guint32 kSourceTypeWindow = 2;

static const ScreenCastPortalCallbacks* portal_callbacks = nullptr;
static gpointer portal_user_data = nullptr;

typedef struct {
  GDBusConnection* connection;
  guint subscription;
  gchar* session;
} Subscription;

typedef struct {
  gchar* session;
  gboolean closed;
  gboolean success;
} Notification;

void screen_cast_portal_set_callbacks(
    const ScreenCastPortalCallbacks* callbacks, gpointer user_data) {
  portal_callbacks = callbacks;
  portal_user_data = user_data;
}

static gboolean deliver_notification(gpointer user_data) {
  Notification* notification = static_cast<Notification*>(user_data);
  if (portal_callbacks != nullptr) {
    if (notification->closed) {
      portal_callbacks->closed(notification->session, portal_user_data);
    } else {
      portal_callbacks->selected(notification->session, notification->success,
                                 portal_user_data);
    }
  }

  g_free(notification->session);
  g_free(notification);
  return G_SOURCE_REMOVE;
}

static void notify(const gchar* session, gboolean closed, gboolean success) {
  Notification* notification = g_new0(Notification, 1);
  notification->session = g_strdup(session);
  notification->closed = closed;
  notification->success = success;
  g_idle_add(deliver_notification, notification);
}

static void subscription_free(gpointer user_data) {
  Subscription* subscription = static_cast<Subscription*>(user_data);
  g_object_unref(subscription->connection);
  g_free(subscription->session);
  g_free(subscription);
}

static void on_response(GDBusConnection* connection, const gchar* sender,
                        const gchar* path, const gchar* interface,
                        const gchar* signal, GVariant* parameters,
                        gpointer user_data) {
  Subscription* subscription = static_cast<Subscription*>(user_data);
  guint32 response = 1;
  g_variant_get_child(parameters, 0, "u", &response);
  notify(subscription->session, FALSE, response == 0);
  g_dbus_connection_signal_unsubscribe(connection, subscription->subscription);
}

static void on_session_closed(GDBusConnection* connection, const gchar* sender,
                              const gchar* path, const gchar* interface,
                              const gchar* signal, GVariant* parameters,
                              gpointer user_data) {
  Subscription* subscription = static_cast<Subscription*>(user_data);
  notify(subscription->session, TRUE, FALSE);
  g_dbus_connection_signal_unsubscribe(connection, subscription->subscription);
}

static void subscribe(GDBusProxy* proxy, const gchar* interface,
                      const gchar* signal, const gchar* path,
                      const gchar* session, GDBusSignalCallback callback) {
  GDBusConnection* connection = g_dbus_proxy_get_connection(proxy);
  Subscription* subscription = g_new0(Subscription, 1);
  subscription->connection = G_DBUS_CONNECTION(g_object_ref(connection));
  subscription->session = g_strdup(session);
  subscription->subscription = g_dbus_connection_signal_subscribe(
      connection, kPortalName, interface, signal, path, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, callback, subscription, subscription_free);
}

// The path on which the portal answers the request with these options.
static gchar* request_path(GDBusProxy* proxy, GVariant* options) {
  const gchar* token = nullptr;
  const gchar* name =
      g_dbus_connection_get_unique_name(g_dbus_proxy_get_connection(proxy));
  if (name == nullptr ||
      !g_variant_lookup(options, "handle_token", "&s", &token)) {
    return nullptr;
  }

  g_autofree gchar* sender = g_strdelimit(g_strdup(name + 1), ".", '_');
  return g_strdup_printf("/org/freedesktop/portal/desktop/request/%s/%s",
                         sender, token);
}

static guint32 wanted_source_types(GDBusProxy* proxy) {
  guint32 available = kSourceTypeMonitor;
  g_autoptr(GVariant) property =
      g_dbus_proxy_get_cached_property(proxy, "AvailableSourceTypes");
  if (property != nullptr &&
      g_variant_is_of_type(property, G_VARIANT_TYPE_UINT32)) {
    available = g_variant_get_uint32(property);
  }

  guint32 types = available & (kSourceTypeMonitor | kSourceTypeWindow);
  return types != 0 ? types : kSourceTypeMonitor;
}

static GVariant* adjust_select_sources(GDBusProxy* proxy,
                                       GVariant* parameters) {
  const gchar* session = nullptr;
  g_autoptr(GVariant) options = nullptr;
  g_variant_get(parameters, "(&o@a{sv})", &session, &options);

  g_auto(GVariantDict) dict;
  g_variant_dict_init(&dict, options);
  g_variant_dict_insert(&dict, "types", "u", wanted_source_types(proxy));
  g_variant_dict_remove(&dict, "persist_mode");
  g_variant_dict_remove(&dict, "restore_token");

  return g_variant_new("(o@a{sv})", session, g_variant_dict_end(&dict));
}

static void watch_session(GDBusProxy* proxy, GVariant* parameters) {
  const gchar* session = nullptr;
  g_autoptr(GVariant) options = nullptr;
  g_variant_get(parameters, "(&o&s@a{sv})", &session, nullptr, &options);

  g_autofree gchar* path = request_path(proxy, options);
  if (path != nullptr) {
    subscribe(proxy, kRequestInterface, "Response", path, session, on_response);
  }
  subscribe(proxy, kSessionInterface, "Closed", session, session,
            on_session_closed);
}

typedef void (*ProxyCall)(GDBusProxy*, const gchar*, GVariant*, GDBusCallFlags,
                          gint, GCancellable*, GAsyncReadyCallback, gpointer);

extern "C" __attribute__((visibility("default"))) void g_dbus_proxy_call(
    GDBusProxy* proxy, const gchar* method_name, GVariant* parameters,
    GDBusCallFlags flags, gint timeout_msec, GCancellable* cancellable,
    GAsyncReadyCallback callback, gpointer user_data) {
  static const ProxyCall real_call =
      reinterpret_cast<ProxyCall>(dlsym(RTLD_NEXT, "g_dbus_proxy_call"));
  if (real_call == nullptr) {
    g_error("g_dbus_proxy_call not found");
  }

  if (parameters == nullptr ||
      g_strcmp0(g_dbus_proxy_get_interface_name(proxy),
                kScreenCastInterface) != 0) {
    real_call(proxy, method_name, parameters, flags, timeout_msec, cancellable,
              callback, user_data);
    return;
  }

  // Takes ownership of the parameters if they are floating, like the original.
  g_autoptr(GVariant) original = g_variant_ref_sink(parameters);
  GVariant* adjusted = original;

  if (g_strcmp0(method_name, "CreateSession") == 0) {
    // The list of sources is created once per process and always before the
    // first capturer, so the first session belongs to it. An unknown method
    // makes the request fail like on a desktop without this portal.
    static gboolean list_refused = FALSE;
    if (!list_refused) {
      list_refused = TRUE;
      method_name = "BonitoChatRefusedListSession";
    }
  } else if (g_strcmp0(method_name, "SelectSources") == 0 &&
             g_variant_is_of_type(original, G_VARIANT_TYPE("(oa{sv})"))) {
    adjusted = adjust_select_sources(proxy, original);
  } else if (g_strcmp0(method_name, "Start") == 0 &&
             g_variant_is_of_type(original, G_VARIANT_TYPE("(osa{sv})"))) {
    watch_session(proxy, original);
  }

  real_call(proxy, method_name, adjusted, flags, timeout_msec, cancellable,
            callback, user_data);
}
