// http.h with libcurl. One thread moves the bytes of every exchange; what they bring is told on others, one at a time for each exchange,
// so that a slow listener holds back nobody else. WebSockets have a thread each.
#include "http.h"

#include <arpa/inet.h>
#include <curl/curl.h>
#include <fcntl.h>
#include <glib.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <openssl/sha.h>
#include <poll.h>
#include <strings.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

std::string utf8(const hv_wide *s) {
  std::string out;
  if (!s) return out;
  if (gchar *made = g_utf16_to_utf8(s, -1, nullptr, nullptr, nullptr)) {
    out = made;
    g_free(made);
  }
  return out;
}
std::vector<hv_wide> wide(const std::string &s) {
  // A header is bytes: those that are no UTF-8 are read as Latin letters.
  std::string safe = s;
  if (!g_utf8_validate(s.data(), (gssize)s.size(), nullptr)) {
    if (gchar *made = g_convert(s.data(), (gssize)s.size(), "UTF-8", "ISO-8859-1", nullptr, nullptr, nullptr)) {
      safe = made;
      g_free(made);
    }
  }
  glong n = 0;
  gunichar2 *made = g_utf8_to_utf16(safe.data(), (glong)safe.size(), nullptr, &n, nullptr);
  std::vector<hv_wide> out(made, made + n);
  out.push_back(0);
  g_free(made);
  return out;
}

/// Threads to tell on: as many as are busy, gone after a while without work.
class Tellers {
  std::mutex lock;
  std::condition_variable more;
  std::deque<std::function<void()>> todo;
  int idle = 0;

 public:
  void run(std::function<void()> work) {
    std::unique_lock l(lock);
    todo.push_back(std::move(work));
    if (idle >= (int)todo.size()) return more.notify_one();
    std::thread([this] {
      std::unique_lock l(lock);
      for (;;) {
        idle++;
        bool any = more.wait_for(l, std::chrono::seconds(20), [this] { return !todo.empty(); });
        idle--;
        if (!any) return;
        auto work = std::move(todo.front());
        todo.pop_front();
        l.unlock();
        work();
        work = nullptr;
        l.lock();
      }
    }).detach();
  }
};
Tellers &tellers() {
  static auto *t = new Tellers;
  return *t;
}

int error_of(CURLcode c) {
  switch (c) {
    case CURLE_OK: return 0;
    case CURLE_OPERATION_TIMEDOUT: return HV_E_TIMEOUT;
    case CURLE_COULDNT_RESOLVE_HOST:
    case CURLE_COULDNT_RESOLVE_PROXY: return HV_E_NAME;
    case CURLE_ABORTED_BY_CALLBACK: return HV_E_CANCELLED;
    case CURLE_COULDNT_CONNECT: return HV_E_CONNECT;
    case CURLE_SSL_CERTPROBLEM: return HV_E_CLIENT_CERT;
    case CURLE_PEER_FAILED_VERIFICATION:
    case CURLE_SSL_CACERT_BADFILE:
    case CURLE_SSL_ISSUER_ERROR: return HV_E_CERT;
    case CURLE_SSL_CONNECT_ERROR:
    case CURLE_SSL_CIPHER: return HV_E_TLS;
    case CURLE_WEIRD_SERVER_REPLY:
    case CURLE_BAD_CONTENT_ENCODING:
    case CURLE_UNSUPPORTED_PROTOCOL: return HV_E_ANSWER;
    default: return HV_E_LOST;
  }
}

/// Where this Linux keeps the certificates it trusts: each family has its own place, and the library only knows that of the one it was
/// built on.
const char *trusted() {
  static const char *found = []() -> const char * {
    if (const char *said = getenv("SSL_CERT_FILE"); said && access(said, R_OK) == 0) return said;
    for (auto f : {"/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem", "/etc/ssl/cert.pem"})
      if (access(f, R_OK) == 0) return f;
    return nullptr;
  }();
  return found;
}

}  // namespace

struct HVHttp {
  std::atomic<int> refs{2};  // the caller's, and the exchange's own until HV_HTTP_FREE
  HVHttpCallback callback;
  void *context;
  std::string url, host, path, method, headers;
  std::vector<uint8_t> body;
  uint16_t port;
  bool secure, websocket, direct;
  int timeout;
  std::atomic<bool> cancelled{false};

  // On the thread that moves the bytes.
  CURL *easy = nullptr;
  curl_slist *lines = nullptr;
  std::string raw;
  bool told = false, sent = false, ended = false, started = false;

  // For a WebSocket.
  int wake[2] = {-1, -1};
  struct Frame {
    int code;
    std::vector<uint8_t> data;
  };
  std::mutex out_lock;
  std::deque<Frame> out;

  std::mutex queue_lock;
  std::deque<std::function<void()>> queue;
  bool draining = false;

  void release() {
    if (--refs == 0) delete this;
  }
  ~HVHttp() {
    for (int f : wake) if (f >= 0) ::close(f);
  }
  void post(std::function<void()> step) {
    {
      std::lock_guard l(queue_lock);
      queue.push_back(std::move(step));
      if (draining) return;
      draining = true;
    }
    ++refs;
    tellers().run([this] {
      for (;;) {
        std::function<void()> step;
        {
          std::lock_guard l(queue_lock);
          if (queue.empty()) {
            draining = false;
            break;
          }
          step = std::move(queue.front());
          queue.pop_front();
        }
        step();
      }
      release();
    });
  }
  void tell(int event, int64_t a = 0, int64_t b = 0) {
    post([=, this] { callback(context, event, nullptr, a, b); });
  }
  void tell(int event, const void *data, size_t size, int64_t b = 0) {
    std::vector<uint8_t> copy((const uint8_t *)data, (const uint8_t *)data + size);
    post([=, this, copy = std::move(copy)] { callback(context, event, copy.data(), (int64_t)copy.size(), b); });
  }
  void head(int status, const std::string &all, std::string remote, bool two) {
    post([=, this, text = wide(all), remote = std::move(remote)] {
      HVHttpHead h{text.data(), remote.c_str(), two};
      callback(context, HV_HTTP_HEAD, &h, status, 0);
    });
  }
  void finish(int error) {
    if (ended) return;
    ended = true;
    tell(HV_HTTP_DONE, error);
    post([this] {
      callback(context, HV_HTTP_FREE, nullptr, 0, 0);
      release();
    });
  }
  void was_sent() {
    if (sent) return;
    sent = true;
    tell(HV_HTTP_SENT);
  }

  static size_t on_header(char *data, size_t, size_t n, void *me) {
    auto x = (HVHttp *)me;
    if (x->told) return n;  // what follows a body
    std::string line(data, n);
    while (!line.empty() && (line.back() == '\n' || line.back() == '\r')) line.pop_back();
    if (line.rfind("HTTP/", 0) == 0) x->raw.clear();
    if (!line.empty()) {
      x->raw += line + "\r\n";
      return n;
    }
    long status = 0, version = 0;
    char *ip = nullptr;
    curl_easy_getinfo(x->easy, CURLINFO_RESPONSE_CODE, &status);
    if (status < 200) return n;
    curl_easy_getinfo(x->easy, CURLINFO_HTTP_VERSION, &version);
    curl_easy_getinfo(x->easy, CURLINFO_PRIMARY_IP, &ip);
    x->was_sent();
    x->told = true;
    x->head((int)status, x->raw, ip ? ip : "", version == CURL_HTTP_VERSION_2_0);
    return n;
  }
  static size_t on_data(char *data, size_t, size_t n, void *me) {
    if (n) ((HVHttp *)me)->tell(HV_HTTP_DATA, data, n);
    return n;
  }
  static int on_progress(void *me, curl_off_t, curl_off_t, curl_off_t, curl_off_t up) {
    auto x = (HVHttp *)me;
    if (!x->body.empty() && up >= (curl_off_t)x->body.size()) x->was_sent();
    return x->cancelled ? 1 : 0;
  }
  static int on_ready(void *me, char *, char *, int, int) {
    auto x = (HVHttp *)me;
    if (x->body.empty()) x->was_sent();
    return CURL_PREREQFUNC_OK;
  }

  void prepare() {
    easy = curl_easy_init();
    auto set = [this](CURLoption o, auto v) { curl_easy_setopt(easy, o, v); };
    set(CURLOPT_URL, url.c_str());
    set(CURLOPT_PRIVATE, this);
    set(CURLOPT_NOSIGNAL, 1L);
    set(CURLOPT_PROTOCOLS_STR, "http,https");
    set(CURLOPT_PATH_AS_IS, 1L);
    set(CURLOPT_FOLLOWLOCATION, 0L);
    set(CURLOPT_SSLVERSION, (long)CURL_SSLVERSION_TLSv1_2);
    if (trusted()) set(CURLOPT_CAINFO, trusted());
    set(CURLOPT_CONNECTTIMEOUT_MS, (long)timeout);
    set(CURLOPT_TCP_KEEPALIVE, 1L);
    set(CURLOPT_SUPPRESS_CONNECT_HEADERS, 1L);
    if (direct) set(CURLOPT_PROXY, "");
    set(CURLOPT_XFERINFOFUNCTION, on_progress);
    set(CURLOPT_XFERINFODATA, this);
    set(CURLOPT_NOPROGRESS, 0L);
    if (websocket) {
      set(CURLOPT_CONNECT_ONLY, 1L);
      set(CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
      return;
    }
    set(CURLOPT_HTTP_VERSION, (long)CURL_HTTP_VERSION_2TLS);
    set(CURLOPT_ACCEPT_ENCODING, "");
    set(CURLOPT_HEADERFUNCTION, on_header);
    set(CURLOPT_HEADERDATA, this);
    set(CURLOPT_WRITEFUNCTION, on_data);
    set(CURLOPT_WRITEDATA, this);
    set(CURLOPT_PREREQFUNCTION, on_ready);
    set(CURLOPT_PREREQDATA, this);
    // Nothing comes or goes for that long: the server is gone.
    set(CURLOPT_LOW_SPEED_LIMIT, 1L);
    set(CURLOPT_LOW_SPEED_TIME, (long)std::max(1, (timeout + 999) / 1000));
    if (method == "HEAD") {
      set(CURLOPT_NOBODY, 1L);
    } else if (!body.empty() || method == "POST" || method == "PUT" || method == "PATCH") {
      set(CURLOPT_POST, 1L);
      set(CURLOPT_POSTFIELDSIZE_LARGE, (curl_off_t)body.size());
      set(CURLOPT_POSTFIELDS, body.empty() ? "" : (const char *)body.data());
      set(CURLOPT_CUSTOMREQUEST, method.c_str());
    } else if (method != "GET") {
      set(CURLOPT_CUSTOMREQUEST, method.c_str());
    }
    bool typed = false, named = false, accepts = false;
    each([&](const std::string &name, const std::string &value) {
      typed |= !strcasecmp(name.c_str(), "content-type"), named |= !strcasecmp(name.c_str(), "user-agent"), accepts |= !strcasecmp(name.c_str(), "accept");
      lines = curl_slist_append(lines, value.empty() ? (name + ";").c_str() : (name + ": " + value).c_str());
    });
    // Only what was asked is said.
    if (!typed) lines = curl_slist_append(lines, "Content-Type:");
    if (!accepts) lines = curl_slist_append(lines, "Accept:");
    lines = curl_slist_append(lines, "Expect:");
    if (!named) set(CURLOPT_USERAGENT, "Hover");
    set(CURLOPT_HTTPHEADER, lines);
  }
  void each(const std::function<void(const std::string &, const std::string &)> &use) const {
    for (size_t at = 0; at < headers.size();) {
      size_t end = headers.find("\r\n", at);
      if (end == std::string::npos) end = headers.size();
      auto line = headers.substr(at, end - at);
      at = end + 2;
      auto colon = line.find(':');
      if (colon == std::string::npos) continue;
      auto from = line.find_first_not_of(" \t", colon + 1);
      use(line.substr(0, colon), from == std::string::npos ? "" : line.substr(from));
    }
  }
  void unprepare() {
    if (easy) curl_easy_cleanup(easy);
    if (lines) curl_slist_free_all(lines);
    easy = nullptr, lines = nullptr;
  }

  // MARK: WebSocket

  void poke() {
    char c = 0;
    if (wake[1] >= 0) (void)!write(wake[1], &c, 1);
  }
  void converse();
  bool push(curl_socket_t s, const uint8_t *data, size_t size);
};

namespace {

/// Moves the bytes of all exchanges.
class Mover {
  CURLM *multi;
  std::mutex lock;
  std::vector<std::function<void()>> asked;

 public:
  Mover() {
    curl_global_init(CURL_GLOBAL_DEFAULT);
    multi = curl_multi_init();
    curl_multi_setopt(multi, CURLMOPT_PIPELINING, (long)CURLPIPE_MULTIPLEX);
    curl_multi_setopt(multi, CURLMOPT_MAXCONNECTS, 16L);
    std::thread([this] { run(); }).detach();
  }
  void ask(std::function<void()> what) {
    {
      std::lock_guard l(lock);
      asked.push_back(std::move(what));
    }
    curl_multi_wakeup(multi);
  }
  void start(HVHttp *x) {
    ask([this, x] {
      if (x->cancelled) return x->finish(HV_E_CANCELLED);
      x->prepare();
      x->started = true;
      curl_multi_add_handle(multi, x->easy);
    });
  }
  void stop(HVHttp *x) {
    ++x->refs;
    ask([this, x] {
      if (x->started && !x->ended) end(x, HV_E_CANCELLED);
      x->release();
    });
  }
  void end(HVHttp *x, int error) {
    curl_multi_remove_handle(multi, x->easy);
    x->unprepare();
    x->finish(error);
  }
  void run() {
    for (;;) {
      std::vector<std::function<void()>> now;
      {
        std::lock_guard l(lock);
        now.swap(asked);
      }
      for (auto &a : now) a();
      int running = 0, left = 0;
      curl_multi_perform(multi, &running);
      while (auto m = curl_multi_info_read(multi, &left)) {
        if (m->msg != CURLMSG_DONE) continue;
        HVHttp *x = nullptr;
        auto result = m->data.result;
        curl_easy_getinfo(m->easy_handle, CURLINFO_PRIVATE, &x);
        end(x, x->cancelled ? HV_E_CANCELLED : error_of(result));
      }
      curl_multi_poll(multi, nullptr, 0, 60000, nullptr);
    }
  }
};
Mover &mover() {
  static auto *m = new Mover;
  return *m;
}

}  // namespace

// MARK: WebSocket

bool HVHttp::push(curl_socket_t s, const uint8_t *data, size_t size) {
  auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout);
  while (size) {
    size_t n = 0;
    auto c = curl_easy_send(easy, data, size, &n);
    if (c == CURLE_AGAIN) {
      if (cancelled || std::chrono::steady_clock::now() > until) return false;
      pollfd p{s, POLLOUT | POLLIN, 0};
      poll(&p, 1, 100);
      continue;
    }
    if (c != CURLE_OK) return false;
    data += n, size -= n;
  }
  return true;
}

static std::string encoded(const uint8_t *data, int n) {
  std::string out((size_t)(n + 2) / 3 * 4 + 1, 0);
  out.resize((size_t)EVP_EncodeBlock((unsigned char *)out.data(), data, n));
  return out;
}
static std::vector<uint8_t> framed(int code, const uint8_t *data, size_t n) {
  std::vector<uint8_t> f{(uint8_t)(0x80 | code)};
  if (n < 126) f.push_back((uint8_t)(0x80 | n));
  else if (n < 65536) f.insert(f.end(), {0xFE, (uint8_t)(n >> 8), (uint8_t)n});
  else {
    f.push_back(0xFF);
    for (int i = 7; i >= 0; i--) f.push_back((uint8_t)((uint64_t)n >> 8 * i));
  }
  uint8_t mask[4];
  RAND_bytes(mask, 4);
  f.insert(f.end(), mask, mask + 4);
  size_t at = f.size();
  f.insert(f.end(), data, data + n);
  for (size_t i = 0; i < n; i++) f[at + i] ^= mask[i & 3];
  return f;
}

void HVHttp::converse() {
  if (cancelled) return finish(HV_E_CANCELLED);
  prepare();
  auto stop = [this](int error) {
    unprepare();
    finish(cancelled ? HV_E_CANCELLED : error);
  };
  auto c = curl_easy_perform(easy);
  if (c != CURLE_OK) return stop(error_of(c));
  curl_socket_t s = CURL_SOCKET_BAD;
  curl_easy_getinfo(easy, CURLINFO_ACTIVESOCKET, &s);
  if (s == CURL_SOCKET_BAD) return stop(HV_E_LOST);

  uint8_t nonce[16];
  RAND_bytes(nonce, sizeof nonce);
  auto key = encoded(nonce, sizeof nonce);
  bool usual = port == (secure ? 443 : 80);
  std::string ask = "GET " + path + " HTTP/1.1\r\nHost: " + host + (usual ? "" : ":" + std::to_string(port)) +
                    "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: " + key + "\r\n";
  bool named = false;
  each([&](const std::string &name, const std::string &value) {
    named |= !strcasecmp(name.c_str(), "user-agent");
    ask += name + ": " + value + "\r\n";
  });
  if (!named) ask += "User-Agent: Hover\r\n";
  ask += "\r\n";
  if (!push(s, (const uint8_t *)ask.data(), ask.size())) return stop(HV_E_LOST);
  was_sent();

  std::vector<uint8_t> in;
  uint8_t piece[32768];
  /// 1 something came, 0 nothing yet, -1 the end.
  auto take = [&]() {
    size_t n = 0;
    auto c = curl_easy_recv(easy, piece, sizeof piece, &n);
    if (c == CURLE_AGAIN) return 0;
    if (c != CURLE_OK || n == 0) return -1;
    in.insert(in.end(), piece, piece + n);
    return 1;
  };
  auto wait = [&](int ms) {
    pollfd p[2] = {{s, POLLIN, 0}, {wake[0], POLLIN, 0}};
    poll(p, 2, ms);
    char drop[64];
    while (read(wake[0], drop, sizeof drop) > 0) {}
  };

  auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout);
  size_t end = std::string::npos;
  while (end == std::string::npos) {
    if (cancelled) return stop(HV_E_CANCELLED);
    int got = take();
    if (got < 0 || in.size() > 256 * 1024) return stop(HV_E_LOST);
    if (got) end = std::string_view((char *)in.data(), in.size()).find("\r\n\r\n");
    else if (std::chrono::steady_clock::now() > until) return stop(HV_E_TIMEOUT);
    else wait(200);
  }
  std::string answer((char *)in.data(), end + 2);
  in.erase(in.begin(), in.begin() + (long)end + 4);
  int status = 0;
  sscanf(answer.c_str(), "HTTP/%*s %d", &status);
  char *ip = nullptr;
  curl_easy_getinfo(easy, CURLINFO_PRIMARY_IP, &ip);
  head(status, answer, ip ? ip : "", false);
  uint8_t digest[SHA_DIGEST_LENGTH];
  auto expected = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
  SHA1((const uint8_t *)expected.data(), expected.size(), digest);
  std::string lower = answer, accept;
  std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c) { return (char)tolower(c); });
  if (auto at = lower.find("\r\nsec-websocket-accept:"); at != std::string::npos) {
    accept = answer.substr(at + 23, answer.find("\r\n", at + 2) - at - 23);
    accept.erase(0, accept.find_first_not_of(" \t"));
    accept.erase(accept.find_last_not_of(" \t") + 1);
  }
  if (status != 101 || accept != encoded(digest, sizeof digest)) return stop(HV_E_ANSWER);
  tell(HV_WS_OPEN);

  int kind = 0;
  for (;;) {
    if (cancelled) return stop(HV_E_CANCELLED);
    for (;;) {
      Frame f;
      {
        std::lock_guard l(out_lock);
        if (out.empty()) break;
        f = std::move(out.front());
        out.pop_front();
      }
      auto all = framed(f.code, f.data.data(), f.data.size());
      if (!push(s, all.data(), all.size())) return stop(HV_E_LOST);
      if (f.code == 8) return stop(HV_E_CANCELLED);
      tell(HV_WS_SENT);
    }
    // Whole frames only.
    for (;;) {
      if (in.size() < 2) break;
      bool last = in[0] & 0x80;
      int code = in[0] & 15;
      uint64_t n = in[1] & 127;
      size_t at = 2;
      if (in[0] & 0x70 || in[1] & 0x80) return stop(HV_E_ANSWER);
      if (n == 126) {
        if (in.size() < 4) break;
        n = (uint64_t)in[2] << 8 | in[3], at = 4;
      } else if (n == 127) {
        if (in.size() < 10) break;
        n = 0, at = 10;
        for (int i = 2; i < 10; i++) n = n << 8 | in[(size_t)i];
      }
      if (n > (64u << 20) || (code >= 8 && (n > 125 || !last))) return stop(HV_E_ANSWER);
      if (in.size() < at + n) break;
      const uint8_t *data = in.data() + at;
      if (code == 8) {
        int why = n >= 2 ? data[0] << 8 | data[1] : 1005;
        auto back = framed(8, data, std::min<size_t>(n, 2));
        push(s, back.data(), back.size());
        tell(HV_WS_CLOSED, why);
        return stop(0);
      } else if (code == 9) {
        auto back = framed(10, data, n);
        if (!push(s, back.data(), back.size())) return stop(HV_E_LOST);
      } else if (code <= 2) {
        if ((code == 0) != (kind != 0)) return stop(HV_E_ANSWER);
        if (code) kind = code;
        tell(HV_WS_PIECE, data, n, (kind == 1 ? 1 : 2) + (last ? 4 : 0));
        if (last) kind = 0;
      }
      in.erase(in.begin(), in.begin() + (long)(at + n));
    }
    int got = take();
    if (got < 0) return stop(HV_E_LOST);
    if (!got) wait(30000);
  }
}

// MARK: what is called

HVHttp *hv_http_start(const HVHttpRequest *r, HVHttpCallback callback, void *context) {
  auto *x = new HVHttp;
  x->callback = callback, x->context = context;
  x->host = utf8(r->host), x->path = utf8(r->path), x->method = utf8(r->method), x->headers = utf8(r->headers);
  if (x->host.find(':') != std::string::npos) x->host = "[" + x->host + "]";
  x->port = r->port, x->secure = r->secure, x->websocket = r->websocket, x->direct = r->direct, x->timeout = std::max(1, r->timeout_ms);
  x->url = std::string(r->secure ? "https://" : "http://") + x->host + ":" + std::to_string(r->port) + x->path;
  if (r->body_length) x->body.assign((const uint8_t *)r->body, (const uint8_t *)r->body + r->body_length);
  mover();
  if (x->websocket) {
    if (pipe2(x->wake, O_NONBLOCK | O_CLOEXEC)) x->cancelled = true;
    ++x->refs;
    std::thread([x] {
      x->converse();
      x->release();
    }).detach();
  } else {
    mover().start(x);
  }
  return x;
}
void hv_http_cancel(HVHttp *x) {
  x->cancelled = true;
  if (x->websocket) x->poke();
  else mover().stop(x);
}
void hv_http_release(HVHttp *x) { x->release(); }
void hv_ws_send(HVHttp *x, const void *data, uint32_t length, bool text) {
  {
    std::lock_guard l(x->out_lock);
    x->out.push_back({text ? 1 : 2, {(const uint8_t *)data, (const uint8_t *)data + length}});
  }
  x->poke();
}
void hv_ws_close(HVHttp *x, uint16_t code) {
  {
    std::lock_guard l(x->out_lock);
    x->out.push_back({8, {(uint8_t)(code >> 8), (uint8_t)code}});
  }
  x->poke();
}
