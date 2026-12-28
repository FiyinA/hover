// The clipboard, on a connection and a thread of its own: another program can ask for what Hover has copied at any time. And the camera.
#include "desk.h"
#include "x.h"

#include <X11/extensions/Xfixes.h>
#include <fcntl.h>
#include <glib.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <map>
#include <thread>

#include "image.h"

namespace {

using Clock = std::chrono::steady_clock;
using Bytes = std::vector<uint8_t>;

/// The names shared with Windows, and those of X11.
std::string target_of(const std::string &format) {
  if (format == "#13") return "UTF8_STRING";
  if (format == "#15") return "text/uri-list";
  if (format == "#6") return "image/tiff";
  if (format == "HTML Format") return "text/html";
  if (format == "PNG") return "image/png";
  if (format == "ExcludeClipboardContentFromMonitorProcessing") return "x-kde-passwordManagerHint";
  return format;
}
std::string format_of(const std::string &target) {
  if (target == "UTF8_STRING" || target == "text/plain;charset=utf-8") return "#13";
  if (target == "text/uri-list") return "#15";
  if (target == "image/tiff") return "#6";
  if (target == "text/html") return "HTML Format";
  if (target == "image/png") return "PNG";
  if (target == "x-kde-passwordManagerHint") return "ExcludeClipboardContentFromMonitorProcessing";
  // Made from the others, or questions to the owner.
  for (auto s : {"TARGETS", "TIMESTAMP", "MULTIPLE", "SAVE_TARGETS", "DELETE", "STRING", "TEXT", "COMPOUND_TEXT", "text/plain"}) if (target == s) return "";
  return target;
}
Bytes utf8(const uint8_t *data, int32_t count) {
  std::vector<uint16_t> units((size_t)count / 2 + 1);
  memcpy(units.data(), data, (size_t)count / 2 * 2);
  auto made = g_utf16_to_utf8(units.data(), -1, nullptr, nullptr, nullptr);
  std::string s = made ? made : "";
  g_free(made);
  // Lines end in one sign here.
  for (size_t at; (at = s.find("\r\n")) != std::string::npos;) s.erase(at, 1);
  return {s.begin(), s.end()};
}
Bytes utf16(const Bytes &in) {
  auto valid = g_utf8_make_valid((const char *)in.data(), (gssize)in.size());
  glong n = 0;
  auto made = g_utf8_to_utf16(valid, -1, nullptr, &n, nullptr);
  Bytes out((size_t)(n + 1) * 2);
  if (made) memcpy(out.data(), made, (size_t)n * 2);
  g_free(made), g_free(valid);
  return out;
}
/// Windows puts the places of its parts before a page: here it is the page alone.
Bytes page(const uint8_t *data, int32_t count) {
  std::string s((const char *)data, (size_t)count);
  auto place = [&](const char *name) {
    auto at = s.substr(0, 400).find(name);
    return at == std::string::npos ? -1L : atol(s.c_str() + at + strlen(name));
  };
  long from = place("StartHTML:"), to = place("EndHTML:");
  if (s.rfind("Version:", 0) == 0 && from >= 0 && to > from && to <= count) s = s.substr((size_t)from, (size_t)(to - from));
  while (!s.empty() && !s.back()) s.pop_back();
  return {s.begin(), s.end()};
}

class Clipboard {
  Display *d = nullptr;
  Window w = 0;
  Atom clipboard, targets, incr, property;
  int fixes = -1;
  int wake[2];
  std::mutex lock;
  std::condition_variable answered;

  // What Hover has copied.
  std::map<std::string, Bytes> mine;
  bool own = false;
  /// Large pieces go in parts, one each time the other program has taken the last.
  struct Sending {
    Window to;
    Atom property, type;
    Bytes data;
    size_t at;
    Clock::time_point since;
  };
  std::vector<Sending> sending;

  // The question under way.
  bool asking = false, ready = false, parts = false;
  Bytes got;
  Atom kind = None;
  int32_t format = 8;

  Atom atom(const char *s) { return x::atom(d, s); }
  size_t most() { return std::min<size_t>((size_t)XMaxRequestSize(d) * 4 - 1024, 1 << 18); }

  void serve(XSelectionRequestEvent &r) {
    XSelectionEvent e{};
    e.type = SelectionNotify, e.requestor = r.requestor, e.selection = r.selection, e.target = r.target, e.time = r.time;
    Atom to = r.property ? r.property : r.target;
    if (own && r.selection == clipboard) {
      if (r.target == targets) {
        std::vector<Atom> all{targets};
        for (auto &m : mine) all.push_back(atom(m.first.c_str()));
        if (mine.count("UTF8_STRING")) for (auto s : {"text/plain;charset=utf-8", "text/plain", "STRING", "TEXT"}) all.push_back(atom(s));
        XChangeProperty(d, r.requestor, to, XA_ATOM, 32, PropModeReplace, (unsigned char *)all.data(), (int)all.size());
        e.property = to;
      } else {
        char *name = XGetAtomName(d, r.target);
        std::string key = name ? name : "";
        if (name) XFree(name);
        if (key == "text/plain;charset=utf-8" || key == "text/plain" || key == "STRING" || key == "TEXT") key = "UTF8_STRING";
        auto it = mine.find(key);
        if (it != mine.end()) {
          Atom type = key == "UTF8_STRING" && r.target != atom("STRING") && r.target != atom("TEXT") ? r.target : key == "UTF8_STRING" ? atom("UTF8_STRING") : r.target;
          if (it->second.size() > most()) {
            long size = (long)it->second.size();
            XSelectInput(d, r.requestor, PropertyChangeMask);
            XChangeProperty(d, r.requestor, to, incr, 32, PropModeReplace, (unsigned char *)&size, 1);
            sending.push_back({r.requestor, to, type, it->second, 0, Clock::now()});
          } else {
            XChangeProperty(d, r.requestor, to, type, 8, PropModeReplace, it->second.data(), (int)it->second.size());
          }
          e.property = to;
        }
      }
    }
    XSendEvent(d, r.requestor, False, 0, (XEvent *)&e);
  }
  bool read_property() {
    Atom type;
    int f;
    unsigned long n = 0, left = 0;
    unsigned char *data = nullptr;
    if (XGetWindowProperty(d, w, property, 0, 0x1FFFFFFF, True, AnyPropertyType, &type, &f, &n, &left, &data) != Success) return false;
    size_t size = n * (f == 32 ? sizeof(long) : (size_t)f / 8);
    if (type == incr) {
      parts = true;
    } else {
      if (data && got.size() + size < (256u << 20)) got.insert(got.end(), data, data + size);
      kind = type, format = f;
    }
    if (data) XFree(data);
    return size > 0;
  }
  void finish() {
    ready = true, asking = false;
    answered.notify_all();
  }
  void take(XEvent &e) {
    if (e.type == fixes + XFixesSelectionNotify) {
      auto &n = (XFixesSelectionNotifyEvent &)e;
      if (n.owner != w) own = false, mine.clear();
      count++;
      return;
    }
    switch (e.type) {
      case SelectionRequest: serve(e.xselectionrequest); break;
      case SelectionClear: own = false, mine.clear(); break;
      case SelectionNotify:
        if (!asking || e.xselection.requestor != w) break;
        if (e.xselection.property == None) {
          kind = None;
          finish();
        } else {
          read_property();
          if (!parts) finish();
        }
        break;
      case PropertyNotify:
        if (e.xproperty.window == w) {
          if (asking && parts && e.xproperty.atom == property && e.xproperty.state == PropertyNewValue && !read_property()) finish();
        } else if (e.xproperty.state == PropertyDelete) {
          for (auto s = sending.begin(); s != sending.end(); ++s) {
            if (s->to != e.xproperty.window || s->property != e.xproperty.atom) continue;
            size_t n = std::min(most(), s->data.size() - s->at);
            XChangeProperty(d, s->to, s->property, s->type, 8, PropModeReplace, s->data.data() + s->at, (int)n);
            s->at += n, s->since = Clock::now();
            if (!n) sending.erase(s);
            break;
          }
        }
        break;
    }
  }
  void run() {
    for (;;) {
      {
        std::lock_guard g(lock);
        while (XPending(d)) {
          XEvent e;
          XNextEvent(d, &e);
          take(e);
        }
        sending.erase(std::remove_if(sending.begin(), sending.end(), [](auto &s) { return Clock::now() - s.since > std::chrono::seconds(20); }), sending.end());
        XFlush(d);
      }
      pollfd p[2] = {{ConnectionNumber(d), POLLIN, 0}, {wake[0], POLLIN, 0}};
      poll(p, 2, 5000);
      char drop[64];
      while (read(wake[0], drop, sizeof drop) > 0) {}
    }
  }
  void poke() {
    char c = 0;
    (void)!write(wake[1], &c, 1);
  }

 public:
  std::atomic<uint32_t> count{1};
  std::mutex one;  // question at a time

  Clipboard() {
    x::ask();
    d = XOpenDisplay(nullptr);
    if (!d || pipe2(wake, O_NONBLOCK | O_CLOEXEC)) {
      d = nullptr;
      return;
    }
    w = XCreateSimpleWindow(d, DefaultRootWindow(d), -10, -10, 1, 1, 0, 0, 0);
    XSelectInput(d, w, PropertyChangeMask);
    clipboard = atom("CLIPBOARD"), targets = atom("TARGETS"), incr = atom("INCR"), property = atom("HOVER_CLIPBOARD");
    int error;
    if (XFixesQueryExtension(d, &fixes, &error)) XFixesSelectSelectionInput(d, DefaultRootWindow(d), clipboard, XFixesSetSelectionOwnerNotifyMask);
    else fixes = 1 << 20;
    XFlush(d);
    std::thread([this] { run(); }).detach();
  }
  bool clear() {
    std::lock_guard g(lock);
    if (!d) return false;
    mine.clear();
    XSetSelectionOwner(d, clipboard, w, CurrentTime);
    own = XGetSelectionOwner(d, clipboard) == w;
    XFlush(d);
    count++;
    poke();
    return own;
  }
  bool put(const std::string &target, Bytes data) {
    std::lock_guard g(lock);
    if (!d || !own) return false;
    mine[target] = std::move(data);
    return true;
  }
  bool get(const std::string &target, Bytes &out, Atom *type = nullptr) {
    std::lock_guard alone(one);
    std::unique_lock g(lock);
    if (!d) return false;
    if (own && target != "TARGETS") {
      auto it = mine.find(target);
      if (it == mine.end()) return false;
      return out = it->second, true;
    }
    got.clear();
    asking = true, ready = parts = false;
    XDeleteProperty(d, w, property);
    XConvertSelection(d, clipboard, atom(target.c_str()), property, w, CurrentTime);
    XFlush(d);
    poke();
    // A program that hangs keeps its copy to itself.
    if (!answered.wait_for(g, std::chrono::milliseconds(2500), [this] { return ready; })) return asking = false;
    if (kind == None) return false;
    out = std::move(got);
    if (type) *type = kind;
    return true;
  }
  std::vector<std::string> formats() {
    Bytes raw;
    std::vector<std::string> out;
    if (!get("TARGETS", raw)) return out;
    std::lock_guard g(lock);
    for (size_t i = 0; i + sizeof(long) <= raw.size(); i += sizeof(long)) {
      long a;
      memcpy(&a, raw.data() + i, sizeof a);
      char *name = a ? XGetAtomName(d, (Atom)a) : nullptr;
      if (!name) continue;
      auto f = format_of(name);
      XFree(name);
      if (!f.empty() && f.find('\n') == std::string::npos && std::find(out.begin(), out.end(), f) == out.end()) out.push_back(f);
    }
    return out;
  }
  bool there() { return d != nullptr; }
};
Clipboard &board() {
  static auto *c = new Clipboard;
  return *c;
}

}  // namespace

uint32_t hv_clip_count(void) { return board().count; }
bool hv_clip_clear(void) { return board().clear(); }
bool hv_clip_put(const char *format, const uint8_t *data, int32_t count) {
  std::string f = format;
  // Windows' own picture: programs here take the PNG.
  if (f == "#8") return true;
  if (f == "#13") return board().put("UTF8_STRING", utf8(data, count));
  if (f == "HTML Format") return board().put("text/html", page(data, count));
  if (f == "ExcludeClipboardContentFromMonitorProcessing") return board().put("x-kde-passwordManagerHint", {'s', 'e', 'c', 'r', 'e', 't'});
  return board().put(target_of(f), {data, data + count});
}
bool hv_clip_get(const char *format, uint8_t **data, int32_t *count) {
  *data = nullptr, *count = 0;
  Bytes out;
  std::string f = format;
  bool ok = board().get(target_of(f), out);
  if (!ok && f == "#13") ok = board().get("text/plain;charset=utf-8", out);
  if (!ok) return false;
  if (f == "#13") out = utf16(out);
  // Firefox gives its pages in UTF-16.
  if (f == "HTML Format" && out.size() > 2 && out[0] == 0xFF && out[1] == 0xFE) {
    out.erase(out.begin(), out.begin() + 2);
    out = utf8(out.data(), (int32_t)out.size());
  }
  *data = (uint8_t *)malloc(out.size() + 1);
  if (!*data) return false;
  memcpy(*data, out.data(), out.size());
  (*data)[out.size()] = 0;
  *count = (int32_t)out.size();
  return true;
}
bool hv_clip_formats(char **names, int32_t *count) {
  if (!board().there()) return false;
  std::string all;
  auto list = board().formats();
  for (auto &f : list) all += f + "\n";
  *names = strdup(all.c_str());
  *count = (int32_t)list.size();
  return true;
}

// MARK: camera

static int ask_device(int f, unsigned long what, void *with) {
  int r;
  do r = ioctl(f, what, with); while (r < 0 && errno == EINTR);
  return r;
}
int32_t hv_camera(double settle, uint8_t **pixels, int32_t *width, int32_t *height) {
  *pixels = nullptr;
  int f = -1, result = 2;
  for (int i = 0; i < 16 && f < 0; i++) {
    auto path = "/dev/video" + std::to_string(i);
    int g = open(path.c_str(), O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (g < 0) {
      if (errno == EACCES) result = 1;
      continue;
    }
    v4l2_capability c{};
    if (!ask_device(g, VIDIOC_QUERYCAP, &c) && (c.device_caps & V4L2_CAP_VIDEO_CAPTURE) && (c.device_caps & V4L2_CAP_STREAMING)) f = g;
    else close(g);
  }
  if (f < 0) return result;
  result = 3;
  v4l2_format format{};
  format.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
  for (uint32_t kind : {V4L2_PIX_FMT_MJPEG, V4L2_PIX_FMT_YUYV}) {
    format.fmt.pix.width = 1920, format.fmt.pix.height = 1080, format.fmt.pix.pixelformat = kind, format.fmt.pix.field = V4L2_FIELD_ANY;
    if (!ask_device(f, VIDIOC_S_FMT, &format) && format.fmt.pix.pixelformat == kind) break;
  }
  bool jpeg = format.fmt.pix.pixelformat == V4L2_PIX_FMT_MJPEG;
  int w = (int)format.fmt.pix.width, h = (int)format.fmt.pix.height, row = (int)format.fmt.pix.bytesperline;
  v4l2_requestbuffers want{};
  want.count = 4, want.type = V4L2_BUF_TYPE_VIDEO_CAPTURE, want.memory = V4L2_MEMORY_MMAP;
  struct Map {
    void *at;
    size_t size;
  };
  std::vector<Map> maps;
  bool ok = (jpeg || format.fmt.pix.pixelformat == V4L2_PIX_FMT_YUYV) && !ask_device(f, VIDIOC_REQBUFS, &want);
  for (uint32_t i = 0; ok && i < want.count; i++) {
    v4l2_buffer b{};
    b.type = want.type, b.memory = want.memory, b.index = i;
    ok = !ask_device(f, VIDIOC_QUERYBUF, &b);
    void *at = ok ? mmap(nullptr, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, f, b.m.offset) : MAP_FAILED;
    if (at == MAP_FAILED) ok = false;
    else maps.push_back({at, b.length}), ok = !ask_device(f, VIDIOC_QBUF, &b);
  }
  int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
  if (ok && !ask_device(f, VIDIOC_STREAMON, &type)) {
    auto start = Clock::now();
    auto since = [&] { return std::chrono::duration<double>(Clock::now() - start).count(); };
    while (!*pixels && since() < settle + 4) {
      pollfd p{f, POLLIN, 0};
      if (poll(&p, 1, 500) <= 0) continue;
      v4l2_buffer b{};
      b.type = want.type, b.memory = want.memory;
      if (ask_device(f, VIDIOC_DQBUF, &b)) {
        if (errno == EAGAIN) continue;
        break;
      }
      auto from = (const uint8_t *)maps[b.index].at;
      if (since() >= settle && b.bytesused && !(b.flags & V4L2_BUF_FLAG_ERROR)) {
        if (jpeg) {
          hv_image_decode(from, (int32_t)b.bytesused, 0, pixels, width, height);
        } else if (b.bytesused >= (uint32_t)row * (uint32_t)h && (*pixels = (uint8_t *)malloc((size_t)w * h * 4))) {
          auto byte = [](int v) { return (uint8_t)std::clamp(v >> 8, 0, 255); };
          for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) {
              auto s = from + (size_t)y * row + (x & ~1) * 2;
              int c = 298 * (s[(x & 1) * 2] - 16) + 128, u = s[1] - 128, v = s[3] - 128;
              auto o = *pixels + ((size_t)y * w + x) * 4;
              o[0] = byte(c + 516 * u), o[1] = byte(c - 100 * u - 208 * v), o[2] = byte(c + 409 * v), o[3] = 255;
            }
          *width = w, *height = h;
        }
      }
      ask_device(f, VIDIOC_QBUF, &b);
    }
    ask_device(f, VIDIOC_STREAMOFF, &type);
  }
  for (auto &m : maps) munmap(m.at, m.size);
  close(f);
  return *pixels ? 0 : result;
}
