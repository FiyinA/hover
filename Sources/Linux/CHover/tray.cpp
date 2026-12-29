// Hover's icon in the desktop's bar, as KDE and the bars of most desktops ask for it (StatusNotifierItem). GNOME shows it with the
// extension that Ubuntu comes with; without a bar for it, nothing is shown and nothing is lost: the orb and the shortcuts are there.
#include <gio/gio.h>
#include <unistd.h>

#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "linux.h"

namespace {
const char *about =
    "<node><interface name='org.kde.StatusNotifierItem'>"
    "<property name='Category' type='s' access='read'/><property name='Id' type='s' access='read'/><property name='Title' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/><property name='WindowId' type='u' access='read'/><property name='IconName' type='s' access='read'/>"
    "<property name='IconPixmap' type='a(iiay)' access='read'/><property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/><property name='Menu' type='o' access='read'/>"
    "<method name='ContextMenu'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='Activate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='SecondaryActivate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "<method name='Scroll'><arg name='delta' type='i' direction='in'/><arg name='orientation' type='s' direction='in'/></method>"
    "<signal name='NewIcon'/><signal name='NewToolTip'/><signal name='NewStatus'><arg name='status' type='s'/></signal>"
    "</interface></node>";
const char *path = "/StatusNotifierItem", *item = "org.kde.StatusNotifierItem", *watcher = "org.kde.StatusNotifierWatcher";

struct Tray {
  std::mutex lock;
  std::string tip;
  std::vector<uint8_t> pixels;
  int side = 0;
  void (*pressed)(void) = nullptr;
  GDBusConnection *bus = nullptr;
  guint object = 0;
  bool started = false;

  GVariant *icon() {
    GVariantBuilder all;
    g_variant_builder_init(&all, G_VARIANT_TYPE("a(iiay)"));
    if (side) g_variant_builder_add(&all, "(ii@ay)", side, side, g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, pixels.data(), pixels.size(), 1));
    return g_variant_builder_end(&all);
  }
};
Tray &tray() {
  static auto &t = *new Tray;
  return t;
}
void call(GDBusConnection *, const char *, const char *, const char *, const char *method, GVariant *, GDBusMethodInvocation *asked, gpointer) {
  g_dbus_method_invocation_return_value(asked, nullptr);
  if (strcmp(method, "Scroll") && tray().pressed) tray().pressed();
}
GVariant *get(GDBusConnection *, const char *, const char *, const char *, const char *name, GError **, gpointer) {
  auto &t = tray();
  std::lock_guard g(t.lock);
  std::string n = name;
  if (n == "Category") return g_variant_new_string("ApplicationStatus");
  if (n == "Id") return g_variant_new_string("hover");
  if (n == "Title") return g_variant_new_string("Hover");
  if (n == "Status") return g_variant_new_string("Active");
  if (n == "WindowId") return g_variant_new_uint32(0);
  if (n == "IconName") return g_variant_new_string("");
  if (n == "IconPixmap") return t.icon();
  if (n == "ToolTip") return g_variant_new("(s@a(iiay)ss)", "", t.icon(), t.tip.c_str(), "");
  if (n == "ItemIsMenu") return g_variant_new_boolean(false);
  if (n == "Menu") return g_variant_new_object_path("/NO_DBUSMENU");
  return nullptr;
}
const GDBusInterfaceVTable table = {call, get, nullptr, {}};

/// The bar is there, or has started again.
void appeared(GDBusConnection *bus, const char *, const char *, gpointer) {
  g_dbus_connection_call(bus, watcher, "/StatusNotifierWatcher", watcher, "RegisterStatusNotifierItem", g_variant_new("(s)", g_dbus_connection_get_unique_name(bus)),
                         nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START, 3000, nullptr, nullptr, nullptr);
}
void serve() {
  auto &t = tray();
  auto context = g_main_context_new();
  g_main_context_push_thread_default(context);
  // A connection of its own: the bar knows an icon by the name of its connection.
  gchar *address = g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  auto bus = address ? g_dbus_connection_new_for_address_sync(
                           address, (GDBusConnectionFlags)(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION), nullptr, nullptr, nullptr)
                     : nullptr;
  g_free(address);
  if (!bus) return;
  // Hover goes on when the bus ends.
  g_dbus_connection_set_exit_on_close(bus, FALSE);
  auto node = g_dbus_node_info_new_for_xml(about, nullptr);
  {
    std::lock_guard g(t.lock);
    t.object = g_dbus_connection_register_object(bus, path, node->interfaces[0], &table, nullptr, nullptr, nullptr);
    t.bus = bus;
  }
  g_bus_watch_name_on_connection(bus, watcher, G_BUS_NAME_WATCHER_FLAGS_NONE, appeared, nullptr, nullptr, nullptr);
  g_main_loop_run(g_main_loop_new(context, FALSE));
}
}  // namespace

void hv_tray_show(const char *tip, const uint8_t *pixels, int32_t side, void (*pressed)(void)) {
  auto &t = tray();
  bool first;
  GDBusConnection *bus;
  {
    std::lock_guard g(t.lock);
    t.tip = tip, t.side = side, t.pressed = pressed;
    t.pixels.resize((size_t)side * side * 4);
    // Blue first with the colours dimmed by the opacity, to opacity first with whole ones.
    for (size_t i = 0; i < t.pixels.size(); i += 4) {
      unsigned a = pixels[i + 3];
      t.pixels[i] = (uint8_t)a;
      for (size_t k = 0; k < 3; k++) t.pixels[i + 1 + k] = (uint8_t)(a ? std::min(255u, pixels[i + 2 - k] * 255u / a) : 0);
    }
    first = !t.started, t.started = true, bus = t.bus;
  }
  if (first) return std::thread(serve).detach();
  if (!bus) return;
  g_dbus_connection_emit_signal(bus, nullptr, path, item, "NewIcon", nullptr, nullptr);
  g_dbus_connection_emit_signal(bus, nullptr, path, item, "NewToolTip", nullptr, nullptr);
}
void hv_tray_remove(void) {
  auto &t = tray();
  std::lock_guard g(t.lock);
  if (t.bus) g_dbus_connection_close_sync(t.bus, nullptr, nullptr);
  t.bus = nullptr;
}
