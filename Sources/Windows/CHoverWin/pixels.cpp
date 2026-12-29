#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>
#include "include/image.h"

// What is done to the pixels themselves, the same on Windows and Linux.

void hv_image_scale(const uint8_t *from, int32_t w, int32_t h, int32_t stride, uint8_t *to, int32_t tw, int32_t th, int32_t tstride) {
  if (w <= 0 || h <= 0 || tw <= 0 || th <= 0) return;
  if (w == tw && h == th) {
    for (int y = 0; y < h; y++) memcpy(to + (size_t)y * tstride, from + (size_t)y * stride, (size_t)w * 4);
    return;
  }
  // One axis, then the other: what each target pixel takes from which source pixels, in 1/65536.
  struct Span {
    int first;
    std::vector<uint32_t> weights;
  };
  auto spans = [](int n, int m) {
    std::vector<Span> out(m);
    double step = (double)n / m;
    for (int i = 0; i < m; i++) {
      double a, b;
      std::vector<double> part;
      int first;
      if (step >= 1) {
        a = i * step, b = std::min<double>(n, a + step), first = (int)a;
        for (int k = first; k < n && k < b; k++) part.push_back(std::min<double>(b, k + 1) - std::max<double>(a, k));
      } else {
        double c = std::clamp((i + 0.5) * step - 0.5, 0.0, (double)n - 1);
        first = std::min((int)c, n - 1);
        double t = c - first;
        part.push_back(1 - t);
        if (t > 0 && first + 1 < n) part.push_back(t);
      }
      double sum = 0;
      for (double p : part) sum += p;
      out[i].first = first;
      uint32_t given = 0;
      for (double p : part) {
        out[i].weights.push_back((uint32_t)(p / sum * 65536));
        given += out[i].weights.back();
      }
      out[i].weights.back() += 65536 - given;
    }
    return out;
  };
  auto across = spans(w, tw), down = spans(h, th);
  std::vector<uint16_t> row((size_t)tw * 4);
  std::vector<uint64_t> sum((size_t)tw * 4);
  std::vector<std::vector<uint16_t>> cache(2, std::vector<uint16_t>((size_t)tw * 4));
  int cached[2] = {-1, -1};
  auto line = [&](int y) -> const std::vector<uint16_t> & {
    int slot = y & 1;
    if (cached[slot] == y) return cache[slot];
    const uint8_t *s = from + (size_t)y * stride;
    auto &out = cache[slot];
    for (int x = 0; x < tw; x++) {
      uint32_t c[4] = {};
      const uint8_t *p = s + (size_t)across[x].first * 4;
      for (uint32_t k : across[x].weights) {
        for (int i = 0; i < 4; i++) c[i] += p[i] * (k >> 1);
        p += 4;
      }
      for (int i = 0; i < 4; i++) out[(size_t)x * 4 + i] = (uint16_t)std::min<uint32_t>(65535, c[i] >> 7);
    }
    cached[slot] = y;
    return out;
  };
  for (int y = 0; y < th; y++) {
    std::fill(sum.begin(), sum.end(), 0);
    int at = down[y].first;
    for (uint32_t k : down[y].weights) {
      const auto &l = line(at++);
      for (size_t i = 0; i < sum.size(); i++) sum[i] += (uint64_t)l[i] * k;
    }
    uint8_t *d = to + (size_t)y * tstride;
    for (size_t i = 0; i < sum.size(); i++) d[i] = (uint8_t)std::min<uint64_t>(255, (sum[i] + (1u << 23)) >> 24);
  }
}

void hv_image_gray(const uint8_t *from, int32_t w, int32_t h, int32_t stride, uint8_t *to, int32_t tstride) {
  for (int y = 0; y < h; y++) {
    const uint8_t *s = from + (size_t)y * stride;
    uint8_t *d = to + (size_t)y * tstride;
    for (int x = 0; x < w; x++, s += 4) d[x] = (uint8_t)((s[0] * 4731u + s[1] * 46871u + s[2] * 13934u + 32768) >> 16);
  }
}

int32_t hv_image_changes(const uint8_t *a, const uint8_t *b, int32_t w, int32_t h, HVRect *out, int32_t most) {
  constexpr int kTile = 16;
  int cols = (w + kTile - 1) / kTile, rows = (h + kTile - 1) / kTile, n = 0;
  std::vector<uint8_t> hit((size_t)cols * rows);
  for (int y = 0; y < h; y++) {
    const uint8_t *p = a + (size_t)y * w * 4, *q = b + (size_t)y * w * 4;
    if (memcmp(p, q, (size_t)w * 4) == 0) continue;
    for (int c = 0; c < cols; c++) {
      auto &t = hit[(size_t)(y / kTile) * cols + c];
      if (!t) t = memcmp(p + (size_t)c * kTile * 4, q + (size_t)c * kTile * 4, (size_t)std::min(kTile, w - c * kTile) * 4) != 0;
    }
  }
  // Neighbouring tiles make one rectangle.
  std::vector<int> todo;
  for (int i = 0; i < cols * rows; i++) {
    if (hit[i] != 1) continue;
    int x0 = cols, y0 = rows, x1 = 0, y1 = 0;
    todo.assign(1, i);
    hit[i] = 2;
    while (!todo.empty()) {
      int t = todo.back(), x = t % cols, y = t / cols;
      todo.pop_back();
      x0 = std::min(x0, x), y0 = std::min(y0, y), x1 = std::max(x1, x), y1 = std::max(y1, y);
      for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
          int nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= cols || ny >= rows || hit[ny * cols + nx] != 1) continue;
          hit[ny * cols + nx] = 2;
          todo.push_back(ny * cols + nx);
        }
    }
    if (n == most) return -1;
    out[n++] = {x0 * kTile, y0 * kTile, std::min(w, (x1 + 1) * kTile) - x0 * kTile, std::min(h, (y1 + 1) * kTile) - y0 * kTile};
  }
  return n;
}
