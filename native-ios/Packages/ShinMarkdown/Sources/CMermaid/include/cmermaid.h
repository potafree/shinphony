/*
 * cmermaid.h - Mermaid flowchart layout core with a flat C ABI.
 *
 * The implementation and this ASCII-only header are pure C99. mm_layout parses Mermaid flowchart source, lays it out
 * (Sugiyama) and returns a DrawList: a flat array of POD drawing commands
 * with semantic colour roles, plus a point arena and a UTF-8 text arena that
 * commands index into. The host owns text measurement, colours and glyphs.
 */
#ifndef CMERMAID_H
#define CMERMAID_H

#include <stdint.h>

#if defined(__GNUC__) || defined(__clang__)
#define MM_API __attribute__((visibility("default")))
#else
#define MM_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
  MM_STATUS_OK = 0,
  MM_STATUS_UNSUPPORTED_DIAGRAM = 1,
  MM_STATUS_PARSE_ERROR = 2
} MMStatus;

typedef enum {
  MM_ROLE_SURFACE = 0,
  MM_ROLE_SUBGRAPH_FILL = 1,
  MM_ROLE_SUBGRAPH_STROKE = 2,
  MM_ROLE_SUBGRAPH_TITLE = 3,
  MM_ROLE_NODE_FILL = 4,
  MM_ROLE_NODE_STROKE = 5,
  MM_ROLE_NODE_TEXT = 6,
  MM_ROLE_ACCENT_FILL = 7,
  MM_ROLE_ACCENT_STROKE = 8,
  MM_ROLE_ACCENT_TEXT = 9,
  MM_ROLE_EDGE_STROKE = 10,
  MM_ROLE_EDGE_ARROW = 11,
  MM_ROLE_EDGE_LABEL_BG = 12,
  MM_ROLE_EDGE_LABEL_TEXT = 13
} MMColorRole;

/*
 * Geometry per op:
 *   FILL/STROKE_ROUNDED_RECT  x, y, w, h, radius
 *   FILL/STROKE_ELLIPSE       ellipse inscribed in x, y, w, h
 *   FILL/STROKE_POLYGON       closed polygon, points[point_off ..+point_count]
 *   STROKE_POLYLINE           open polyline through the points
 *   STROKE_CUBIC              p0, then (c1, c2, p) triples: 1 + 3k points
 *   TEXT                      UTF-8 text[text_off ..+text_len] laid out in
 *                             the box x, y, w, h at font_size; '\n' breaks
 * Every stroke op carries line_width and stroke_style.
 */
typedef enum {
  MM_OP_FILL_ROUNDED_RECT = 0,
  MM_OP_STROKE_ROUNDED_RECT = 1,
  MM_OP_FILL_POLYGON = 2,
  MM_OP_STROKE_POLYGON = 3,
  MM_OP_FILL_ELLIPSE = 4,
  MM_OP_STROKE_ELLIPSE = 5,
  MM_OP_STROKE_POLYLINE = 6,
  MM_OP_STROKE_CUBIC = 7,
  MM_OP_TEXT = 8
} MMOp;

typedef enum {
  MM_STROKE_SOLID = 0,
  MM_STROKE_DASHED = 1,
  MM_STROKE_THICK = 2
} MMStrokeStyle;

typedef enum {
  MM_ALIGN_CENTER = 0,
  MM_ALIGN_LEFT = 1,
  MM_ALIGN_RIGHT = 2
} MMTextAlign;

typedef enum {
  MM_ROUTING_CURVED = 0,
  MM_ROUTING_ORTHOGONAL = 1,
  MM_ROUTING_COMPOUND = 2, /* compact compound ranking and orthogonal routing */
  MM_ROUTING_COMPOUND_CURVED = 3, /* barycentric compound layout and curved edges */
  MM_ROUTING_COMPOUND_BALANCED = 4 /* centered ranks with square orthogonal edges */
} MMRouting;

typedef struct {
  float x, y;
} MMPoint;

typedef struct {
  float x, y, w, h;
} MMRect;

typedef struct {
  int32_t op;           /* MMOp */
  int32_t role;         /* MMColorRole */
  int32_t stroke_style; /* MMStrokeStyle */
  int32_t text_align;   /* MMTextAlign */
  float x, y, w, h;
  float radius;
  float line_width;
  float font_size;
  uint32_t point_off;
  uint32_t point_count;
  uint32_t text_off;
  uint32_t text_len;
} MMCommand;

/*
 * Host text measurement: measure UTF-8 [utf8, utf8 + len) at font_size,
 * wrapping at max_width when max_width > 0. Writes the size of the laid-out
 * text and returns its line count. Non-finite or negative results fall back
 * to the built-in estimator.
 */
typedef int32_t (*MMMeasureFn)(void *ctx, const char *utf8, int32_t len,
                               float font_size, float max_width,
                               float *out_w, float *out_h);

/* Zero (or negative) numeric fields take the default in brackets. */
typedef struct {
  MMMeasureFn measure;        /* NULL: built-in estimator */
  void *measure_ctx;
  float font_size;            /* [14] node label size, pt */
  float edge_label_font_size; /* [12] */
  float node_padding_x;       /* [12] */
  float node_padding_y;       /* [8] */
  float rank_gap;             /* [44] gap between ranks */
  float node_gap;             /* [28] gap between siblings */
  float max_label_width;      /* [200] wrap width for labels */
  float padding;              /* [8] margin around the diagram */
} MMOptions;

typedef struct MMDrawList MMDrawList;

/* Never returns NULL. opts may be NULL. Free with mm_drawlist_free. */
MM_API MMDrawList *mm_layout(const char *src, int32_t len, const MMOptions *opts);

/* Select flat or compound layout, with curved or orthogonal connectors.
 * The options ABI and ownership rules are identical to mm_layout. */
MM_API MMDrawList *mm_layout_with_routing(const char *src, int32_t len,
                                         const MMOptions *opts, MMRouting routing);

MM_API int32_t mm_drawlist_status(const MMDrawList *dl);
/* NUL-terminated; empty when status is OK. */
MM_API const char *mm_drawlist_error(const MMDrawList *dl);
/* NUL-terminated diagram keyword, e.g. "sequenceDiagram"; empty otherwise. */
MM_API const char *mm_drawlist_unsupported_kind(const MMDrawList *dl);
/* Always origin (0, 0); everything drawn lies inside. */
MM_API MMRect mm_drawlist_bounds(const MMDrawList *dl);
MM_API int32_t mm_drawlist_command_count(const MMDrawList *dl);
MM_API const MMCommand *mm_drawlist_commands(const MMDrawList *dl);
MM_API const MMPoint *mm_drawlist_points(const MMDrawList *dl);
MM_API int32_t mm_drawlist_point_count(const MMDrawList *dl);
MM_API const char *mm_drawlist_text(const MMDrawList *dl);
MM_API int32_t mm_drawlist_text_len(const MMDrawList *dl);
MM_API int32_t mm_drawlist_node_count(const MMDrawList *dl);
MM_API int32_t mm_drawlist_edge_count(const MMDrawList *dl);
MM_API void mm_drawlist_free(MMDrawList *dl);

#ifdef __cplusplus
}
#endif

#endif /* CMERMAID_H */
