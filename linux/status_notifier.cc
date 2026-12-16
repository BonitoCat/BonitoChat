#include "status_notifier.h"

#define WATCHER_NAME "org.kde.StatusNotifierWatcher"
#define WATCHER_PATH "/StatusNotifierWatcher"
#define ITEM_INTERFACE "org.kde.StatusNotifierItem"
#define ITEM_PATH "/StatusNotifierItem"
#define MENU_INTERFACE "com.canonical.dbusmenu"
#define MENU_PATH "/StatusNotifierItem/Menu"

static const gchar kIntrospectionXml[] = R"XML(
<node>
  <interface name="org.kde.StatusNotifierItem">
    <property name="Category" type="s" access="read"/>
    <property name="Id" type="s" access="read"/>
    <property name="Title" type="s" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="WindowId" type="i" access="read"/>
    <property name="IconName" type="s" access="read"/>
    <property name="IconPixmap" type="a(iiay)" access="read"/>
    <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
    <property name="ItemIsMenu" type="b" access="read"/>
    <property name="Menu" type="o" access="read"/>
    <method name="ProvideXdgActivationToken">
      <arg name="token" type="s" direction="in"/>
    </method>
    <method name="Activate">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="SecondaryActivate">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="ContextMenu">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="Scroll">
      <arg name="delta" type="i" direction="in"/>
      <arg name="orientation" type="s" direction="in"/>
    </method>
    <signal name="NewIcon"/>
    <signal name="NewToolTip"/>
  </interface>
  <interface name="com.canonical.dbusmenu">
    <property name="Version" type="u" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="TextDirection" type="s" access="read"/>
    <property name="IconThemePath" type="as" access="read"/>
    <method name="GetLayout">
      <arg name="parentId" type="i" direction="in"/>
      <arg name="recursionDepth" type="i" direction="in"/>
      <arg name="propertyNames" type="as" direction="in"/>
      <arg name="revision" type="u" direction="out"/>
      <arg name="layout" type="(ia{sv}av)" direction="out"/>
    </method>
    <method name="GetGroupProperties">
      <arg name="ids" type="ai" direction="in"/>
      <arg name="propertyNames" type="as" direction="in"/>
      <arg name="properties" type="a(ia{sv})" direction="out"/>
    </method>
    <method name="GetProperty">
      <arg name="id" type="i" direction="in"/>
      <arg name="name" type="s" direction="in"/>
      <arg name="value" type="v" direction="out"/>
    </method>
    <method name="Event">
      <arg name="id" type="i" direction="in"/>
      <arg name="eventId" type="s" direction="in"/>
      <arg name="data" type="v" direction="in"/>
      <arg name="timestamp" type="u" direction="in"/>
    </method>
    <method name="EventGroup">
      <arg name="events" type="a(isvu)" direction="in"/>
      <arg name="idErrors" type="ai" direction="out"/>
    </method>
    <method name="AboutToShow">
      <arg name="id" type="i" direction="in"/>
      <arg name="needUpdate" type="b" direction="out"/>
    </method>
    <method name="AboutToShowGroup">
      <arg name="ids" type="ai" direction="in"/>
      <arg name="updatesNeeded" type="ai" direction="out"/>
      <arg name="idErrors" type="ai" direction="out"/>
    </method>
    <signal name="LayoutUpdated">
      <arg name="revision" type="u"/>
      <arg name="parent" type="i"/>
    </signal>
  </interface>
</node>
)XML";

enum { MENU_ROOT = 0, MENU_SHOW = 1, MENU_SEPARATOR = 2, MENU_QUIT = 3 };

struct _StatusNotifier {
  gchar* id;
  gchar* title;
  gchar* tooltip;
  gchar* show_label;
  gchar* quit_label;
  gchar* activation_token;
  GVariant* pixmap;
  guint menu_revision;
  gboolean available;

  StatusNotifierCallbacks callbacks;
  gpointer user_data;

  GDBusConnection* connection;
  GCancellable* cancellable;
  guint watch_id;
  guint item_registration;
  guint menu_registration;
};

static void set_available(StatusNotifier* self, gboolean available) {
  self->available = available;
  self->callbacks.available_changed(available, self->user_data);
}

static void emit_signal(StatusNotifier* self, const gchar* path,
                        const gchar* interface, const gchar* name,
                        GVariant* parameters) {
  if (self->connection == nullptr) {
    if (parameters != nullptr) {
      g_variant_unref(g_variant_ref_sink(parameters));
    }
    return;
  }

  g_dbus_connection_emit_signal(self->connection, nullptr, path, interface,
                                name, parameters, nullptr);
}

static GVariant* empty_pixmap() {
  return g_variant_new_array(G_VARIANT_TYPE("(iiay)"), nullptr, 0);
}

// Converts the image to the ARGB32 big endian format used by the protocol.
static GVariant* load_pixmap(const gchar* path) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GdkPixbuf) source = gdk_pixbuf_new_from_file(path, &error);
  if (source == nullptr) {
    g_warning("Failed to load tray icon: %s", error->message);
    return empty_pixmap();
  }

  g_autoptr(GdkPixbuf) pixbuf = gdk_pixbuf_add_alpha(source, FALSE, 0, 0, 0);
  const int width = gdk_pixbuf_get_width(pixbuf);
  const int height = gdk_pixbuf_get_height(pixbuf);
  const int stride = gdk_pixbuf_get_rowstride(pixbuf);
  const guint8* pixels = gdk_pixbuf_read_pixels(pixbuf);

  const gsize size = static_cast<gsize>(width) * height * 4;
  guint8* data = static_cast<guint8*>(g_malloc(size));
  guint8* out = data;
  for (int y = 0; y < height; y++) {
    const guint8* in = pixels + static_cast<gsize>(y) * stride;
    for (int x = 0; x < width; x++, in += 4, out += 4) {
      out[0] = in[3];
      out[1] = in[0];
      out[2] = in[1];
      out[3] = in[2];
    }
  }

  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a(iiay)"));
  g_variant_builder_add(
      &builder, "(ii@ay)", width, height,
      g_variant_new_from_data(G_VARIANT_TYPE("ay"), data, size, TRUE, g_free,
                              data));
  return g_variant_builder_end(&builder);
}

static GVariant* menu_item_properties(StatusNotifier* self, gint32 id) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a{sv}"));
  if (id == MENU_ROOT) {
    g_variant_builder_add(&builder, "{sv}", "children-display",
                          g_variant_new_string("submenu"));
  } else if (id == MENU_SEPARATOR) {
    g_variant_builder_add(&builder, "{sv}", "type",
                          g_variant_new_string("separator"));
  } else if (id == MENU_SHOW || id == MENU_QUIT) {
    // Underscores mark access keys in dbusmenu labels, so escape them.
    g_auto(GStrv) parts = g_strsplit(
        id == MENU_SHOW ? self->show_label : self->quit_label, "_", -1);
    g_autofree gchar* label = g_strjoinv("__", parts);
    g_variant_builder_add(&builder, "{sv}", "label",
                          g_variant_new_string(label));
  }

  return g_variant_builder_end(&builder);
}

static GVariant* menu_layout(StatusNotifier* self, gint32 id, gint32 depth) {
  GVariantBuilder children;
  g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
  if (id == MENU_ROOT && depth != 0) {
    for (gint32 child = MENU_SHOW; child <= MENU_QUIT; child++) {
      g_variant_builder_add(&children, "v", menu_layout(self, child, 0));
    }
  }

  return g_variant_new("(i@a{sv}av)", id, menu_item_properties(self, id),
                       &children);
}

static void menu_event(StatusNotifier* self, gint32 id, const gchar* event) {
  if (g_strcmp0(event, "clicked") != 0) {
    return;
  }

  if (id == MENU_SHOW) {
    g_autofree gchar* token = g_steal_pointer(&self->activation_token);
    self->callbacks.show(token, self->user_data);
  } else if (id == MENU_QUIT) {
    self->callbacks.quit(self->user_data);
  }
}

static void on_menu_method(GDBusConnection* connection, const gchar* sender,
                           const gchar* path, const gchar* interface,
                           const gchar* method, GVariant* parameters,
                           GDBusMethodInvocation* invocation,
                           gpointer user_data) {
  StatusNotifier* self = static_cast<StatusNotifier*>(user_data);

  if (g_strcmp0(method, "GetLayout") == 0) {
    gint32 id, depth;
    g_variant_get(parameters, "(ii@as)", &id, &depth, nullptr);
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(u@(ia{sv}av))", self->menu_revision,
                                  menu_layout(self, id, depth)));
  } else if (g_strcmp0(method, "GetGroupProperties") == 0) {
    g_autoptr(GVariantIter) ids = nullptr;
    g_variant_get(parameters, "(ai@as)", &ids, nullptr);

    GVariantBuilder result;
    g_variant_builder_init(&result, G_VARIANT_TYPE("a(ia{sv})"));
    if (g_variant_iter_n_children(ids) == 0) {
      for (gint32 id = MENU_ROOT; id <= MENU_QUIT; id++) {
        g_variant_builder_add(&result, "(i@a{sv})", id,
                              menu_item_properties(self, id));
      }
    }
    gint32 id;
    while (g_variant_iter_next(ids, "i", &id)) {
      g_variant_builder_add(&result, "(i@a{sv})", id,
                            menu_item_properties(self, id));
    }
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(a(ia{sv}))", &result));
  } else if (g_strcmp0(method, "GetProperty") == 0) {
    gint32 id;
    const gchar* name;
    g_variant_get(parameters, "(i&s)", &id, &name);
    g_autoptr(GVariant) properties =
        g_variant_ref_sink(menu_item_properties(self, id));
    g_autoptr(GVariant) value =
        g_variant_lookup_value(properties, name, nullptr);
    if (value == nullptr) {
      g_dbus_method_invocation_return_error(
          invocation, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS,
          "No property %s on menu item %d", name, id);
      return;
    }
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(v)", value));
  } else if (g_strcmp0(method, "Event") == 0) {
    gint32 id;
    const gchar* event;
    g_variant_get(parameters, "(i&s@vu)", &id, &event, nullptr, nullptr);
    g_dbus_method_invocation_return_value(invocation, nullptr);
    menu_event(self, id, event);
  } else if (g_strcmp0(method, "EventGroup") == 0) {
    g_autoptr(GVariantIter) events = nullptr;
    g_variant_get(parameters, "(a(isvu))", &events);
    g_dbus_method_invocation_return_value(
        invocation,
        g_variant_new("(@ai)",
                      g_variant_new_array(G_VARIANT_TYPE_INT32, nullptr, 0)));

    gint32 id;
    const gchar* event;
    while (g_variant_iter_next(events, "(i&s@vu)", &id, &event, nullptr,
                               nullptr)) {
      menu_event(self, id, event);
    }
  } else if (g_strcmp0(method, "AboutToShow") == 0) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", FALSE));
  } else if (g_strcmp0(method, "AboutToShowGroup") == 0) {
    g_dbus_method_invocation_return_value(
        invocation,
        g_variant_new("(@ai@ai)",
                      g_variant_new_array(G_VARIANT_TYPE_INT32, nullptr, 0),
                      g_variant_new_array(G_VARIANT_TYPE_INT32, nullptr, 0)));
  }
}

static GVariant* on_menu_get_property(GDBusConnection* connection,
                                      const gchar* sender, const gchar* path,
                                      const gchar* interface,
                                      const gchar* property, GError** error,
                                      gpointer user_data) {
  if (g_strcmp0(property, "Version") == 0) {
    return g_variant_new_uint32(3);
  }
  if (g_strcmp0(property, "Status") == 0) {
    return g_variant_new_string("normal");
  }
  if (g_strcmp0(property, "TextDirection") == 0) {
    return g_variant_new_string(
        gtk_widget_get_default_direction() == GTK_TEXT_DIR_RTL ? "rtl" : "ltr");
  }

  return g_variant_new_strv(nullptr, 0);
}

static void on_item_method(GDBusConnection* connection, const gchar* sender,
                           const gchar* path, const gchar* interface,
                           const gchar* method, GVariant* parameters,
                           GDBusMethodInvocation* invocation,
                           gpointer user_data) {
  StatusNotifier* self = static_cast<StatusNotifier*>(user_data);
  g_dbus_method_invocation_return_value(invocation, nullptr);

  if (g_strcmp0(method, "ProvideXdgActivationToken") == 0) {
    g_free(self->activation_token);
    g_variant_get(parameters, "(s)", &self->activation_token);
  } else if (g_strcmp0(method, "Activate") == 0) {
    g_autofree gchar* token = g_steal_pointer(&self->activation_token);
    self->callbacks.activate(token, self->user_data);
  }
}

static GVariant* on_item_get_property(GDBusConnection* connection,
                                      const gchar* sender, const gchar* path,
                                      const gchar* interface,
                                      const gchar* property, GError** error,
                                      gpointer user_data) {
  StatusNotifier* self = static_cast<StatusNotifier*>(user_data);

  if (g_strcmp0(property, "Category") == 0) {
    return g_variant_new_string("Communications");
  }
  if (g_strcmp0(property, "Id") == 0) {
    return g_variant_new_string(self->id);
  }
  if (g_strcmp0(property, "Title") == 0) {
    return g_variant_new_string(self->title);
  }
  if (g_strcmp0(property, "Status") == 0) {
    return g_variant_new_string("Active");
  }
  if (g_strcmp0(property, "WindowId") == 0) {
    return g_variant_new_int32(0);
  }
  if (g_strcmp0(property, "IconPixmap") == 0) {
    return g_variant_ref(self->pixmap);
  }
  if (g_strcmp0(property, "ToolTip") == 0) {
    return g_variant_new("(s@a(iiay)ss)", "", empty_pixmap(), self->tooltip,
                         "");
  }
  if (g_strcmp0(property, "ItemIsMenu") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  if (g_strcmp0(property, "Menu") == 0) {
    return g_variant_new_object_path(MENU_PATH);
  }

  return g_variant_new_string("");
}

static const GDBusInterfaceVTable kItemVTable = {
    on_item_method, on_item_get_property, nullptr, {nullptr}};
static const GDBusInterfaceVTable kMenuVTable = {
    on_menu_method, on_menu_get_property, nullptr, {nullptr}};

static gboolean export_objects(StatusNotifier* self,
                               GDBusConnection* connection) {
  if (self->connection != nullptr) {
    return TRUE;
  }

  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusNodeInfo) node =
      g_dbus_node_info_new_for_xml(kIntrospectionXml, &error);
  if (node == nullptr) {
    g_warning("Invalid tray introspection data: %s", error->message);
    return FALSE;
  }

  self->item_registration = g_dbus_connection_register_object(
      connection, ITEM_PATH,
      g_dbus_node_info_lookup_interface(node, ITEM_INTERFACE), &kItemVTable,
      self, nullptr, &error);
  if (self->item_registration == 0) {
    g_warning("Failed to export tray icon: %s", error->message);
    return FALSE;
  }

  self->menu_registration = g_dbus_connection_register_object(
      connection, MENU_PATH,
      g_dbus_node_info_lookup_interface(node, MENU_INTERFACE), &kMenuVTable,
      self, nullptr, &error);
  if (self->menu_registration == 0) {
    g_warning("Failed to export tray menu: %s", error->message);
    g_dbus_connection_unregister_object(connection, self->item_registration);
    self->item_registration = 0;
    return FALSE;
  }

  self->connection = G_DBUS_CONNECTION(g_object_ref(connection));
  return TRUE;
}

static void on_registered(GObject* source, GAsyncResult* result,
                          gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
    return;  // user_data has been freed.
  }

  StatusNotifier* self = static_cast<StatusNotifier*>(user_data);
  if (reply == nullptr) {
    g_warning("Failed to register tray icon: %s", error->message);
  }
  set_available(self, reply != nullptr);
}

static void on_watcher_appeared(GDBusConnection* connection, const gchar* name,
                                const gchar* owner, gpointer user_data) {
  StatusNotifier* self = static_cast<StatusNotifier*>(user_data);
  if (!export_objects(self, connection)) {
    set_available(self, FALSE);
    return;
  }

  g_dbus_connection_call(
      connection, WATCHER_NAME, WATCHER_PATH, WATCHER_NAME,
      "RegisterStatusNotifierItem",
      g_variant_new("(s)", g_dbus_connection_get_unique_name(connection)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, -1, self->cancellable, on_registered,
      self);
}

static void on_watcher_vanished(GDBusConnection* connection, const gchar* name,
                                gpointer user_data) {
  set_available(static_cast<StatusNotifier*>(user_data), FALSE);
}

StatusNotifier* status_notifier_new(const gchar* id, const gchar* title,
                                    const StatusNotifierCallbacks* callbacks,
                                    gpointer user_data) {
  StatusNotifier* self = g_new0(StatusNotifier, 1);
  self->id = g_strdup(id);
  self->title = g_strdup(title);
  self->tooltip = g_strdup(title);
  self->show_label = g_strdup("Open");
  self->quit_label = g_strdup("Quit");
  self->pixmap = g_variant_ref_sink(empty_pixmap());
  self->menu_revision = 1;
  self->callbacks = *callbacks;
  self->user_data = user_data;
  self->cancellable = g_cancellable_new();
  self->watch_id = g_bus_watch_name(
      G_BUS_TYPE_SESSION, WATCHER_NAME, G_BUS_NAME_WATCHER_FLAGS_NONE,
      on_watcher_appeared, on_watcher_vanished, self, nullptr);
  return self;
}

void status_notifier_set_icon(StatusNotifier* self, const gchar* path) {
  g_variant_unref(self->pixmap);
  self->pixmap = g_variant_ref_sink(load_pixmap(path));
  emit_signal(self, ITEM_PATH, ITEM_INTERFACE, "NewIcon", nullptr);
}

void status_notifier_set_tooltip(StatusNotifier* self, const gchar* tooltip) {
  g_free(self->tooltip);
  self->tooltip = g_strdup(tooltip);
  emit_signal(self, ITEM_PATH, ITEM_INTERFACE, "NewToolTip", nullptr);
}

void status_notifier_set_labels(StatusNotifier* self, const gchar* show_label,
                                const gchar* quit_label) {
  g_free(self->show_label);
  g_free(self->quit_label);
  self->show_label = g_strdup(show_label);
  self->quit_label = g_strdup(quit_label);
  self->menu_revision++;
  emit_signal(self, MENU_PATH, MENU_INTERFACE, "LayoutUpdated",
              g_variant_new("(ui)", self->menu_revision, MENU_ROOT));
}

gboolean status_notifier_is_visible(StatusNotifier* self) {
  if (!self->available || self->connection == nullptr) {
    return FALSE;
  }

  g_autoptr(GVariant) result = g_dbus_connection_call_sync(
      self->connection, WATCHER_NAME, WATCHER_PATH,
      "org.freedesktop.DBus.Properties", "Get",
      g_variant_new("(ss)", WATCHER_NAME, "IsStatusNotifierHostRegistered"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, nullptr,
      nullptr);
  if (result == nullptr) {
    return TRUE;
  }

  g_autoptr(GVariant) value = nullptr;
  g_variant_get(result, "(v)", &value);
  if (!g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN)) {
    return TRUE;
  }

  return g_variant_get_boolean(value);
}

void status_notifier_free(StatusNotifier* self) {
  g_cancellable_cancel(self->cancellable);
  g_object_unref(self->cancellable);
  g_bus_unwatch_name(self->watch_id);
  if (self->connection != nullptr) {
    g_dbus_connection_unregister_object(self->connection,
                                        self->item_registration);
    g_dbus_connection_unregister_object(self->connection,
                                        self->menu_registration);
    g_object_unref(self->connection);
  }
  g_variant_unref(self->pixmap);
  g_free(self->activation_token);
  g_free(self->quit_label);
  g_free(self->show_label);
  g_free(self->tooltip);
  g_free(self->title);
  g_free(self->id);
  g_free(self);
}
