// audio.h over PulseAudio, which PipeWire speaks too.
#include "audio.h"

#include <fcntl.h>
#include <glib.h>
#include <pulse/pulseaudio.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

extern char **environ;

namespace {

const char *clean_mic = "hover_microphone", *clean_out = "hover_speaker";

/// One connection for everything, opened when it is first needed and again when the sound server has restarted.
class Server {
 public:
  pa_threaded_mainloop *loop = nullptr;
  pa_context *context = nullptr;

  struct Hold {
    Server &s;
    bool ok;
    explicit Hold(Server &s) : s(s) {
      pa_threaded_mainloop_lock(s.loop);
      ok = s.ready();
    }
    ~Hold() { pa_threaded_mainloop_unlock(s.loop); }
  };
  Server() {
    loop = pa_threaded_mainloop_new();
    pa_threaded_mainloop_start(loop);
  }
  bool ready() {
    if (context && PA_CONTEXT_IS_GOOD(pa_context_get_state(context)) && pa_context_get_state(context) == PA_CONTEXT_READY) return true;
    if (context) {
      pa_context_set_state_callback(context, nullptr, nullptr);
      pa_context_disconnect(context);
      pa_context_unref(context);
    }
    context = pa_context_new(pa_threaded_mainloop_get_api(loop), "Hover");
    pa_context_set_state_callback(context, [](pa_context *, void *p) { pa_threaded_mainloop_signal(((Server *)p)->loop, 0); }, this);
    if (pa_context_connect(context, nullptr, PA_CONTEXT_NOFLAGS, nullptr) < 0) return false;
    for (;;) {
      auto s = pa_context_get_state(context);
      if (s == PA_CONTEXT_READY) return true;
      if (!PA_CONTEXT_IS_GOOD(s)) return false;
      pa_threaded_mainloop_wait(loop);
    }
  }
  void wait(pa_operation *o) {
    if (!o) return;
    while (pa_operation_get_state(o) == PA_OPERATION_RUNNING) pa_threaded_mainloop_wait(loop);
    pa_operation_unref(o);
  }
  bool wait(pa_stream *s) {
    for (;;) {
      auto t = pa_stream_get_state(s);
      if (t == PA_STREAM_READY) return true;
      if (!PA_STREAM_IS_GOOD(t)) return false;
      pa_threaded_mainloop_wait(loop);
    }
  }
  /// The names of the devices the user chose.
  struct Chosen {
    Server *s;
    std::string source, sink;
  };
  Chosen chosen() {
    Chosen c{this, "", ""};
    wait(pa_context_get_server_info(context, [](pa_context *, const pa_server_info *i, void *p) {
      auto c = (Chosen *)p;
      if (i) c->source = i->default_source_name ? i->default_source_name : "", c->sink = i->default_sink_name ? i->default_sink_name : "";
      pa_threaded_mainloop_signal(c->s->loop, 0);
    }, &c));
    // What a sound card plays is no microphone.
    if (c.source.size() > 8 && c.source.rfind(".monitor") == c.source.size() - 8) c.source.clear();
    return c;
  }
};
Server &server() {
  static auto *s = new Server;
  return *s;
}

}  // namespace

// MARK: the microphone

struct hv_mic {
  hv_mic_heard heard;
  void *context;
  pa_stream *stream = nullptr;
  uint32_t module = PA_INVALID_INDEX;
  // Told on a thread of its own: the listener may use the sound server from another one meanwhile.
  std::thread teller;
  std::mutex lock;
  std::condition_variable more;
  std::vector<float> waiting;
  bool gone = false, closing = false;

  void tell() {
    std::vector<float> now;
    for (;;) {
      {
        std::unique_lock l(lock);
        more.wait(l, [this] { return closing || gone || !waiting.empty(); });
        if (closing) return;
        now.swap(waiting);
        if (now.empty()) break;
      }
      heard(context, now.data(), (int32_t)now.size());
      now.clear();
    }
    heard(context, nullptr, 0);
  }
};

static void unload(Server &s, uint32_t module) {
  if (module != PA_INVALID_INDEX) s.wait(pa_context_unload_module(s.context, module, [](pa_context *, int, void *p) { pa_threaded_mainloop_signal(((Server *)p)->loop, 0); }, &s));
}

hv_mic *hv_mic_open(bool echo, hv_mic_heard heard, void *context, int32_t *status) {
  auto &s = server();
  Server::Hold hold(s);
  *status = HV_MIC_FAILED;
  if (!hold.ok) return nullptr;
  auto chosen = s.chosen();
  if (chosen.source.empty()) return *status = HV_MIC_NONE, nullptr;
  auto m = new hv_mic{heard, context};
  std::string from = chosen.source;
  if (echo && from.find("echo-cancel") == std::string::npos) {
    // The sound server takes out of it what Hover plays, on a pair of devices made for that and gone with it.
    std::string arguments = std::string("source_name=") + clean_mic + " sink_name=" + clean_out + " source_master=" + chosen.source + " aec_method=webrtc" +
                            (chosen.sink.empty() ? "" : " sink_master=" + chosen.sink) + " source_properties=device.description=Hover sink_properties=device.description=Hover";
    struct Made {
      Server *s;
      uint32_t index;
    } made{&s, PA_INVALID_INDEX};
    s.wait(pa_context_load_module(s.context, "module-echo-cancel", arguments.c_str(), [](pa_context *, uint32_t i, void *p) {
      ((Made *)p)->index = i;
      pa_threaded_mainloop_signal(((Made *)p)->s->loop, 0);
    }, &made));
    if (made.index == PA_INVALID_INDEX) {
      delete m;
      return *status = HV_MIC_NO_ECHO, nullptr;
    }
    m->module = made.index;
    from = clean_mic;
  }
  pa_sample_spec spec{PA_SAMPLE_FLOAT32LE, HV_MIC_RATE, 1};
  m->stream = pa_stream_new(s.context, "Voice", &spec, nullptr);
  pa_stream_set_state_callback(m->stream, [](pa_stream *t, void *p) {
    pa_threaded_mainloop_signal(server().loop, 0);
    if (!PA_STREAM_IS_GOOD(pa_stream_get_state(t))) {
      auto m = (hv_mic *)p;
      std::lock_guard l(m->lock);
      m->gone = true;
      m->more.notify_one();
    }
  }, m);
  pa_stream_set_read_callback(m->stream, [](pa_stream *t, size_t, void *p) {
    auto m = (hv_mic *)p;
    const void *data;
    size_t n;
    while (pa_stream_readable_size(t) > 0 && pa_stream_peek(t, &data, &n) == 0 && n) {
      {
        std::lock_guard l(m->lock);
        // A hole in the recording is silence.
        if (data) m->waiting.insert(m->waiting.end(), (const float *)data, (const float *)data + n / 4);
        else m->waiting.resize(m->waiting.size() + n / 4);
      }
      m->more.notify_one();
      pa_stream_drop(t);
    }
  }, m);
  pa_buffer_attr buffer{(uint32_t)-1, (uint32_t)-1, (uint32_t)-1, (uint32_t)-1, (uint32_t)(HV_MIC_RATE / 50 * 4)};
  bool open = pa_stream_connect_record(m->stream, from.c_str(), &buffer, (pa_stream_flags_t)(PA_STREAM_ADJUST_LATENCY | PA_STREAM_DONT_MOVE)) == 0 && s.wait(m->stream);
  if (!open) {
    *status = pa_context_errno(s.context) == PA_ERR_ACCESS ? HV_MIC_DENIED : HV_MIC_FAILED;
    pa_stream_unref(m->stream);
    unload(s, m->module);
    delete m;
    return nullptr;
  }
  m->teller = std::thread([m] { m->tell(); });
  *status = HV_MIC_OK;
  return m;
}
void hv_mic_close(hv_mic *m) {
  {
    std::lock_guard l(m->lock);
    m->closing = true;
  }
  m->more.notify_one();
  m->teller.join();
  auto &s = server();
  pa_threaded_mainloop_lock(s.loop);
  pa_stream_set_state_callback(m->stream, nullptr, nullptr);
  pa_stream_set_read_callback(m->stream, nullptr, nullptr);
  pa_stream_disconnect(m->stream);
  pa_stream_unref(m->stream);
  if (s.context && pa_context_get_state(s.context) == PA_CONTEXT_READY) unload(s, m->module);
  pa_threaded_mainloop_unlock(s.loop);
  delete m;
}
int32_t hv_mic_id(uint16_t *out, int32_t capacity) {
  auto &s = server();
  Server::Hold hold(s);
  if (!hold.ok) return 0;
  auto name = s.chosen().source;
  int32_t n = std::min<int32_t>((int32_t)name.size(), capacity);
  for (int32_t i = 0; i < n; i++) out[i] = (unsigned char)name[(size_t)i];
  return n;
}
bool hv_privacy_allows(const char *) { return true; }

// MARK: what Hover says

struct hv_player {
  hv_player_done done;
  void *context;
  pa_stream *stream = nullptr;
  std::deque<std::vector<float>> queue;
  size_t at = 0;
  int64_t written = 0;
  /// Where each piece ends, in bytes.
  std::deque<int64_t> ends;
  pa_time_event *clock = nullptr;

  std::thread teller;
  std::mutex lock;
  std::condition_variable more;
  int finished = 0;
  bool closing = false;

  void feed(size_t room) {
    while (room >= 4 && !queue.empty()) {
      auto &piece = queue.front();
      size_t n = std::min(room / 4, piece.size() - at);
      if (n && pa_stream_write(stream, piece.data() + at, n * 4, nullptr, 0, PA_SEEK_RELATIVE) < 0) return;
      at += n, written += (int64_t)n * 4, room -= n * 4;
      if (at < piece.size()) return;
      ends.push_back(written);
      queue.pop_front();
      at = 0;
    }
  }
  void check(bool dry) {
    pa_usec_t late = 0;
    int minus = 0;
    if (!dry && pa_stream_get_latency(stream, &late, &minus) < 0) return;
    int64_t heard = written - (dry || minus ? 0 : (int64_t)pa_usec_to_bytes(late, pa_stream_get_sample_spec(stream)));
    int n = 0;
    while (!ends.empty() && ends.front() <= heard) ends.pop_front(), n++;
    if (!n) return;
    std::lock_guard l(lock);
    finished += n;
    more.notify_one();
  }
  void tick() {
    timeval t;
    pa_gettimeofday(&t);
    pa_timeval_add(&t, 20000);
    auto api = pa_threaded_mainloop_get_api(server().loop);
    if (clock) return api->time_restart(clock, &t);
    clock = api->time_new(api, &t, [](pa_mainloop_api *, pa_time_event *, const timeval *, void *p) {
      auto me = (hv_player *)p;
      if (!me->ends.empty()) me->check(false);
      if (!me->ends.empty() || !me->queue.empty()) me->tick();
    }, this);
  }
};
hv_player *hv_player_open(int32_t rate, hv_player_done done, void *context) {
  auto &s = server();
  Server::Hold hold(s);
  if (!hold.ok) return nullptr;
  auto p = new hv_player{done, context};
  pa_sample_spec spec{PA_SAMPLE_FLOAT32LE, (uint32_t)rate, 1};
  // Through the speaker whose sound is taken out of the microphone, when there is one.
  struct Found {
    Server *s;
    bool is;
  } found{&s, false};
  s.wait(pa_context_get_sink_info_by_name(s.context, clean_out, [](pa_context *, const pa_sink_info *i, int, void *p) {
    if (i) ((Found *)p)->is = true;
    pa_threaded_mainloop_signal(((Found *)p)->s->loop, 0);
  }, &found));
  p->stream = pa_stream_new(s.context, "Voice", &spec, nullptr);
  pa_stream_set_state_callback(p->stream, [](pa_stream *, void *) { pa_threaded_mainloop_signal(server().loop, 0); }, nullptr);
  pa_stream_set_write_callback(p->stream, [](pa_stream *, size_t room, void *me) { ((hv_player *)me)->feed(room); }, p);
  pa_stream_set_underflow_callback(p->stream, [](pa_stream *, void *me) { ((hv_player *)me)->check(true); }, p);
  pa_buffer_attr buffer{(uint32_t)-1, (uint32_t)(rate / 10 * 4), 4, (uint32_t)-1, (uint32_t)-1};
  auto flags = (pa_stream_flags_t)(PA_STREAM_ADJUST_LATENCY | PA_STREAM_AUTO_TIMING_UPDATE | PA_STREAM_INTERPOLATE_TIMING);
  if (pa_stream_connect_playback(p->stream, found.is ? clean_out : nullptr, &buffer, flags, nullptr, nullptr) < 0 || !s.wait(p->stream)) {
    pa_stream_unref(p->stream);
    delete p;
    return nullptr;
  }
  p->teller = std::thread([p] {
    std::unique_lock l(p->lock);
    for (;;) {
      p->more.wait(l, [p] { return p->closing || p->finished > 0; });
      if (p->closing) return;
      p->finished--;
      l.unlock();
      p->done(p->context);
      l.lock();
    }
  });
  return p;
}
bool hv_player_play(hv_player *p, const float *samples, int32_t count) {
  auto &s = server();
  pa_threaded_mainloop_lock(s.loop);
  bool ok = PA_STREAM_IS_GOOD(pa_stream_get_state(p->stream));
  if (ok) {
    p->queue.emplace_back(samples, samples + count);
    size_t room = pa_stream_writable_size(p->stream);
    if (room != (size_t)-1) p->feed(room);
    p->tick();
  }
  pa_threaded_mainloop_unlock(s.loop);
  return ok;
}
void hv_player_flush(hv_player *p) {
  auto &s = server();
  pa_threaded_mainloop_lock(s.loop);
  p->queue.clear(), p->ends.clear(), p->at = 0;
  if (PA_STREAM_IS_GOOD(pa_stream_get_state(p->stream)))
    if (auto o = pa_stream_flush(p->stream, nullptr, nullptr)) pa_operation_unref(o);
  {
    std::lock_guard l(p->lock);
    p->finished = 0;
  }
  pa_threaded_mainloop_unlock(s.loop);
}
void hv_player_close(hv_player *p) {
  auto &s = server();
  {
    std::lock_guard l(p->lock);
    p->closing = true;
  }
  p->more.notify_one();
  p->teller.join();
  pa_threaded_mainloop_lock(s.loop);
  if (p->clock) pa_threaded_mainloop_get_api(s.loop)->time_free(p->clock);
  pa_stream_set_state_callback(p->stream, nullptr, nullptr);
  pa_stream_set_write_callback(p->stream, nullptr, nullptr);
  pa_stream_set_underflow_callback(p->stream, nullptr, nullptr);
  pa_stream_disconnect(p->stream);
  pa_stream_unref(p->stream);
  pa_threaded_mainloop_unlock(s.loop);
  delete p;
}

// MARK: the volume

namespace {
struct Level {
  Server *s;
  bool found = false, muted = false;
  float level = 0;
  pa_cvolume all{};
  std::string name;
};
bool level(Server &s, Level &v) {
  v.s = &s;
  v.name = s.chosen().sink;
  if (v.name.empty()) return false;
  s.wait(pa_context_get_sink_info_by_name(s.context, v.name.c_str(), [](pa_context *, const pa_sink_info *i, int, void *p) {
    auto v = (Level *)p;
    if (i) v->found = true, v->muted = i->mute, v->all = i->volume, v->level = (float)pa_cvolume_max(&i->volume) / PA_VOLUME_NORM;
    pa_threaded_mainloop_signal(v->s->loop, 0);
  }, &v));
  return v.found;
}
struct Done {
  Server *s;
  bool ok;
};
void agreed(pa_context *, int ok, void *p) {
  ((Done *)p)->ok = ok;
  pa_threaded_mainloop_signal(((Done *)p)->s->loop, 0);
}
}  // namespace
float hv_volume(void) {
  auto &s = server();
  Server::Hold hold(s);
  Level v;
  return hold.ok && level(s, v) ? std::min(1.0f, v.level) : -1;
}
bool hv_set_volume(float to) {
  auto &s = server();
  Server::Hold hold(s);
  Level v;
  if (!hold.ok || !level(s, v)) return false;
  pa_cvolume_scale(&v.all, (pa_volume_t)std::lround(std::clamp(to, 0.0f, 1.0f) * PA_VOLUME_NORM));
  Done d{&s, false};
  s.wait(pa_context_set_sink_volume_by_name(s.context, v.name.c_str(), &v.all, agreed, &d));
  return d.ok;
}
int32_t hv_muted(void) {
  auto &s = server();
  Server::Hold hold(s);
  Level v;
  return hold.ok && level(s, v) ? v.muted : -1;
}
bool hv_set_muted(bool on) {
  auto &s = server();
  Server::Hold hold(s);
  Level v;
  if (!hold.ok || !level(s, v)) return false;
  Done d{&s, false};
  s.wait(pa_context_set_sink_mute_by_name(s.context, v.name.c_str(), on, agreed, &d));
  return d.ok;
}

// MARK: the system's voice

/// Speech Dispatcher, the voice of Linux' screen readers, by its own command.
struct hv_voice {
  hv_voice_done done;
  void *context;
  struct Line {
    uint32_t id;
    std::string text, language;
    int rate;
  };
  std::mutex lock;
  std::condition_variable more;
  std::deque<Line> queue;
  pid_t now = 0;
  bool stopped = false, closing = false;
  std::thread thread;

  void run() {
    std::unique_lock l(lock);
    for (;;) {
      more.wait(l, [this] { return closing || !queue.empty(); });
      if (closing && queue.empty()) return;
      auto line = queue.front();
      queue.pop_front();
      stopped = closing;
      int code = -1;
      if (!stopped) {
        auto rate = std::to_string(line.rate * 10), language = line.language.substr(0, 2);
        std::vector<const char *> a{"spd-say", "-w", "-r", rate.c_str()};
        if (!language.empty()) a.push_back("-l"), a.push_back(language.c_str());
        a.push_back("--"), a.push_back(line.text.c_str()), a.push_back(nullptr);
        if (posix_spawnp(&now, "spd-say", nullptr, nullptr, (char *const *)a.data(), environ)) now = 0;
        if (now) {
          pid_t pid = now;
          l.unlock();
          siginfo_t i;
          while (waitid(P_PID, (id_t)pid, &i, WEXITED | WNOWAIT) < 0 && errno == EINTR) {}
          l.lock();
          now = 0;
          waitpid(pid, &code, 0);
        }
      }
      bool whole = code == 0 && !stopped;
      l.unlock();
      done(context, line.id, whole);
      l.lock();
    }
  }
  void hush() {
    if (!now) return;
    stopped = true;
    kill(now, SIGTERM);
    // The words already given are another program's to forget.
    pid_t p;
    const char *a[] = {"spd-say", "-C", nullptr};
    if (!posix_spawnp(&p, "spd-say", nullptr, nullptr, (char *const *)a, environ)) std::thread([p] { waitpid(p, nullptr, 0); }).detach();
  }
};
hv_voice *hv_voice_open(hv_voice_done done, void *context) {
  auto v = new hv_voice{done, context};
  v->thread = std::thread([v] { v->run(); });
  return v;
}
void hv_voice_say(hv_voice *v, uint32_t id, const uint16_t *text, const char *language, int32_t rate) {
  auto plain = g_utf16_to_utf8(text, -1, nullptr, nullptr, nullptr);
  {
    std::lock_guard l(v->lock);
    v->queue.push_back({id, plain ? plain : "", language ? language : "", std::clamp(rate, -10, 10)});
  }
  g_free(plain);
  v->more.notify_one();
}
void hv_voice_stop(hv_voice *v) {
  std::deque<hv_voice::Line> dropped;
  {
    std::lock_guard l(v->lock);
    dropped.swap(v->queue);
    v->hush();
  }
  for (auto &d : dropped) v->done(v->context, d.id, false);
}
void hv_voice_close(hv_voice *v) {
  hv_voice_stop(v);
  {
    std::lock_guard l(v->lock);
    v->closing = true;
  }
  v->more.notify_one();
  v->thread.join();
  delete v;
}
