// The words in a picture, read on this PC: PaddleOCR's networks (Apache 2.0) in ONNX Runtime. One finds the lines, another reads
// them. The guards read the button under the pointer this way, white letters on a colour included, which Tesseract does not see.
#include <dlfcn.h>
#include <glib.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "image.h"

#if __has_include("../../Windows/CHoverWin/onnxruntime/onnxruntime_c_api.h")
#include "../../Windows/CHoverWin/onnxruntime/onnxruntime_c_api.h"

namespace {
struct Part {
  float x0, y0, x1, y1;
};
struct Said {
  std::string text;
  float sure = 0;
  /// Where each letter is, 0 to 1 along the line.
  std::vector<float> at;
  std::vector<std::string> letters;
};

struct Reader {
  const OrtApi *api = nullptr;
  OrtEnv *env = nullptr;
  OrtMemoryInfo *memory = nullptr;
  OrtSession *finder = nullptr;
  struct Hand {
    std::string script;
    OrtSession *session;
    std::vector<std::string> letters;
  };
  std::vector<Hand> hands;

  bool ok(OrtStatus *s) const {
    if (s) api->ReleaseStatus(s);
    return !s;
  }
  OrtSession *session(const std::string &file, int threads) const {
    OrtSessionOptions *o = nullptr;
    OrtSession *s = nullptr;
    if (access(file.c_str(), R_OK) || !ok(api->CreateSessionOptions(&o))) return nullptr;
    // With an arena, the half gigabyte that a whole screen takes for a moment would never be given back. It is no slower without.
    bool set = ok(api->DisableCpuMemArena(o)) && ok(api->SetIntraOpNumThreads(o, threads)) && ok(api->SetSessionGraphOptimizationLevel(o, ORT_ENABLE_ALL)) &&
               ok(api->AddSessionConfigEntry(o, "session.intra_op.allow_spinning", "0"));
    if (set && !ok(api->CreateSession(env, file.c_str(), o, &s))) s = nullptr;
    api->ReleaseSessionOptions(o);
    return s;
  }
  Reader() {
    char self[4096];
    auto n = readlink("/proc/self/exe", self, sizeof self - 1);
    if (n <= 0) return;
    std::string folder(self, (size_t)n);
    folder.resize(folder.rfind('/') + 1);
    auto library = dlopen((folder + "libonnxruntime.so").c_str(), RTLD_NOW | RTLD_LOCAL);
    auto base = library ? (const OrtApiBase *(*)())dlsym(library, "OrtGetApiBase") : nullptr;
    if (!base || !(api = base()->GetApi(ORT_API_VERSION))) return;
    if (!ok(api->CreateEnv(ORT_LOGGING_LEVEL_FATAL, "hover-reading", &env)) || !ok(api->DisableTelemetryEvents(env)) ||
        !ok(api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memory)))
      return;
    folder += "Reading/";
    finder = session(folder + "lines.onnx", std::clamp((int)std::thread::hardware_concurrency() / 2, 1, 4));
    // The first reads Latin, Greek, Chinese and Japanese.
    for (auto script : {"letters", "cyrillic", "korean", "arabic"}) {
      std::ifstream table(folder + script + ".txt");
      Hand h{script, table ? session(folder + script + ".onnx", 1) : nullptr, {""}};
      if (!h.session) continue;
      for (std::string line; std::getline(table, line);) h.letters.push_back(line);
      h.letters.push_back(" ");
      hands.push_back(std::move(h));
    }
  }
  bool ready() const { return finder && !hands.empty() && hands[0].script == "letters"; }

  /// Runs a network of one input and one output.
  std::vector<float> run(OrtSession *s, std::vector<float> &in, std::vector<int64_t> shape, std::vector<int64_t> &out) const {
    std::vector<float> answer;
    OrtValue *x = nullptr, *y = nullptr;
    OrtAllocator *a = nullptr;
    char *from = nullptr, *to = nullptr;
    if (ok(api->GetAllocatorWithDefaultOptions(&a)) && ok(api->SessionGetInputName(s, 0, a, &from)) && ok(api->SessionGetOutputName(s, 0, a, &to)) &&
        ok(api->CreateTensorWithDataAsOrtValue(memory, in.data(), in.size() * sizeof(float), shape.data(), shape.size(), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &x)) &&
        ok(api->Run(s, nullptr, &from, &x, 1, &to, 1, &y))) {
      OrtTensorTypeAndShapeInfo *info = nullptr;
      size_t n = 0, count = 0;
      float *data = nullptr;
      if (ok(api->GetTensorTypeAndShape(y, &info)) && ok(api->GetDimensionsCount(info, &n))) {
        out.resize(n);
        if (ok(api->GetDimensions(info, out.data(), n)) && ok(api->GetTensorShapeElementCount(info, &count)) && ok(api->GetTensorMutableData(y, (void **)&data)))
          answer.assign(data, data + count);
      }
      if (info) api->ReleaseTensorTypeAndShapeInfo(info);
    }
    if (from) (void)ok(api->AllocatorFree(a, from));
    if (to) (void)ok(api->AllocatorFree(a, to));
    if (x) api->ReleaseValue(x);
    if (y) api->ReleaseValue(y);
    return answer;
  }

  /// Where there are lines of text, in the picture's own points. False when the network did not answer.
  bool lines(const uint8_t *pixels, int width, int height, std::vector<Part> &found) const {
    // Small letters are found better larger; a part of a screen is given room around it, as text is seldom at an edge.
    double zoom = std::max(width, height) <= 1000 ? 2 : std::max(width, height) <= 2600 ? 1 : 2600.0 / std::max(width, height);
    int w = std::max(1, (int)std::lround(width * zoom)), h = std::max(1, (int)std::lround(height * zoom)), edge = 16;
    int across = (w + 2 * edge + 31) / 32 * 32, down = (h + 2 * edge + 31) / 32 * 32;
    std::vector<uint8_t> sized;
    if (w != width || h != height) {
      sized.resize((size_t)w * h * 4);
      hv_image_scale(pixels, width, height, width * 4, sized.data(), w, h, w * 4);
      pixels = sized.data();
    }
    static const float mean[] = {0.485f, 0.456f, 0.406f}, deviation[] = {0.229f, 0.224f, 0.225f};
    std::vector<float> in((size_t)across * down * 3);
    for (int k = 0; k < 3; k++)
      for (int y = 0; y < down; y++) {
        auto row = pixels + (size_t)std::clamp(y - edge, 0, h - 1) * w * 4;
        auto to = in.data() + ((size_t)k * down + y) * across;
        for (int x = 0; x < across; x++) to[x] = (row[(size_t)std::clamp(x - edge, 0, w - 1) * 4 + k] / 255.f - mean[k]) / deviation[k];
      }
    std::vector<int64_t> shape;
    auto map = run(finder, in, {1, 3, down, across}, shape);
    if (map.size() != (size_t)across * down) return false;
    std::vector<uint8_t> seen(map.size());
    std::vector<int> queue;
    for (int start = 0; start < (int)map.size() && found.size() < 1500; start++) {
      if (seen[start] || map[start] <= 0.2f) continue;
      queue.assign(1, start);
      seen[start] = 1;
      int x0 = across, x1 = 0, y0 = down, y1 = 0;
      double sum = 0;
      for (size_t i = 0; i < queue.size(); i++) {
        int p = queue[i], x = p % across, y = p / across;
        sum += map[p];
        x0 = std::min(x0, x), x1 = std::max(x1, x), y0 = std::min(y0, y), y1 = std::max(y1, y);
        for (int dy = -1; dy <= 1; dy++)
          for (int dx = -1; dx <= 1; dx++) {
            int a = x + dx, b = y + dy, q = b * across + a;
            if (a < 0 || b < 0 || a >= across || b >= down || seen[q] || map[q] <= 0.2f) continue;
            seen[q] = 1, queue.push_back(q);
          }
      }
      double bw = x1 - x0 + 1, bh = y1 - y0 + 1;
      if (bw < 3 || bh < 3 || sum / (double)queue.size() < 0.45) continue;
      // It marks the heart of a line: the letters go a little further.
      double more = bw * bh * 1.4 / (2 * (bw + bh));
      auto back = [&](double v, int most) { return (float)std::clamp((v - edge) / zoom, 0.0, (double)most); };
      Part part{back(x0 - more, width), back(y0 - more, height), back(x1 + 1 + more, width), back(y1 + 1 + more, height)};
      if (part.x1 - part.x0 >= 3 && part.y1 - part.y0 >= 4) found.push_back(part);
    }
    return true;
  }

  /// Read from the left, as it is drawn: Arabic is said from the right, the numbers and foreign words in it from the left.
  static void turn(Said &s) {
    auto foreign = [&](size_t i) { return s.letters[i].size() == 1 && s.letters[i] != " "; };
    std::reverse(s.letters.begin(), s.letters.end());
    std::reverse(s.at.begin(), s.at.end());
    for (size_t i = 0, j; i < s.letters.size(); i = j + 1) {
      for (j = i; j < s.letters.size() && foreign(j); j++) {}
      std::reverse(s.letters.begin() + (long)i, s.letters.begin() + (long)j);
      std::reverse(s.at.begin() + (long)i, s.at.begin() + (long)j);
    }
  }

  Said read(const Hand &hand, const uint8_t *pixels, int width, const Part &part) const {
    Said out;
    int x0 = (int)std::floor(part.x0), y0 = (int)std::floor(part.y0), w = std::max(1, (int)std::ceil(part.x1) - x0), h = std::max(1, (int)std::ceil(part.y1) - y0);
    int wide = std::clamp((int)std::lround(48.0 * w / h), 8, 3200), room = (std::max(wide, 320) + 7) / 8 * 8;
    std::vector<uint8_t> sized((size_t)wide * 48 * 4);
    hv_image_scale(pixels + ((size_t)y0 * width + x0) * 4, w, h, width * 4, sized.data(), wide, 48, wide * 4);
    std::vector<float> in((size_t)room * 48 * 3);
    for (int k = 0; k < 3; k++)
      for (int y = 0; y < 48; y++)
        for (int x = 0; x < wide; x++) in[((size_t)k * 48 + y) * room + x] = sized[((size_t)y * wide + x) * 4 + k] / 127.5f - 1;
    std::vector<int64_t> shape;
    auto scores = run(hand.session, in, {1, 3, 48, room}, shape);
    if (shape.size() != 3 || shape[2] != (int64_t)hand.letters.size()) return out;
    int64_t steps = shape[1], kinds = shape[2], last = 0;
    for (int64_t t = 0; t < steps; t++) {
      auto s = scores.data() + t * kinds;
      auto best = std::max_element(s, s + kinds) - s;
      if (best && best != last) {
        out.letters.push_back(hand.letters[(size_t)best]);
        out.at.push_back(std::min(1.f, (t + 0.5f) / steps * room / wide));
        out.sure += s[best];
      }
      last = best;
    }
    if (hand.script == "arabic") turn(out);
    if (!out.letters.empty()) out.sure /= (float)out.letters.size();
    return out;
  }
};
Reader &reader() {
  static auto &r = *new Reader;
  return r;
}
std::string plain(const uint16_t *s) {
  auto made = g_utf16_to_utf8(s, -1, nullptr, nullptr, nullptr);
  std::string out = made ? made : "";
  g_free(made);
  return out;
}
const char *script(const std::string &tag) {
  auto language = tag.substr(0, tag.find('-'));
  for (auto l : {"ru", "uk", "bg", "be", "mk", "sr", "kk", "mn"}) if (language == l) return "cyrillic";
  for (auto l : {"ar", "fa", "ur", "ug"}) if (language == l) return "arabic";
  return language == "ko" ? "korean" : "letters";
}
}  // namespace

int32_t hv_ocr(const uint8_t *pixels, int32_t width, int32_t height, const hv_wide *const *languages, HVWord **words) {
  *words = nullptr;
  if (width <= 0 || height <= 0) return -1;
  auto &r = reader();
  std::vector<Part> lines;
  if (!r.ready() || !r.lines(pixels, width, height, lines)) return -1;
  std::vector<const Reader::Hand *> hands{&r.hands[0]};
  for (; languages && *languages; languages++)
    for (auto &h : r.hands)
      if (h.script == script(plain(*languages)) && std::find(hands.begin(), hands.end(), &h) == hands.end()) hands.push_back(&h);
  std::sort(lines.begin(), lines.end(), [](const Part &a, const Part &b) { return a.y0 != b.y0 ? a.y0 < b.y0 : a.x0 < b.x0; });
  std::vector<Said> said(lines.size());
  std::atomic<size_t> next{0};
  auto work = [&] {
    for (size_t i; (i = next++) < lines.size();)
      for (auto h : hands) {
        auto one = r.read(*h, pixels, width, lines[i]);
        if (one.sure > said[i].sure) said[i] = std::move(one);
      }
  };
  std::vector<std::thread> others;
  for (size_t i = 1; i < std::min<size_t>(lines.size(), std::clamp(std::thread::hardware_concurrency() / 2, 1u, 6u)); i++) others.emplace_back(work);
  work();
  for (auto &t : others) t.join();

  std::vector<HVWord> out;
  for (size_t i = 0; i < lines.size(); i++) {
    auto &s = said[i];
    if (s.sure < 0.5f) continue;
    auto &b = lines[i];
    size_t n = s.letters.size();
    for (size_t from = 0; from < n;) {
      if (s.letters[from] == " ") { from++; continue; }
      size_t to = from;
      std::string text;
      while (to < n && s.letters[to] != " ") text += s.letters[to++];
      // Halfway to the letter before and to the one after.
      bool forward = s.at.front() <= s.at.back();
      float start = from ? (s.at[from - 1] + s.at[from]) / 2 : forward ? 0.f : 1.f, end = to < n ? (s.at[to - 1] + s.at[to]) / 2 : forward ? 1.f : 0.f;
      float left = std::min(start, end), right = std::max(start, end);
      HVWord word{};
      word.line = (int32_t)i;
      word.x = b.x0 + left * (b.x1 - b.x0), word.y = b.y0, word.width = (right - left) * (b.x1 - b.x0), word.height = b.y1 - b.y0;
      glong units = 0;
      if (auto wide = g_utf8_to_utf16(text.c_str(), -1, nullptr, &units, nullptr)) {
        memcpy(word.text, wide, (size_t)std::min<glong>(units, 255) * 2);
        g_free(wide);
        out.push_back(word);
      }
      from = to;
    }
  }
  *words = (HVWord *)malloc(std::max<size_t>(1, out.size()) * sizeof(HVWord));
  if (!*words) return -1;
  if (!out.empty()) memcpy(*words, out.data(), out.size() * sizeof(HVWord));
  return (int32_t)out.size();
}
#else
int32_t hv_ocr(const uint8_t *, int32_t, int32_t, const hv_wide *const *, HVWord **words) { return *words = nullptr, -1; }
#endif
