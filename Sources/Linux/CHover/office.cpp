// Files, folders and the installed apps. Excel does not exist here.
#include "office.h"

#include <gio/gdesktopappinfo.h>
#include <gio/gio.h>
#include <strings.h>

#include <algorithm>
#include <cstring>
#include <string>
#include <vector>

#include "canvas.h"
#include "linux.h"
#include "spoken.h"
#include "trust.h"
#include "x.h"

static std::string plain(const uint16_t *s) {
  auto made = s ? g_utf16_to_utf8(s, -1, nullptr, nullptr, nullptr) : nullptr;
  std::string out = made ? made : "";
  g_free(made);
  return out;
}
static uint16_t *wide(const std::string &s) {
  glong n = 0;
  auto made = g_utf8_to_utf16(s.data(), (glong)s.size(), nullptr, &n, nullptr);
  auto out = (uint16_t *)calloc((size_t)n + 1, 2);
  if (made && out) memcpy(out, made, (size_t)n * 2);
  g_free(made);
  return out;
}
static bool put(const std::string &s, uint16_t *out, int32_t room) {
  auto w = wide(s);
  int32_t n = 0;
  while (w[n]) n++;
  bool fits = n > 0 && n < room;
  if (fits) memcpy(out, w, (size_t)(n + 1) * 2);
  free(w);
  return fits;
}

// MARK: the files app

bool hv_folder_shown(uint64_t window, uint16_t **path, uint16_t **selected) {
  std::string at;
  if (!window) {
    auto desktop = g_get_user_special_dir(G_USER_DIRECTORY_DESKTOP);
    at = desktop ? desktop : std::string(g_get_home_dir()) + "/Desktop";
  } else {
    // GNOME's files app names its windows on the bus, and tells what each shows.
    std::string object, name;
    {
      auto &l = x::ask();
      std::lock_guard g(l.lock);
      if (!l.d) return false;
      object = x::text(l.d, (Window)window, "_GTK_WINDOW_OBJECT_PATH"), name = x::text(l.d, (Window)window, "_GTK_UNIQUE_BUS_NAME");
    }
    if (object.empty() || name.empty()) return false;
    auto bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (!bus) return false;
    auto r = g_dbus_connection_call_sync(bus, name.c_str(), "/org/freedesktop/FileManager1", "org.freedesktop.DBus.Properties", "Get",
                                         g_variant_new("(ss)", "org.freedesktop.FileManager1", "OpenWindowsWithLocations"), G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 1500,
                                         nullptr, nullptr);
    if (r) {
      GVariant *in = nullptr;
      g_variant_get(r, "(v)", &in);
      if (g_variant_is_of_type(in, G_VARIANT_TYPE("a{sas}"))) {
        if (auto list = g_variant_lookup_value(in, object.c_str(), G_VARIANT_TYPE("as"))) {
          // The tab in front is not told apart: with several, nobody knows.
          if (g_variant_n_children(list) == 1) {
            const char *uri;
            g_variant_get_child(list, 0, "&s", &uri);
            if (auto file = g_filename_from_uri(uri, nullptr, nullptr)) at = file, g_free(file);
          }
          g_variant_unref(list);
        }
      }
      g_variant_unref(in);
      g_variant_unref(r);
    }
    g_object_unref(bus);
  }
  if (at.empty() || !g_file_test(at.c_str(), G_FILE_TEST_IS_DIR)) return false;
  *path = wide(at);
  *selected = wide("");
  return true;
}
uint16_t *hv_file_kind(const uint16_t *name, bool folder) {
  auto n = plain(name);
  auto type = folder ? g_strdup("inode/directory") : g_content_type_guess(n.c_str(), nullptr, 0, nullptr);
  auto said = g_content_type_get_description(type);
  auto out = wide(said ? said : "");
  g_free(said), g_free(type);
  return out;
}
bool hv_recycles(const uint16_t *path) {
  auto file = g_file_new_for_path(plain(path).c_str());
  auto info = g_file_query_info(file, G_FILE_ATTRIBUTE_ACCESS_CAN_TRASH, G_FILE_QUERY_INFO_NOFOLLOW_SYMLINKS, nullptr, nullptr);
  bool can = info && g_file_info_get_attribute_boolean(info, G_FILE_ATTRIBUTE_ACCESS_CAN_TRASH);
  if (info) g_object_unref(info);
  g_object_unref(file);
  return can;
}
// In Windows' numbers, which the shared code knows.
static int32_t told(GError *e) {
  if (!e) return 0;
  uint32_t code = 0x80004005;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_EXISTS)) code = 0x800700B7;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_NOT_FOUND)) code = 0x80070002;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED)) code = 0x80070005;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED)) code = 0x80070032;
  g_error_free(e);
  return (int32_t)code;
}
int32_t hv_file_do(int32_t what, const uint16_t *path, const uint16_t *to) {
  auto from = plain(path);
  while (from.size() > 1 && from.back() == '/') from.pop_back();
  auto cut = from.find_last_of('/');
  if (cut == std::string::npos || cut + 1 == from.size()) return (int32_t)0x80070057;
  auto file = g_file_new_for_path(from.c_str());
  GError *e = nullptr;
  if (what == HV_FILE_RECYCLE) {
    g_file_trash(file, nullptr, &e);
  } else {
    auto name = plain(to);
    auto target = what == HV_FILE_MOVE ? name + from.substr(cut) : from.substr(0, cut + 1) + name;
    if (what == HV_FILE_RENAME && (name.empty() || name == "." || name == ".." || name.find('/') != std::string::npos)) {
      g_object_unref(file);
      return (int32_t)0x80070057;
    }
    auto there = g_file_new_for_path(target.c_str());
    // Refuses to replace anything.
    if (target != from) g_file_move(file, there, G_FILE_COPY_NOFOLLOW_SYMLINKS, nullptr, nullptr, nullptr, &e);
    g_object_unref(there);
  }
  g_object_unref(file);
  return told(e);
}

// MARK: apps

static std::string program(GAppInfo *app) {
  auto name = g_app_info_get_executable(app);
  if (!name) return "";
  auto full = g_find_program_in_path(name);
  std::string out = full ? full : "";
  g_free(full);
  return out;
}
uint16_t *hv_apps(void) {
  std::string out;
  auto all = g_app_info_get_all();
  for (auto l = all; l; l = l->next) {
    auto app = (GAppInfo *)l->data;
    if (g_app_info_should_show(app) && g_app_info_get_id(app)) {
      std::string name = g_app_info_get_display_name(app);
      std::replace_if(name.begin(), name.end(), [](char c) { return c == '\t' || c == '\n'; }, ' ');
      out += name + "\t" + g_app_info_get_id(app) + "\t" + program(app) + "\n";
    }
    g_object_unref(app);
  }
  g_list_free(all);
  return wide(out);
}
/// "org.gnome.Nautilus.desktop", of a window: by the name its program gives it, as the desktops' own bars do.
static std::string app_of(uint32_t window) {
  std::vector<std::string> names;
  {
    auto &l = x::ask();
    std::lock_guard g(l.lock);
    if (!l.d) return "";
    names = {x::text(l.d, window, "_GTK_APPLICATION_ID"), x::text(l.d, window, "_KDE_NET_WM_DESKTOP_FILE")};
    XClassHint c{};
    if (XGetClassHint(l.d, window, &c)) {
      if (c.res_class) names.push_back(c.res_class), XFree(c.res_class);
      if (c.res_name) names.push_back(c.res_name), XFree(c.res_name);
    }
  }
  for (auto &n : names) {
    if (n.empty()) continue;
    if (n.size() > 8 && n.compare(n.size() - 8, 8, ".desktop") == 0) n.resize(n.size() - 8);
    auto lower = g_ascii_strdown(n.c_str(), -1);
    std::string small = lower;
    g_free(lower);
    for (auto &id : {n, small})
      if (auto app = g_desktop_app_info_new((id + ".desktop").c_str())) {
        g_object_unref(app);
        return id + ".desktop";
      }
  }
  // Others say in their file which name their windows have.
  std::string found;
  auto all = g_app_info_get_all();
  for (auto l = all; l; l = l->next) {
    auto app = (GDesktopAppInfo *)l->data;
    auto said = g_desktop_app_info_get_startup_wm_class(app);
    if (found.empty() && said && g_app_info_get_id((GAppInfo *)app))
      for (auto &n : names) if (!n.empty() && !strcasecmp(n.c_str(), said)) found = g_app_info_get_id((GAppInfo *)app);
    g_object_unref(app);
  }
  g_list_free(all);
  return found;
}
bool hv_window_app(int64_t window, uint16_t *id, int32_t room) { return put(app_of((uint32_t)window), id, room); }
bool hv_app_is(uint32_t pid, int64_t window, const uint16_t *identifier) {
  auto wanted = plain(identifier);
  if (window) return app_of((uint32_t)window) == wanted;
  std::vector<hv_window> all(400);
  int n = hv_windows(all.data(), (int32_t)all.size(), true);
  for (int i = 0; i < n; i++) if (all[(size_t)i].pid == (int32_t)pid && app_of(all[(size_t)i].id) == wanted) return true;
  return false;
}
int64_t hv_app_open(const uint16_t *identifier) {
  auto app = g_desktop_app_info_new(plain(identifier).c_str());
  if (!app) return -1;
  GError *e = nullptr;
  GPid pid = 0;
  // Its words go nowhere, and it lives on without Hover.
  bool ok = g_desktop_app_info_launch_uris_as_manager(app, nullptr, nullptr, (GSpawnFlags)(G_SPAWN_SEARCH_PATH | G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL),
                                                      nullptr, nullptr, [](GDesktopAppInfo *, GPid p, gpointer to) { *(GPid *)to = p; }, &pid, &e);
  if (e) g_error_free(e);
  g_object_unref(app);
  return ok ? pid : -1;
}

int32_t hv_opener(const char *uri, char *out, int32_t room) {
  auto file = g_file_new_for_uri(uri);
  auto scheme = g_uri_parse_scheme(uri);
  GAppInfo *app = nullptr;
  if (scheme && !strcmp(scheme, "file")) app = g_file_query_default_handler(file, nullptr, nullptr);
  else if (scheme) app = g_app_info_get_default_for_uri_scheme(scheme);
  g_free(scheme);
  g_object_unref(file);
  auto path = app ? program(app) : "";
  if (app) g_object_unref(app);
  return x::give(path, out, room);
}
bool hv_open(const char *uri) { return g_app_info_launch_default_for_uri(uri, nullptr, nullptr); }
bool hv_spawn(char *const *arguments) {
  return g_spawn_async(g_get_home_dir(), (char **)arguments, nullptr, (GSpawnFlags)(G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL), nullptr, nullptr, nullptr, nullptr);
}
static GSettings *looks() {
  static GSettings *s = [] {
    auto source = g_settings_schema_source_get_default();
    auto found = source ? g_settings_schema_source_lookup(source, "org.gnome.desktop.interface", TRUE) : nullptr;
    if (!found) return (GSettings *)nullptr;
    bool whole = g_settings_schema_has_key(found, "color-scheme") && g_settings_schema_has_key(found, "enable-animations");
    g_settings_schema_unref(found);
    return whole ? g_settings_new("org.gnome.desktop.interface") : nullptr;
  }();
  return s;
}
bool hv_dark(void) {
  auto s = looks();
  if (!s) return false;
  auto said = g_settings_get_string(s, "color-scheme");
  bool dark = said && !strcmp(said, "prefer-dark");
  g_free(said);
  return dark;
}
bool hv_still(void) {
  auto s = looks();
  return s && !g_settings_get_boolean(s, "enable-animations");
}

hv_object *hv_excel(uint64_t) { return nullptr; }
bool hv_com_enter(void) { return true; }
void hv_com_leave(void) {}
int32_t hv_invoke(hv_object *, const uint16_t *, int32_t, const hv_value *, int32_t, hv_value *, uint16_t **) { return (int32_t)0x80004001; }
void hv_object_free(hv_object *) {}
void hv_value_free(hv_value *) {}

// MARK: what only Windows has

bool hv_signer(const uint16_t *, bool, uint16_t *, int32_t) { return false; }
bool hv_version(const uint16_t *, uint16_t *, int32_t) { return false; }
int64_t hv_freeze(const uint16_t *) { return 0; }
void hv_thaw(int64_t) {}
int32_t hv_menu_pick(void *, uint32_t, int32_t, int32_t, void *, bool) { return 0; }
// A screen reader finds nothing yet in the windows Hover draws itself.
void hv_spoken_open(int64_t, hv_spoken_source) {}
int64_t hv_spoken_answer(int64_t, uint64_t, int64_t) { return 0; }
void hv_spoken_changed(int64_t, bool) {}
void hv_spoken_say(int64_t, const uint16_t *) {}
void hv_spoken_close(int64_t) {}
