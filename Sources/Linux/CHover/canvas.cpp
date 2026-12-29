#include "include/linux.h"
#include "../../Windows/CHoverWin/include/canvas.h"
#include "../../Windows/CHoverWin/include/image.h"

#include <cairo.h>
#include <fontconfig/fontconfig.h>
#include <pango/pangocairo.h>
#include <polyclipping/clipper.hpp>

#include <time.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <mutex>
#include <string>
#include <vector>

#include "stage.h"

// What Hover draws of its own, with Cairo and Pango. The same rules as canvas.h: one drawing at a time, on the main thread. Words are
// also measured from other threads, so they have a lock.

static cairo_t *pen;
static cairo_matrix_t base, now;

static void color(cairo_t *c, uint32_t v, double opacity = 1) {
  cairo_set_source_rgba(c, (v >> 16 & 255) / 255.0, (v >> 8 & 255) / 255.0, (v & 255) / 255.0, (v >> 24) / 255.0 * opacity);
}
static void place() {
  cairo_matrix_t both;
  cairo_matrix_multiply(&both, &now, &base);
  cairo_set_matrix(pen, &both);
}
static void begin(cairo_surface_t *on) {
  pen = cairo_create(on);
  cairo_matrix_init_identity(&base);
  cairo_matrix_init_identity(&now);
}
void hv_draw_transform(const float *m) {
  cairo_matrix_init(&now, m[0], m[1], m[2], m[3], m[4], m[5]);
  if (pen) place();
}

struct hv_stage {
  uint32_t window;
  cairo_surface_t *surface = nullptr;
  int32_t width = 0, height = 0;
};
hv_stage *hv_stage_make(int64_t window) {
  auto s = new hv_stage();
  s->window = (uint32_t)window;
  return s;
}
void hv_stage_free(hv_stage *s) {
  if (s->surface) cairo_surface_destroy(s->surface);
  delete s;
}
bool hv_stage_begin(hv_stage *s, int32_t width, int32_t height) {
  if (pen || width <= 0 || height <= 0) return false;
  if (!s->surface || width > cairo_image_surface_get_width(s->surface) || height > cairo_image_surface_get_height(s->surface)) {
    if (s->surface) cairo_surface_destroy(s->surface);
    s->surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (width + 127) / 128 * 128, (height + 127) / 128 * 128);
    if (cairo_surface_status(s->surface) != CAIRO_STATUS_SUCCESS) {
      cairo_surface_destroy(s->surface);
      s->surface = nullptr;
      return false;
    }
  }
  s->width = width;
  s->height = height;
  begin(s->surface);
  cairo_rectangle(pen, 0, 0, width, height);
  cairo_clip(pen);
  cairo_set_operator(pen, CAIRO_OPERATOR_CLEAR);
  cairo_paint(pen);
  cairo_set_operator(pen, CAIRO_OPERATOR_OVER);
  return true;
}
bool hv_stage_end(hv_stage *s, float x, float y) {
  if (!pen) return false;
  cairo_destroy(pen);
  pen = nullptr;
  cairo_surface_flush(s->surface);
  return stage_show(s->window, cairo_image_surface_get_data(s->surface), cairo_image_surface_get_stride(s->surface), s->width, s->height,
                    (int)std::lround(x), (int)std::lround(y));
}

static cairo_surface_t *picture;
bool hv_picture_begin(int32_t width, int32_t height) {
  if (pen || width <= 0 || height <= 0) return false;
  picture = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
  if (cairo_surface_status(picture) != CAIRO_STATUS_SUCCESS) {
    cairo_surface_destroy(picture);
    return false;
  }
  begin(picture);
  return true;
}
bool hv_picture_end(uint8_t *pixels) {
  if (!pen) return false;
  bool ok = cairo_status(pen) == CAIRO_STATUS_SUCCESS;
  cairo_destroy(pen);
  pen = nullptr;
  cairo_surface_flush(picture);
  int w = cairo_image_surface_get_width(picture), h = cairo_image_surface_get_height(picture), row = cairo_image_surface_get_stride(picture);
  for (int y = 0; y < h; y++) memcpy(pixels + (size_t)y * w * 4, cairo_image_surface_get_data(picture) + (size_t)y * row, (size_t)w * 4);
  cairo_surface_destroy(picture);
  picture = nullptr;
  return ok;
}

// MARK: shapes

static void trace(cairo_t *c, hv_path p) {
  cairo_new_path(c);
  const float *at = p.points;
  for (int32_t i = 0; i < p.count; i++) {
    switch (p.verbs[i]) {
      case 0: cairo_move_to(c, at[0], at[1]); at += 2; break;
      case 1: cairo_line_to(c, at[0], at[1]); at += 2; break;
      case 2: cairo_curve_to(c, at[0], at[1], at[2], at[3], at[4], at[5]); at += 6; break;
      default: cairo_close_path(c);
    }
  }
}
/// Somewhere to follow paths without drawing: a context each, since a measure can be asked from any thread.
struct Side {
  cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
  cairo_t *c = cairo_create(surface);
  ~Side() {
    cairo_destroy(c);
    cairo_surface_destroy(surface);
  }
};

static const double fine = 1024;
struct Flat {
  ClipperLib::Path points;
  bool closed = false;
};
static std::vector<Flat> flat(hv_path p) {
  Side side;
  cairo_set_tolerance(side.c, 0.05);
  trace(side.c, p);
  std::vector<Flat> all;
  auto lines = cairo_copy_path_flat(side.c);
  for (int i = 0; i < lines->num_data; i += lines->data[i].header.length) {
    auto d = &lines->data[i];
    if (d->header.type == CAIRO_PATH_MOVE_TO) all.push_back({});
    if (d->header.type == CAIRO_PATH_CLOSE_PATH) {
      if (!all.empty()) all.back().closed = true;
    } else {
      all.back().points.push_back({(ClipperLib::cInt)std::llround(d[1].point.x * fine), (ClipperLib::cInt)std::llround(d[1].point.y * fine)});
    }
  }
  cairo_path_destroy(lines);
  all.erase(std::remove_if(all.begin(), all.end(), [](auto &f) { return f.points.empty() || (f.closed && f.points.size() < 2); }), all.end());
  return all;
}
static void tell(const ClipperLib::Paths &paths, hv_path_sink sink, void *context) {
  for (auto &path : paths) {
    for (size_t i = 0; i < path.size(); i++) {
      float q[2] = {(float)(path[i].X / fine), (float)(path[i].Y / fine)};
      sink(context, i ? 1 : 0, q);
    }
    if (!path.empty()) sink(context, 3, nullptr);
  }
}
void hv_path_union(hv_path a, hv_path b, hv_path_sink sink, void *context) {
  using namespace ClipperLib;
  // Each alone first, by its own winding: two shapes drawn in opposite directions would else cut a hole in one another.
  auto simple = [](hv_path p) {
    Clipper c;
    for (auto &f : flat(p)) if (f.points.size() > 2) c.AddPath(f.points, ptSubject, true);
    Paths out;
    c.Execute(ctUnion, out, pftNonZero, pftNonZero);
    return out;
  };
  Clipper c;
  c.AddPaths(simple(a), ptSubject, true);
  c.AddPaths(simple(b), ptClip, true);
  Paths out;
  c.Execute(ctUnion, out, pftNonZero, pftNonZero);
  tell(out, sink, context);
}
void hv_path_widen(hv_path a, float width, bool round, hv_path_sink sink, void *context) {
  using namespace ClipperLib;
  ClipperOffset pen(4, 0.05 * fine);
  for (auto &f : flat(a)) pen.AddPath(f.points, round ? jtRound : jtMiter, f.closed ? etClosedLine : round ? etOpenRound : etOpenButt);
  Paths out;
  pen.Execute(out, width / 2 * fine);
  tell(out, sink, context);
}
bool hv_path_bounds(hv_path a, float *box) {
  Side side;
  trace(side.c, a);
  double l, t, r, b;
  if (!cairo_has_current_point(side.c)) return false;
  cairo_path_extents(side.c, &l, &t, &r, &b);
  box[0] = (float)l, box[1] = (float)t, box[2] = (float)r, box[3] = (float)b;
  return true;
}

void hv_draw_fill(hv_path path, uint32_t c, bool sharp) {
  if (!pen) return;
  trace(pen, path);
  color(pen, c);
  if (sharp) cairo_set_antialias(pen, CAIRO_ANTIALIAS_NONE);
  cairo_fill(pen);
  cairo_set_antialias(pen, CAIRO_ANTIALIAS_DEFAULT);
}
static void tip(float width, bool round) {
  cairo_set_line_width(pen, width);
  cairo_set_line_cap(pen, round ? CAIRO_LINE_CAP_ROUND : CAIRO_LINE_CAP_BUTT);
  cairo_set_line_join(pen, round ? CAIRO_LINE_JOIN_ROUND : CAIRO_LINE_JOIN_MITER);
}
void hv_draw_stroke(hv_path path, uint32_t c, float width, bool round) {
  if (!pen) return;
  trace(pen, path);
  color(pen, c);
  tip(width, round);
  cairo_stroke(pen);
}
void hv_draw_erase(hv_path path, float width) {
  if (!pen) return;
  trace(pen, path);
  tip(width, true);
  cairo_set_operator(pen, CAIRO_OPERATOR_DEST_OUT);
  cairo_set_source_rgba(pen, 0, 0, 0, 1);
  cairo_stroke(pen);
  cairo_set_operator(pen, CAIRO_OPERATOR_OVER);
}

// Three passes of a mean are a gaussian to the eye.
static void soften(uint8_t *data, int w, int h, int row, double sigma) {
  if (sigma < 0.3) return;
  int sizes[3];
  double ideal = std::sqrt(4 * sigma * sigma + 1);
  int low = (int)ideal;
  if (low % 2 == 0) low--;
  int m = (int)std::lround((12 * sigma * sigma - 3 * low * low - 12 * low - 9) / (-4.0 * low - 4));
  for (int i = 0; i < 3; i++) sizes[i] = i < m ? low : low + 2;
  std::vector<uint8_t> line(std::max(w, h));
  auto pass = [&](uint8_t *p, int n, int step, int size) {
    int r = size / 2, sum = 0;
    for (int i = 0; i < std::min(r, n); i++) sum += p[i * step];
    for (int i = 0; i < n; i++) {
      if (i + r < n) sum += p[(i + r) * step];
      line[i] = (uint8_t)((sum + size / 2) / size);
      if (i - r >= 0) sum -= p[(i - r) * step];
    }
    for (int i = 0; i < n; i++) p[i * step] = line[i];
  };
  for (int size : sizes) {
    for (int y = 0; y < h; y++) pass(data + (size_t)y * row, w, 1, size);
    for (int x = 0; x < w; x++) pass(data + x, h, row, size);
  }
}

namespace {
struct Shadow {
  uint64_t key, used;
  double x, y;
  cairo_surface_t *mask;
};
}  // namespace
static std::vector<Shadow> shadows;
static uint64_t turn;

/// The last ones are kept, for the many frames in which only the dots of the sphere move.
void hv_draw_shadow(hv_path path, uint32_t c, float blur, float dx, float dy) {
  if (!pen) return;
  double zoom = std::sqrt(std::abs(now.xx * now.yy - now.xy * now.yx));
  uint64_t key = 14695981039346656037ull;
  auto add = [&](const void *data, size_t size) {
    for (size_t i = 0; i < size; i++) key = (key ^ ((const uint8_t *)data)[i]) * 1099511628211ull;
  };
  int32_t numbers = 0;
  for (int32_t i = 0; i < path.count; i++) numbers += path.verbs[i] == 2 ? 6 : path.verbs[i] < 2 ? 2 : 0;
  add(path.verbs, path.count);
  add(path.points, numbers * sizeof(float));
  add(&blur, 4);
  add(&now, sizeof now);
  turn++;
  Shadow *mine = nullptr;
  for (auto &s : shadows) if (s.key == key) mine = &s;
  if (!mine) {
    Side side;
    cairo_set_matrix(side.c, &now);
    trace(side.c, path);
    if (!cairo_has_current_point(side.c)) return;
    cairo_identity_matrix(side.c);
    double l, t, r, b;
    cairo_path_extents(side.c, &l, &t, &r, &b);
    if (r - l > 8000 || b - t > 8000) return;
    double sigma = blur * zoom, room = std::ceil(sigma * 3) + 2;
    Shadow made{key, turn, std::floor(l - room), std::floor(t - room), nullptr};
    int w = (int)std::ceil(r - l + 2 * room) + 1, h = (int)std::ceil(b - t + 2 * room) + 1;
    made.mask = cairo_image_surface_create(CAIRO_FORMAT_A8, w, h);
    auto m = cairo_create(made.mask);
    cairo_translate(m, -made.x, -made.y);
    cairo_transform(m, &now);
    trace(m, path);
    cairo_fill(m);
    cairo_destroy(m);
    cairo_surface_flush(made.mask);
    soften(cairo_image_surface_get_data(made.mask), w, h, cairo_image_surface_get_stride(made.mask), sigma);
    cairo_surface_mark_dirty(made.mask);
    if (shadows.size() >= 8) {
      auto old = std::min_element(shadows.begin(), shadows.end(), [](auto &a, auto &b) { return a.used < b.used; });
      cairo_surface_destroy(old->mask);
      shadows.erase(old);
    }
    shadows.push_back(made);
    mine = &shadows.back();
  }
  mine->used = turn;
  cairo_set_matrix(pen, &base);
  color(pen, c);
  cairo_mask_surface(pen, mine->mask, mine->x + dx * zoom, mine->y + dy * zoom);
  place();
}

void hv_draw_image(const uint8_t *pixels, int32_t width, int32_t height, int32_t stride, float x, float y, float w, float h, float opacity) {
  if (!pen || width <= 0 || height <= 0) return;
  auto image = cairo_image_surface_create_for_data((unsigned char *)pixels, CAIRO_FORMAT_ARGB32, width, height, stride);
  cairo_save(pen);
  cairo_rectangle(pen, x, y, w, h);
  cairo_clip(pen);
  cairo_translate(pen, x, y);
  cairo_scale(pen, w / width, h / height);
  cairo_set_source_surface(pen, image, 0, 0);
  // Its edge pixels go on past it: no veil at the border.
  cairo_pattern_set_extend(cairo_get_source(pen), CAIRO_EXTEND_PAD);
  cairo_pattern_set_filter(cairo_get_source(pen), CAIRO_FILTER_BEST);
  cairo_paint_with_alpha(pen, opacity);
  cairo_restore(pen);
  cairo_surface_destroy(image);
}

namespace {
struct Group {
  cairo_matrix_t place;
  cairo_path_t *clip;
  cairo_pattern_t *mask;
  double opacity;
  /// What the mask is made of, for one that goes out from its middle.
  std::vector<float> halo;
};
struct Halo {
  std::vector<float> made_of;
  double x, y;
  int w, h;
  cairo_surface_t *mask;
};
}  // namespace
static std::vector<Group> groups;
static std::vector<Halo> halos;

/// Computed for each pixel, it is by far the slowest part of a page that moves: the last ones are kept.
static void halo(const Group &g) {
  cairo_identity_matrix(pen);
  double l, t, r, b;
  cairo_clip_extents(pen, &l, &t, &r, &b);
  Halo made{g.halo, std::floor(l), std::floor(t), 0, 0, nullptr};
  made.w = (int)(std::ceil(r) - made.x), made.h = (int)(std::ceil(b) - made.y);
  if (made.w <= 0 || made.h <= 0) return;
  auto kept = std::find_if(halos.begin(), halos.end(), [&](auto &o) {
    return o.x == made.x && o.y == made.y && o.w == made.w && o.h == made.h && o.made_of == made.made_of;
  });
  if (kept == halos.end()) {
    made.mask = cairo_image_surface_create(CAIRO_FORMAT_A8, made.w, made.h);
    auto m = cairo_create(made.mask);
    cairo_matrix_t place;
    cairo_matrix_multiply(&place, &g.place, &base);
    cairo_translate(m, -made.x, -made.y);
    cairo_transform(m, &place);
    cairo_set_source(m, g.mask);
    cairo_paint(m);
    cairo_destroy(m);
    if (halos.size() >= 4) {
      cairo_surface_destroy(halos.front().mask);
      halos.erase(halos.begin());
    }
    halos.push_back(made);
    kept = halos.end() - 1;
  }
  cairo_mask_surface(pen, kept->mask, kept->x, kept->y);
}
void hv_group_push(const hv_path *clip, float opacity, const hv_fade *fade) {
  if (!pen) return;
  Group g{now, nullptr, nullptr, opacity, {}};
  if (clip) {
    trace(pen, *clip);
    g.clip = cairo_copy_path(pen);
    cairo_new_path(pen);
  }
  if (fade && fade->count > 0) {
    g.mask = fade->radial ? cairo_pattern_create_radial(fade->x0, fade->y0, 0, fade->x0, fade->y0, fade->x1)
                          : cairo_pattern_create_linear(fade->x0, fade->y0, fade->x1, fade->y1);
    for (int32_t i = 0; i < fade->count; i++) cairo_pattern_add_color_stop_rgba(g.mask, fade->at[i], 0, 0, 0, fade->alpha[i] * opacity);
    if (fade->radial) {
      g.halo = {(float)now.xx, (float)now.yx, (float)now.xy, (float)now.yy, (float)now.x0, (float)now.y0, fade->x0, fade->y0, fade->x1, opacity};
      g.halo.insert(g.halo.end(), fade->at, fade->at + fade->count);
      g.halo.insert(g.halo.end(), fade->alpha, fade->alpha + fade->count);
    }
  }
  groups.push_back(g);
  cairo_push_group(pen);
  // Only what is inside is drawn at all.
  if (g.clip) {
    cairo_append_path(pen, g.clip);
    double l, t, r, b;
    cairo_path_extents(pen, &l, &t, &r, &b);
    cairo_new_path(pen);
    cairo_rectangle(pen, l - 1, t - 1, r - l + 2, b - t + 2);
    cairo_clip(pen);
  }
}
void hv_group_pop(void) {
  if (!pen || groups.empty()) return;
  auto g = groups.back();
  groups.pop_back();
  cairo_pop_group_to_source(pen);
  auto was = now;
  now = g.place;
  cairo_save(pen);
  place();
  if (g.clip) {
    cairo_new_path(pen);
    cairo_append_path(pen, g.clip);
    cairo_clip(pen);
    cairo_path_destroy(g.clip);
  }
  if (g.mask) {
    if (g.halo.empty()) cairo_mask(pen, g.mask);
    else halo(g);
    cairo_pattern_destroy(g.mask);
  } else {
    cairo_paint_with_alpha(pen, g.opacity);
  }
  cairo_restore(pen);
  now = was;
  place();
}

// MARK: words

static std::recursive_mutex writing;

static std::string utf8(const uint16_t *s, int32_t count = -1, std::vector<int32_t> *places = nullptr) {
  std::string out;
  for (int32_t i = 0; count < 0 ? s[i] != 0 : i < count; i++) {
    if (places) places->push_back((int32_t)out.size());
    uint32_t c = s[i];
    if (c >= 0xD800 && c < 0xDC00 && (count < 0 || i + 1 < count) && s[i + 1] >= 0xDC00 && s[i + 1] < 0xE000) {
      c = 0x10000 + ((c - 0xD800) << 10) + (s[++i] - 0xDC00);
      if (places) places->push_back((int32_t)out.size());
    } else if (c >= 0xD800 && c < 0xE000) {
      c = 0xFFFD;
    }
    if (c < 0x80) out += (char)c;
    else if (c < 0x800) out += (char)(0xC0 | c >> 6), out += (char)(0x80 | (c & 63));
    else if (c < 0x10000) out += (char)(0xE0 | c >> 12), out += (char)(0x80 | (c >> 6 & 63)), out += (char)(0x80 | (c & 63));
    else out += (char)(0xF0 | c >> 18), out += (char)(0x80 | (c >> 12 & 63)), out += (char)(0x80 | (c >> 6 & 63)), out += (char)(0x80 | (c & 63));
  }
  if (places) places->push_back((int32_t)out.size());
  return out;
}

void hv_fonts_add(const uint16_t *file) {
  std::lock_guard hold(writing);
  FcConfigAppFontAddFile(nullptr, (const FcChar8 *)utf8(file).c_str());
}
/// One for all threads, behind `writing`.
static PangoContext *context() {
  static PangoContext *made = [] {
    auto map = pango_cairo_font_map_new();
    pango_cairo_font_map_set_resolution((PangoCairoFontMap *)map, 96);
    auto c = pango_font_map_create_context(map);
    auto o = cairo_font_options_create();
    // Letters over nothing: no coloured edges. Between two pixels when they move.
    cairo_font_options_set_antialias(o, CAIRO_ANTIALIAS_GRAY);
    cairo_font_options_set_hint_style(o, CAIRO_HINT_STYLE_SLIGHT);
    cairo_font_options_set_hint_metrics(o, CAIRO_HINT_METRICS_OFF);
    pango_cairo_context_set_font_options(c, o);
    cairo_font_options_destroy(o);
    pango_context_set_round_glyph_positions(c, FALSE);
    return c;
  }();
  return made;
}
static PangoFontDescription *font(const std::string &family, double size, double weight) {
  auto d = pango_font_description_new();
  // The system's font has the name of Windows' in the code that is shared.
  pango_font_description_set_family(d, family == "Segoe UI" ? "system-ui, Ubuntu, Cantarell, Noto Sans, sans-serif" : (family + ", sans-serif").c_str());
  pango_font_description_set_absolute_size(d, size * PANGO_SCALE);
  pango_font_description_set_weight(d, (PangoWeight)std::lround(weight));
  // Any weight between two that a variable font has.
  char axis[32];
  snprintf(axis, sizeof axis, "wght=%d", (int)std::lround(weight));
  pango_font_description_set_variations(d, axis);
  return d;
}

struct hv_text {
  PangoLayout *layout;
  /// The byte of each UTF-16 unit.
  std::vector<int32_t> places;
  int32_t unit(int32_t byte) const { return (int32_t)(std::lower_bound(places.begin(), places.end(), byte) - places.begin()); }
  int32_t byte(int32_t unit) const { return places[std::clamp(unit, 0, (int32_t)places.size() - 1)]; }
};

hv_text *hv_text_make(const uint16_t *words, int32_t count, const hv_run *runs, int32_t run_count, float width, float line, int32_t lines, int32_t align) {
  if (run_count <= 0) return nullptr;
  std::lock_guard hold(writing);
  auto t = new hv_text();
  auto all = utf8(words, count, &t->places);
  auto l = t->layout = pango_layout_new(context());
  pango_layout_set_text(l, all.data(), (int)all.size());
  auto attrs = pango_attr_list_new();
  for (int32_t i = 0; i < run_count; i++) {
    auto &r = runs[i];
    auto add = [&](PangoAttribute *a) {
      a->start_index = (guint)t->byte(r.start);
      a->end_index = (guint)t->byte(r.start + r.count);
      pango_attr_list_insert(attrs, a);
    };
    auto f = font(utf8(r.family), r.size, r.weight);
    if (r.oblique) pango_font_description_set_style(f, PANGO_STYLE_OBLIQUE);
    if (i == 0) pango_layout_set_font_description(l, f);
    add(pango_attr_font_desc_new(f));
    pango_font_description_free(f);
    if (r.underline) add(pango_attr_underline_new(PANGO_UNDERLINE_SINGLE));
    add(pango_attr_foreground_new((guint16)((r.color >> 16 & 255) * 257), (guint16)((r.color >> 8 & 255) * 257), (guint16)((r.color & 255) * 257)));
    // Pango takes 0 for "not said".
    add(pango_attr_foreground_alpha_new((guint16)std::max<uint32_t>(1, (r.color >> 24) * 257)));
    // The words in the middle of their line, whatever fonts it mixes.
    if (line > 0) add(pango_attr_line_height_new_absolute((int)std::lround(line * PANGO_SCALE)));
  }
  pango_layout_set_attributes(l, attrs);
  pango_attr_list_unref(attrs);
  pango_layout_set_alignment(l, align == 1 ? PANGO_ALIGN_CENTER : align == 2 ? PANGO_ALIGN_RIGHT : PANGO_ALIGN_LEFT);
  pango_layout_set_auto_dir(l, TRUE);
  if (width > 0) {
    pango_layout_set_width(l, (int)std::lround(width * PANGO_SCALE));
    pango_layout_set_wrap(l, PANGO_WRAP_WORD_CHAR);
    if (lines > 0) {
      pango_layout_set_height(l, -lines);
      pango_layout_set_ellipsize(l, PANGO_ELLIPSIZE_END);
    }
  }
  return t;
}
hv_text_box hv_text_measure(hv_text *t) {
  std::lock_guard hold(writing);
  PangoRectangle box;
  pango_layout_get_extents(t->layout, nullptr, &box);
  return {(float)box.width / PANGO_SCALE, (float)box.height / PANGO_SCALE, (float)pango_layout_get_baseline(t->layout) / PANGO_SCALE,
          pango_layout_get_line_count(t->layout)};
}
int32_t hv_text_line(hv_text *t, int32_t line) {
  std::lock_guard hold(writing);
  auto one = line < 0 ? nullptr : pango_layout_get_line_readonly(t->layout, line);
  if (!one) return 0;
  auto next = pango_layout_get_line_readonly(t->layout, line + 1);
  return (next ? t->unit(pango_layout_line_get_start_index(next)) : (int32_t)t->places.size() - 1) - t->unit(pango_layout_line_get_start_index(one));
}
void hv_text_caret(hv_text *t, int32_t index, float *x, float *y, float *height) {
  std::lock_guard hold(writing);
  PangoRectangle at;
  pango_layout_get_cursor_pos(t->layout, t->byte(index), &at, nullptr);
  *x = (float)at.x / PANGO_SCALE, *y = (float)at.y / PANGO_SCALE, *height = (float)at.height / PANGO_SCALE;
}
int32_t hv_text_hit(hv_text *t, float x, float y) {
  std::lock_guard hold(writing);
  int byte = 0, after = 0;
  pango_layout_xy_to_index(t->layout, (int)(x * PANGO_SCALE), (int)(y * PANGO_SCALE), &byte, &after);
  auto text = pango_layout_get_text(t->layout);
  auto p = text + byte;
  while (after-- > 0 && *p) p = g_utf8_next_char(p);
  return t->unit((int32_t)(p - text));
}
int32_t hv_text_boxes(hv_text *t, int32_t start, int32_t count, float *boxes, int32_t most) {
  std::lock_guard hold(writing);
  int from = t->byte(start), to = t->byte(start + count);
  int32_t n = 0;
  auto it = pango_layout_get_iter(t->layout);
  do {
    auto line = pango_layout_iter_get_line_readonly(it);
    int first = pango_layout_line_get_start_index(line), last = first + pango_layout_line_get_length(line);
    if (to <= first || from > last || from == to) continue;
    PangoRectangle box;
    int top, bottom, *ranges, parts;
    pango_layout_iter_get_line_extents(it, nullptr, &box);
    pango_layout_iter_get_line_yrange(it, &top, &bottom);
    pango_layout_line_get_x_ranges(line, std::max(from, first), std::min(to, last), &ranges, &parts);
    for (int i = 0; i < parts && n < most; i++, n++) {
      boxes[n * 4] = (float)ranges[i * 2] / PANGO_SCALE;
      boxes[n * 4 + 1] = (float)top / PANGO_SCALE;
      boxes[n * 4 + 2] = (float)(ranges[i * 2 + 1] - ranges[i * 2]) / PANGO_SCALE;
      boxes[n * 4 + 3] = (float)(bottom - top) / PANGO_SCALE;
    }
    g_free(ranges);
  } while (pango_layout_iter_next_line(it));
  pango_layout_iter_free(it);
  return n;
}
void hv_text_draw(hv_text *t, float x, float y, float opacity) {
  if (!pen || opacity <= 0) return;
  std::lock_guard hold(writing);
  if (opacity < 0.999f) cairo_push_group(pen);
  cairo_move_to(pen, x, y);
  cairo_set_source_rgba(pen, 0, 0, 0, 1);
  pango_cairo_show_layout(pen, t->layout);
  cairo_new_path(pen);
  if (opacity < 0.999f) {
    cairo_pop_group_to_source(pen);
    cairo_paint_with_alpha(pen, opacity);
  }
}
void hv_text_free(hv_text *t) {
  std::lock_guard hold(writing);
  g_object_unref(t->layout);
  delete t;
}

int32_t hv_image_text(uint8_t *pixels, int32_t width, int32_t height, const hv_wide *text, int32_t x, int32_t y, int32_t size, bool bold, uint32_t rgb) {
  std::lock_guard hold(writing);
  auto l = pango_layout_new(context());
  auto f = font("Segoe UI", size, bold ? 700 : 400);
  auto words = utf8(text);
  pango_layout_set_font_description(l, f);
  pango_layout_set_text(l, words.data(), (int)words.size());
  pango_layout_set_single_paragraph_mode(l, TRUE);
  PangoRectangle box;
  pango_layout_get_extents(l, nullptr, &box);
  if (pixels) {
    auto on = cairo_image_surface_create_for_data(pixels, CAIRO_FORMAT_ARGB32, width, height, width * 4);
    auto c = cairo_create(on);
    color(c, rgb | 0xFF000000);
    // In the middle of the line the caller counts on.
    cairo_move_to(c, x, y + (size * 1.33 - (double)box.height / PANGO_SCALE) / 2);
    pango_cairo_show_layout(c, l);
    cairo_destroy(c);
    cairo_surface_flush(on);
    cairo_surface_destroy(on);
  }
  pango_font_description_free(f);
  g_object_unref(l);
  return (box.width + PANGO_SCALE - 1) / PANGO_SCALE;
}

void hv_frame_wait(void) {
  const int64_t frame = 1000000000 / 60;
  timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  int64_t at = ((t.tv_sec * 1000000000LL + t.tv_nsec) / frame + 1) * frame;
  t = {(time_t)(at / 1000000000), (long)(at % 1000000000)};
  clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &t, nullptr);
}
