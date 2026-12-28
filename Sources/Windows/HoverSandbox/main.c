// Runs JavaScript that Holo wrote. It is the only place where something a model says is run as code. Hover starts this program
// in an AppContainer without any capability and a job that allows no other process (CHoverWin/sandbox.cpp): no file of the user,
// no network, no window. On Linux it takes its own rights away before it reads a word of that code. It computes, and asks Hover for a tool by its name; Hover checks that call as it checks Holo's own.
//
// Lines of JSON on the standard streams, as in ToolSandbox.swift.
#ifdef __linux__
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>
#define _strdup strdup
typedef unsigned long DWORD;
#else
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <windows.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "quickjs/quickjs.h"

static const char *shim =
    "(() => {\n"
    "const call = __call, done = __done, code = __code, args = __args;\n"
    "delete globalThis.__call; delete globalThis.__done; delete globalThis.__code; delete globalThis.__args;\n"
    "const parse = JSON.parse, text = JSON.stringify;\n"
    "globalThis.console = { log() {}, warn() {}, error() {} };\n"
    "globalThis.hover = new Proxy({}, {\n"
    "  get: (_, name) => typeof name !== 'string' ? undefined : a => {\n"
    "    const r = parse(call(name, text(a === undefined ? {} : a)));\n"
    "    if (r.error !== undefined) throw new Error(r.error);\n"
    "    return r.ok;\n"
    "  }\n"
    "});\n"
    // The first place of the stack in the code itself; its lines start after the two of the function made around it.
    "const line = e => { const m = /<input>:(\\d+)/.exec(String(e && e.stack || '')); return m ? Number(m[1]) : undefined; };\n"
    "const fail = e => done(text({ error: String(e && e.message || e), line: line(e) }));\n"
    "try {\n"
    "  const body = (async () => {}).constructor;\n"
    "  body('args', code)(parse(args)).then(v => done(text(v === undefined ? { nothing: true } : { ok: v })), fail);\n"
    "} catch (e) { fail(e); }\n"
    "})();\n";

static char *outcome;

#ifdef __linux__
static int put(const char *bytes, size_t count, DWORD *n) {
  ssize_t done;
  do done = write(1, bytes, count); while (done < 0 && errno == EINTR);
  *n = done > 0 ? (DWORD)done : 0;
  return done > 0;
}
static int take(char *bytes, size_t room, DWORD *n) {
  ssize_t done;
  do done = read(0, bytes, room); while (done < 0 && errno == EINTR);
  *n = done > 0 ? (DWORD)done : 0;
  return done > 0;
}
#else
static HANDLE in, out;
static int put(const char *bytes, size_t count, DWORD *n) { return WriteFile(out, bytes, (DWORD)count, n, NULL); }
static int take(char *bytes, size_t room, DWORD *n) { return ReadFile(in, bytes, (DWORD)room, n, NULL); }
#endif

static void write_line(const char *text) {
  size_t left = strlen(text);
  DWORD n;
  while (left && put(text, left > 65536 ? 65536 : left, &n)) { text += n; left -= n; }
  put("\n", 1, &n);
}

static char *read_line(void) {
  static char chunk[65536];
  static DWORD have, at;
  size_t size = 0, room = 65536;
  char *line = malloc(room);
  if (!line) return NULL;
  for (;;) {
    if (at == have) {
      at = 0;
      if (!take(chunk, sizeof chunk, &have) || !have) { have = 0; free(line); return NULL; }
    }
    char *end = memchr(chunk + at, '\n', have - at);
    size_t n = end ? (size_t)(end - chunk - at) : have - at;
    if (size + n + 1 > room) {
      room = (size + n + 1) * 2;
      char *more = realloc(line, room);
      if (!more) { free(line); return NULL; }
      line = more;
    }
    memcpy(line + size, chunk + at, n);
    size += n;
    at += (DWORD)n + (end != NULL);
    if (end) { line[size] = 0; return line; }
  }
}

static JSValue js_call(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  JSValue message = JS_NewObject(ctx);
  JS_SetPropertyStr(ctx, message, "call", JS_DupValue(ctx, argc > 0 ? argv[0] : JS_UNDEFINED));
  JS_SetPropertyStr(ctx, message, "args", JS_DupValue(ctx, argc > 1 ? argv[1] : JS_UNDEFINED));
  JSValue json = JS_JSONStringify(ctx, message, JS_UNDEFINED, JS_UNDEFINED);
  JS_FreeValue(ctx, message);
  const char *text = JS_ToCString(ctx, json);
  JS_FreeValue(ctx, json);
  if (!text) return JS_EXCEPTION;
  write_line(text);
  JS_FreeCString(ctx, text);
  char *reply = read_line();
  JSValue value = JS_NewString(ctx, reply ? reply : "{\"error\":\"Hover stopped the tool.\"}");
  free(reply);
  return value;
}

static JSValue js_done(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  const char *text = argc ? JS_ToCString(ctx, argv[0]) : NULL;
  if (text) { free(outcome); outcome = _strdup(text); JS_FreeCString(ctx, text); }
  return JS_UNDEFINED;
}

#ifdef __linux__
/// Only computing is left after this: the kernel refuses every call that is not listed, whatever this program becomes.
static int drop_rights(void) {
  // Dates are told in the user's time zone, read while files can still be opened.
  setenv("TZ", "/etc/localtime", 1);
  tzset();
#if defined(__x86_64__)
  const unsigned machine = AUDIT_ARCH_X86_64;
#elif defined(__aarch64__)
  const unsigned machine = AUDIT_ARCH_AARCH64;
#else
#error "no list of calls for this processor"
#endif
#define FIELD(name) BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, name))
#define ANSWER(what) BPF_STMT(BPF_RET | BPF_K, what)
#define FREE(call) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_##call, 0, 1), ANSWER(SECCOMP_RET_ALLOW)
// Memory that can never be run as a program. The low half of the third argument: both processors are little-endian.
#define NOT_RUN(call)                                                                                                          \
  BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_##call, 0, 4), FIELD(args[2]), BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, PROT_EXEC, 1, 0), \
      ANSWER(SECCOMP_RET_ALLOW), ANSWER(SECCOMP_RET_ERRNO | EPERM)
  struct sock_filter rules[] = {
      FIELD(arch), BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, machine, 1, 0), ANSWER(SECCOMP_RET_KILL_PROCESS),
      FIELD(nr),
      FREE(read), FREE(write), FREE(brk), FREE(munmap), FREE(mremap), FREE(madvise), FREE(futex), FREE(clock_gettime), FREE(gettimeofday),
      FREE(getrandom), FREE(rt_sigreturn), FREE(exit), FREE(exit_group),
      NOT_RUN(mmap), NOT_RUN(mprotect),
      ANSWER(SECCOMP_RET_ERRNO | EPERM),
  };
  struct sock_fprog program = {sizeof rules / sizeof *rules, rules};
  return !prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) && !prctl(PR_SET_DUMPABLE, 0, 0, 0, 0) &&
         !syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC, &program);
}

/// It must really be shut: a file everybody can read, a socket, another program, memory that runs.
static int shut(void) {
  if (!drop_rights()) return 0;
  if (open("/etc/hosts", O_RDONLY) >= 0 || errno != EPERM) return 0;
  if (socket(AF_INET, SOCK_STREAM, 0) >= 0 || errno != EPERM) return 0;
  if (syscall(SYS_clone, 17, 0, 0, 0, 0) != -1 || errno != EPERM) return 0;
  return mmap(NULL, 4096, PROT_READ | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0) == MAP_FAILED && errno == EPERM;
}
#else
/// It must really be shut: a file everybody can read, the user's folder, and a socket.
static int shut(void) {
  HANDLE token;
  DWORD contained = 0, n = 0;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return 0;
  BOOL told = GetTokenInformation(token, TokenIsAppContainer, &contained, sizeof contained, &n);
  CloseHandle(token);
  if (!told || !contained) return 0;
  // Users may read this one, an app container may not.
  HANDLE file = CreateFileW(L"C:\\Users\\Default\\NTUSER.DAT", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
  if (file != INVALID_HANDLE_VALUE) { CloseHandle(file); return 0; }
  WIN32_FIND_DATAW found;
  HANDLE list = FindFirstFileW(L"C:\\Users\\*", &found);
  if (list != INVALID_HANDLE_VALUE) { FindClose(list); return 0; }
  WSADATA data;
  if (WSAStartup(MAKEWORD(2, 2), &data)) return 1;
  int open = 0;
  SOCKET s = socket(AF_INET, SOCK_STREAM, 0);
  if (s != INVALID_SOCKET) {
    struct sockaddr_in to = {0};
    to.sin_family = AF_INET;
    to.sin_port = htons(9);
    to.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    // Without a capability the firewall refuses at once; "nobody listens" would mean that the packet left.
    u_long later = 1;
    ioctlsocket(s, FIONBIO, &later);
    open = connect(s, (struct sockaddr *)&to, sizeof to) == 0;
    if (!open && WSAGetLastError() == WSAEWOULDBLOCK) {
      fd_set wrote, failed;
      FD_ZERO(&wrote); FD_ZERO(&failed); FD_SET(s, &wrote); FD_SET(s, &failed);
      struct timeval wait = {0, 300000};
      if (select(0, NULL, &wrote, &failed, &wait) > 0) {
        int error = 0, size = sizeof error;
        getsockopt(s, SOL_SOCKET, SO_ERROR, (char *)&error, &size);
        open = error == 0 || error == WSAECONNREFUSED;
      }
    }
    closesocket(s);
  }
  WSACleanup();
  return !open;
}
#endif

int main(int argc, char **argv) {
#ifndef __linux__
  in = GetStdHandle(STD_INPUT_HANDLE);
  out = GetStdHandle(STD_OUTPUT_HANDLE);
#endif
  if (!shut()) return 71;
  JSRuntime *runtime = JS_NewRuntime();
  if (!runtime) return 70;
  JS_SetMemoryLimit(runtime, (size_t)512 << 20);
  JS_SetMaxStackSize(runtime, 512 << 10);
  JSContext *ctx = JS_NewContext(runtime);
  if (!ctx) return 70;
  write_line("ready");
  char *line = read_line();
  if (!line) return 72;
  JSValue job = JS_ParseJSON(ctx, line, strlen(line), "job");
  free(line);
  if (JS_IsException(job)) return 72;
  JSValue global = JS_GetGlobalObject(ctx);
  JS_SetPropertyStr(ctx, global, "__call", JS_NewCFunction(ctx, js_call, "call", 2));
  JS_SetPropertyStr(ctx, global, "__done", JS_NewCFunction(ctx, js_done, "done", 1));
  JS_SetPropertyStr(ctx, global, "__code", JS_GetPropertyStr(ctx, job, "code"));
  JS_SetPropertyStr(ctx, global, "__args", JS_GetPropertyStr(ctx, job, "args"));
  JS_FreeValue(ctx, job);
  JS_FreeValue(ctx, JS_Eval(ctx, shim, strlen(shim), "hover", JS_EVAL_TYPE_GLOBAL));
  JSContext *other;
  while (JS_ExecutePendingJob(runtime, &other) > 0) {}
  write_line(outcome ? outcome : "{\"error\":\"The code did not finish: do not wait for a promise that is not a call to hover.\"}");
  return 0;
}
