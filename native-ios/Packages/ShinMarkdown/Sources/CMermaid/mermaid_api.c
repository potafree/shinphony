// C ABI entry points, option resolution and text measurement.


#include "mermaid_internal.h"



float finite_or(float v, float fallback) { return isfinite(v) ? v : fallback; }



static float option(float v, float fallback, float max_value) {
  if (!isfinite(v) || v <= 0) return fallback;
  return v > max_value ? max_value : v;
}

static uint32_t decode(String s, size_t *index) {
  size_t i = (*index)++;
  unsigned char c = (unsigned char)s.data[i++];
  if (c < 0x80) return c;
  int extra = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
  uint32_t cp = c & (0x3F >> extra);
  for (int k = 0; k < extra && i < s.len; k++) {
    unsigned char d = (unsigned char)s.data[i];
    if ((d & 0xC0) != 0x80) break;
    cp = (cp << 6) | (d & 0x3F);
    i++;
  }
  *index = i;
  return cp;
}

static bool wide(uint32_t cp) {
  return (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3) ||
         (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60) ||
         (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x20000 && cp <= 0x3FFFD);
}

// Built-in estimator: monospace-like advances, greedy wrapping at spaces.
static TextSize estimate(String text, float font_size, float max_width) {
  float line_height = font_size * 1.3f;
  float widest = 0, width = 0, width_at_space = 0;
  int lines = 1;
  bool has_space = false;
  size_t i = 0;
  while (i < text.len) {
    uint32_t cp = decode(text, &i);
    if (cp == '\n') {
      widest = fmaxf(widest, width);
      width = 0;
      has_space = false;
      lines++;
      continue;
    }
    float advance = cp < 0x80 ? font_size * 0.58f : wide(cp) ? font_size : font_size * 0.62f;
    if (max_width > 0 && width > 0 && width + advance > max_width) {
      lines++;
      if (has_space && cp != ' ') {
        widest = fmaxf(widest, width_at_space);
        width = width - width_at_space - font_size * 0.58f;
        if (width < 0) width = 0;
      } else {
        widest = fmaxf(widest, width);
        width = 0;
      }
      has_space = false;
      if (cp == ' ') continue;
    }
    if (cp == ' ') {
      has_space = true;
      width_at_space = width;
    }
    width += advance;
  }
  widest = fmaxf(widest, width);
  if (max_width > 0 && widest > max_width) widest = max_width;
  return (TextSize){widest, lines * line_height};
}



Options resolve_options(const MMOptions *opts) {
  Options o = {NULL, NULL, 14, 12, 12, 12, 8, 44, 28, 200, 8, 1, MM_ROUTING_CURVED};
  if (!opts) return o;
  o.measure = opts->measure;
  o.measure_ctx = opts->measure_ctx;
  o.font_size = option(opts->font_size, 14, 256);
  o.edge_label_font_size = option(opts->edge_label_font_size, o.font_size * 12.0f / 14.0f, 256);
  o.title_font_size = o.edge_label_font_size;
  o.node_padding_x = option(opts->node_padding_x, 12, 512);
  o.node_padding_y = option(opts->node_padding_y, 8, 512);
  o.rank_gap = option(opts->rank_gap, 44, 2048);
  o.node_gap = option(opts->node_gap, 28, 2048);
  o.max_label_width = option(opts->max_label_width, 200, 8192);
  o.padding = option(opts->padding, 8, 2048);
  o.scale = o.font_size / 14.0f;
  return o;
}

TextSize measure_text(Options o, String text, float font_size, float max_width) {
  const float limit = 16384;
  if (o.measure) {
    float w = -1, h = -1;
    o.measure(o.measure_ctx, (text.data ? text.data : ""), (int32_t)text.len, font_size, max_width, &w, &h);
    if (isfinite(w) && isfinite(h) && w >= 0 && h >= 0) {
      return (TextSize){w > limit ? limit : w, h > limit ? limit : h};
    }
  }
  return estimate(text, font_size, max_width);
}

float edge_label_pad_x(Options o) { return 6 * o.scale; }
float edge_label_pad_y(Options o) { return 3 * o.scale; }



/* Only the compact result buffers outlive the arena. */
static void release_buffers(MMDrawList *dl) {
  free(dl->error.data);
  free(dl->unsupported_kind.data);
  free(dl->commands.data);
  free(dl->points.data);
  free(dl->text.data);
}

static void *copy_buffer(Arena *arena, const void *data, size_t count, size_t width, bool nul) {
  if (!count && !nul) return NULL;
  if (count > (SIZE_MAX - (size_t)nul) / width) longjmp(arena->failure, 1);
  size_t bytes = count * width;
  unsigned char *out = malloc(bytes + (size_t)nul);
  if (!out) longjmp(arena->failure, 1);
  if (bytes) memcpy(out, data, bytes);
  if (nul) out[bytes] = 0;
  return out;
}

/* Immutable fallback keeps the public non-NULL result contract on allocation failure. */
static char oom_message[] = "out of memory";
static MMDrawList oom_result = {
  .status = MM_STATUS_PARSE_ERROR,
  .error = {.data = oom_message}
};

MMDrawList *mm_layout(const char *src, int32_t len, const MMOptions *opts) {
  return mm_layout_with_routing(src, len, opts, MM_ROUTING_CURVED);
}

MMDrawList *mm_layout_with_routing(const char *src, int32_t len, const MMOptions *opts, MMRouting routing) {
  MMDrawList *dl = calloc(1, sizeof *dl);
  if (!dl) return &oom_result;
  Arena *arena = calloc(1, sizeof *arena);
  if (!arena) { free(dl); return &oom_result; }
  if (setjmp(arena->failure)) {
    release_buffers(dl);
    free(dl);
    arena_destroy(arena);
    free(arena);
    return &oom_result;
  } else {
    ParseResult parsed = {0};
    parse(arena, src, src && len > 0 ? (size_t)len : 0, &parsed);
    dl->status = parsed.status;
    if (parsed.status != MM_STATUS_OK) {
      dl->error.data = copy_buffer(arena, parsed.error.data, parsed.error.len, 1, true);
      dl->unsupported_kind.data = copy_buffer(arena, parsed.kind.data, parsed.kind.len, 1, true);
    } else {
      Options o = resolve_options(opts);
      o.routing = routing == MM_ROUTING_ORTHOGONAL || routing == MM_ROUTING_COMPOUND ||
                  routing == MM_ROUTING_COMPOUND_CURVED || routing == MM_ROUTING_COMPOUND_BALANCED
                  ? routing : MM_ROUTING_CURVED;
      Layout layout = {0};
      MMDrawList result = {0};
      layout_graph(arena, &parsed.graph, o, &layout);
      emit(arena, &parsed.graph, &layout, o, &result);
      dl->bounds = result.bounds;
      dl->node_count = (int32_t)parsed.graph.nodes.len;
      dl->edge_count = (int32_t)parsed.graph.edges.len;
      dl->commands.data = copy_buffer(arena, result.commands.data, result.commands.len, sizeof(MMCommand), false);
      dl->commands.len = result.commands.len;
      dl->points.data = copy_buffer(arena, result.points.data, result.points.len, sizeof(MMPoint), false);
      dl->points.len = result.points.len;
      dl->text.data = copy_buffer(arena, result.text.data, result.text.len, 1, false);
      dl->text.len = result.text.len;
    }
  }
  arena_destroy(arena);
  free(arena);
  return dl;
}

int32_t mm_drawlist_status(const MMDrawList *dl) { return dl ? dl->status : MM_STATUS_PARSE_ERROR; }
const char *mm_drawlist_error(const MMDrawList *dl) { return dl && dl->error.data ? dl->error.data : ""; }
const char *mm_drawlist_unsupported_kind(const MMDrawList *dl) { return dl && dl->unsupported_kind.data ? dl->unsupported_kind.data : ""; }
MMRect mm_drawlist_bounds(const MMDrawList *dl) { return dl ? dl->bounds : (MMRect){0, 0, 0, 0}; }
int32_t mm_drawlist_command_count(const MMDrawList *dl) { return dl ? (int32_t)dl->commands.len : 0; }
const MMCommand *mm_drawlist_commands(const MMDrawList *dl) { return dl ? dl->commands.data : NULL; }
const MMPoint *mm_drawlist_points(const MMDrawList *dl) { return dl ? dl->points.data : NULL; }
int32_t mm_drawlist_point_count(const MMDrawList *dl) { return dl ? (int32_t)dl->points.len : 0; }
const char *mm_drawlist_text(const MMDrawList *dl) { return dl ? dl->text.data : NULL; }
int32_t mm_drawlist_text_len(const MMDrawList *dl) { return dl ? (int32_t)dl->text.len : 0; }
int32_t mm_drawlist_node_count(const MMDrawList *dl) { return dl ? dl->node_count : 0; }
int32_t mm_drawlist_edge_count(const MMDrawList *dl) { return dl ? dl->edge_count : 0; }
void mm_drawlist_free(MMDrawList *dl) { if (dl && dl != &oom_result) { release_buffers(dl); free(dl); } }
