// The program that runs what Holo writes, and the user's secrets.
#include "sandbox.h"

#include <fcntl.h>
#include <glib.h>
#include <libsecret/secret.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <openssl/sha.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include <atomic>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>

#include "linux.h"

static std::string plain(const uint16_t *s) {
  auto made = g_utf16_to_utf8(s, -1, nullptr, nullptr, nullptr);
  std::string out = made ? made : "";
  g_free(made);
  return out;
}

struct hv_sandbox {
  pid_t pid;
  int in, out;
  std::mutex lock;
  bool over = false;
  /// Never a process that took its number later.
  bool running() {
    std::lock_guard g(lock);
    if (!over && waitpid(pid, nullptr, WNOHANG) == pid) over = true;
    return !over;
  }
};
/// It shuts itself in before it reads a word of what it runs (HoverSandbox/main.c): no file, no network, no other program. Here it is
/// only given its limits, its two pipes and nothing else of Hover's.
hv_sandbox *hv_sandbox_start(const uint16_t *program, uint64_t memory) {
  auto path = plain(program);
  // A program that has ended is told by a write that fails, not by a signal that would end Hover.
  signal(SIGPIPE, SIG_IGN);
  int to[2], from[2];
  if (pipe2(to, O_CLOEXEC)) return nullptr;
  if (pipe2(from, O_CLOEXEC)) return close(to[0]), close(to[1]), nullptr;
  char *const arguments[] = {(char *)path.c_str(), nullptr}, *const nothing[] = {nullptr};
  pid_t pid = fork();
  if (pid == 0) {
    // Between here and exec, only what is safe after a fork.
    if (dup2(to[0], 0) < 0 || dup2(from[1], 1) < 0) _exit(70);
    int none = open("/dev/null", O_WRONLY);
    if (none < 0 || dup2(none, 2) < 0) _exit(70);
    if (close_range(3, ~0U, 0)) _exit(70);
    // It ends with Hover, which holds the other end of its pipes; what only computes ends by this. (The kernel's own signal for a dead
    // parent comes as soon as the thread that made the child ends.)
    rlimit room{memory, memory}, zero{0, 0}, seconds{120, 120};
    if (setrlimit(RLIMIT_AS, &room) || setrlimit(RLIMIT_CPU, &seconds) || setrlimit(RLIMIT_CORE, &zero) || chdir("/")) _exit(70);
    signal(SIGPIPE, SIG_DFL);
    execve(path.c_str(), arguments, nothing);
    _exit(70);
  }
  close(to[0]), close(from[1]);
  if (pid < 0) return close(to[1]), close(from[0]), nullptr;
  auto box = new hv_sandbox{pid, to[1], from[0]};
  return box;
}
int32_t hv_sandbox_read(hv_sandbox *box, uint8_t *out, int32_t capacity) {
  ssize_t n;
  do n = read(box->out, out, (size_t)capacity); while (n < 0 && errno == EINTR);
  return n > 0 ? (int32_t)n : 0;
}
bool hv_sandbox_write(hv_sandbox *box, const uint8_t *bytes, int32_t count) {
  while (count > 0) {
    ssize_t n = write(box->in, bytes, (size_t)count);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return false;
    bytes += n, count -= (int32_t)n;
  }
  return true;
}
bool hv_sandbox_running(hv_sandbox *box) { return box->running(); }
void hv_sandbox_kill(hv_sandbox *box) {
  std::lock_guard g(box->lock);
  if (!box->over) kill(box->pid, SIGKILL);
}
void hv_sandbox_free(hv_sandbox *box) {
  if (!box->over) waitpid(box->pid, nullptr, 0);
  close(box->in), close(box->out);
  delete box;
}
static const SecretSchema *schema();
void hv_sandbox_forget(void) { secret_password_clear_sync(schema(), nullptr, nullptr, "use", "vault", nullptr); }

// MARK: secrets

static const SecretSchema *schema() {
  static const SecretSchema s = {"ai.hcompany.hover", SECRET_SCHEMA_NONE, {{"use", SECRET_SCHEMA_ATTRIBUTE_STRING}, {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING}}, 0, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
  return &s;
}
/// 1 found, 0 there is none, -1 no keyring, or it stays locked.
static int stored(uint8_t *key) {
  GError *e = nullptr;
  auto text = secret_password_lookup_sync(schema(), nullptr, &e, "use", "vault", nullptr);
  if (e) return g_error_free(e), -1;
  if (!text) return 0;
  gsize n = 0;
  auto raw = g_base64_decode(text, &n);
  bool ok = n == 32;
  if (ok) memcpy(key, raw, 32);
  OPENSSL_cleanse(raw, n);
  g_free(raw);
  secret_password_free(text);
  return ok ? 1 : 0;
}
static int secret_key(uint8_t *key, bool make) {
  static std::mutex m;
  std::lock_guard g(m);
  static uint8_t known[32];
  static bool has;
  if (has) return memcpy(key, known, 32), 1;
  int found = stored(key);
  if (found == 0 && make) {
    if (RAND_bytes(key, 32) != 1) return -1;
    auto text = g_base64_encode(key, 32);
    bool kept = secret_password_store_sync(schema(), SECRET_COLLECTION_DEFAULT, "Hover", text, nullptr, nullptr, "use", "vault", nullptr);
    OPENSSL_cleanse(text, strlen(text));
    g_free(text);
    // Read back: what would be lost is not used to close anything.
    uint8_t again[32];
    found = kept && stored(again) == 1 && !memcmp(again, key, 32) ? 1 : -1;
  }
  if (found == 1) memcpy(known, key, 32), has = true;
  return found;
}
bool hv_keyring_key(uint8_t *key, bool make) { return secret_key(key, make) == 1; }

static const char mark[] = "HVR1";
bool hv_seal(const uint8_t *data, int32_t count, uint8_t **out, int32_t *size) {
  uint8_t key[32];
  *out = nullptr;
  if (secret_key(key, true) != 1) return false;
  *size = count + 4 + 12 + 16;
  auto to = (uint8_t *)malloc((size_t)*size);
  auto c = EVP_CIPHER_CTX_new();
  int n = 0;
  memcpy(to, mark, 4);
  bool ok = RAND_bytes(to + 4, 12) == 1 && EVP_EncryptInit_ex(c, EVP_aes_256_gcm(), nullptr, key, to + 4) == 1 &&
            EVP_EncryptUpdate(c, to + 32, &n, data, count) == 1 && EVP_EncryptFinal_ex(c, to + 32 + n, &n) == 1 && EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_GCM_GET_TAG, 16, to + 16) == 1;
  EVP_CIPHER_CTX_free(c);
  OPENSSL_cleanse(key, sizeof key);
  if (!ok) return free(to), false;
  *out = to;
  return true;
}
int32_t hv_unseal(const uint8_t *data, int32_t count, uint8_t **out, int32_t *size) {
  uint8_t key[32];
  *out = nullptr;
  if (count < 32 || memcmp(data, mark, 4)) return 0;
  int found = secret_key(key, false);
  if (found != 1) return found;
  *size = count - 32;
  auto to = (uint8_t *)malloc((size_t)*size + 1);
  auto c = EVP_CIPHER_CTX_new();
  int n = 0;
  bool ok = EVP_DecryptInit_ex(c, EVP_aes_256_gcm(), nullptr, key, data + 4) == 1 && EVP_DecryptUpdate(c, to, &n, data + 32, *size) == 1 &&
            EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_GCM_SET_TAG, 16, (void *)(data + 16)) == 1 && EVP_DecryptFinal_ex(c, to + n, &n) == 1;
  EVP_CIPHER_CTX_free(c);
  OPENSSL_cleanse(key, sizeof key);
  if (!ok) {
    OPENSSL_cleanse(to, (size_t)*size);
    free(to);
    return 0;
  }
  *out = to;
  return 1;
}
bool hv_keep_private(const uint16_t *path) {
  auto p = plain(path);
  struct stat s;
  return stat(p.c_str(), &s) == 0 && s.st_uid == getuid() && chmod(p.c_str(), S_ISDIR(s.st_mode) ? 0700 : 0600) == 0;
}
void hv_sha256(const uint8_t *data, int64_t count, uint8_t *out) { SHA256(data, (size_t)count, out); }

bool hv_chacha(bool closing, const uint8_t *key, const uint8_t *nonce, const uint8_t *in, int32_t count, uint8_t *out, uint8_t *tag) {
  auto c = EVP_CIPHER_CTX_new();
  int n = 0, end = 0;
  bool ok = c && EVP_CipherInit_ex(c, EVP_chacha20_poly1305(), nullptr, key, nonce, closing) == 1 &&
            (closing || EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_AEAD_SET_TAG, 16, tag) == 1) && EVP_CipherUpdate(c, out, &n, in, count) == 1 &&
            EVP_CipherFinal_ex(c, out + n, &end) == 1 && (!closing || EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_AEAD_GET_TAG, 16, tag) == 1);
  EVP_CIPHER_CTX_free(c);
  return ok;
}
