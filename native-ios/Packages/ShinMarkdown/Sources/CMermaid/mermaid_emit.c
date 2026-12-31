// Turns a Layout into the flat DrawList: subgraphs, edges, nodes, labels.

#include "mermaid_internal.h"

static const float kPi = 3.14159265358979f;

static MMPoint add(MMPoint a, MMPoint b) { return (MMPoint){a.x + b.x, a.y + b.y}; }
static MMPoint sub(MMPoint a, MMPoint b) { return (MMPoint){a.x - b.x, a.y - b.y}; }
static MMPoint mul(MMPoint a, float k) { return (MMPoint){a.x * k, a.y * k}; }
static float dot(MMPoint a, MMPoint b) { return a.x * b.x + a.y * b.y; }
static float length(MMPoint a) { return sqrtf(a.x * a.x + a.y * a.y); }

static MMPoint unit(MMPoint a, MMPoint fallback) {
  float n = length(a);
  if (!(n > 1e-4f)) return fallback;
  return (MMPoint){a.x / n, a.y / n};
}

typedef struct {
  Arena *arena;
  const Graph *g;
  const Layout *l;
  Options o;
  MMDrawList *dl;
  float s, pad;
  MMPoint axis;
  bool vertical;
} Emitter;

#define POINT_VIEW(...) ((PointVec){(MMPoint[]){__VA_ARGS__}, sizeof((MMPoint[]){__VA_ARGS__}) / sizeof(MMPoint), 0})
typedef struct { float min_x, min_y, max_x, max_y; bool any; } Bounds;
static void include(Bounds *b, float x, float y) {
  if (!b->any) {
    b->min_x = b->max_x = x;
    b->min_y = b->max_y = y;
    b->any = true;
    return;
  }
  b->min_x = minf(b->min_x, x); b->max_x = maxf(b->max_x, x);
  b->min_y = minf(b->min_y, y); b->max_y = maxf(b->max_y, y);
}
static void run(Emitter *ctx);
static MMCommand command(Emitter *ctx, int op, int role);
static void push(Emitter *ctx, MMCommand c);
static void rect(Emitter *ctx, int op, int role, float x, float y, float w, float h, float radius, float lw, int style);
static void points(Emitter *ctx, int op, int role, PointVec pts, float lw, int style);
static void cluster(Emitter *ctx, size_t c);
static MMPoint clip_node(Emitter *ctx, int n, MMPoint toward);
static MMPoint clip_box(Emitter *ctx, ClusterBox box, MMPoint from, MMPoint toward);
static MMPoint clip(Emitter *ctx, int endpoint, MMPoint from, MMPoint toward);
static float line_width(Emitter *ctx, int style);
static void arrow(Emitter *ctx, MMPoint tip, MMPoint dir, int style);
static float arrow_inset(Emitter *ctx, int style);
static MMPoint segment_tangent(Emitter *ctx, MMPoint a, MMPoint b);
static void edge(Emitter *ctx, size_t e);
static MMPoint breadth_dir(Emitter *ctx);
static MMPoint rank_dir(Emitter *ctx);
static void self_loop(Emitter *ctx, size_t e);
static void edge_label(Emitter *ctx, size_t e);
static void node(Emitter *ctx, size_t n);
static void finish(Emitter *ctx);

static void run(Emitter *ctx) {
  Arena *arena = ctx->arena;
  V_RESERVE(arena, ctx->dl->commands, ctx->g->nodes.len * 3 + ctx->g->edges.len * 2 + ctx->g->clusters.len * 3 + 1);
  for (size_t c = 0; c < ctx->g->clusters.len; c++) cluster(ctx, c);
  for (size_t e = 0; e < ctx->g->edges.len; e++) edge(ctx, e);
  for (size_t n = 0; n < ctx->g->nodes.len; n++) node(ctx, n);
  for (size_t e = 0; e < ctx->g->edges.len; e++) edge_label(ctx, e);
  finish(ctx);
}

static MMCommand command(Emitter *ctx, int op, int role) {
  (void)ctx;
  MMCommand c;
  c.op = op;
  c.role = role;
  c.stroke_style = MM_STROKE_SOLID;
  c.text_align = MM_ALIGN_CENTER;
  c.x = c.y = c.w = c.h = 0;
  c.radius = c.line_width = c.font_size = 0;
  c.point_off = c.point_count = c.text_off = c.text_len = 0;
  return c;
}

static void push(Emitter *ctx, MMCommand c) {
  Arena *arena = ctx->arena;
  c.x = finite_or(c.x, 0);
  c.y = finite_or(c.y, 0);
  c.w = maxf(0.0f, finite_or(c.w, 0));
  c.h = maxf(0.0f, finite_or(c.h, 0));
  c.radius = maxf(0.0f, finite_or(c.radius, 0));
  c.line_width = maxf(0.0f, finite_or(c.line_width, 0));
  c.font_size = maxf(0.0f, finite_or(c.font_size, 0));
  V_PUSH(arena, ctx->dl->commands, c);
}

static void rect(Emitter *ctx, int op, int role, float x, float y, float w, float h, float radius, float lw, int style) {
  MMCommand c = command(ctx, op, role);
  c.x = x;
  c.y = y;
  c.w = w;
  c.h = h;
  c.radius = minf(radius, minf(w, h) / 2);
  c.line_width = lw;
  c.stroke_style = style;
  push(ctx, c);
}

static void points(Emitter *ctx, int op, int role, PointVec pts, float lw, int style) {
  Arena *arena = ctx->arena;
  MMCommand c = command(ctx, op, role);
  if (pts.len > INT32_MAX - ctx->dl->points.len) longjmp(arena->failure, 1);
  c.point_off = (uint32_t)ctx->dl->points.len;
  c.point_count = (uint32_t)pts.len;
  for (size_t i_p = 0; i_p < pts.len; i_p++) {
    MMPoint p = pts.data[i_p];
    V_PUSH(arena, ctx->dl->points, (MMPoint){finite_or(p.x, 0), finite_or(p.y, 0)});
    }
  c.line_width = lw;
  c.stroke_style = style;
  push(ctx, c);
}

static void text(Emitter *ctx, int role, String t, float x, float y, float w, float h, float font_size, int align) {
  if (!t.len) return;
  MMCommand c = command(ctx, MM_OP_TEXT, role);
  c.x = x;
  c.y = y;
  c.w = w;
  c.h = h;
  c.font_size = font_size;
  c.text_align = align;
  if (t.len > INT32_MAX - ctx->dl->text.len) longjmp(ctx->arena->failure, 1);
  c.text_off = (uint32_t)ctx->dl->text.len;
  c.text_len = (uint32_t)t.len;
  string_append(ctx->arena, &ctx->dl->text, t);
  push(ctx, c);
}

static void cluster(Emitter *ctx, size_t c) {
  const ClusterBox b = ctx->l->clusters.data[c];
  if (!ctx->g->clusters.data[c].present || !(b.w > 0) || !(b.h > 0)) return;
  float radius = 8 * ctx->s;
  rect(ctx, MM_OP_FILL_ROUNDED_RECT, MM_ROLE_SUBGRAPH_FILL, b.x, b.y, b.w, b.h, radius, 0, MM_STROKE_SOLID);
  rect(ctx, MM_OP_STROKE_ROUNDED_RECT, MM_ROLE_SUBGRAPH_STROKE, b.x, b.y, b.w, b.h, radius, 1 * ctx->s, MM_STROKE_SOLID);
  float title_x = compound_layout(ctx->o) ? b.x + (b.w - b.title_w) / 2 : b.x + ctx->pad;
  text(ctx, MM_ROLE_SUBGRAPH_TITLE, ctx->g->clusters.data[c].title, title_x, b.y + ctx->pad, b.title_w, b.title_h, ctx->o.title_font_size, MM_ALIGN_LEFT);
}

static MMPoint clip_node(Emitter *ctx, int n, MMPoint toward) {
  const NodeBox nb = ctx->l->nodes.data[n];
  MMPoint c = {nb.cx, nb.cy};
  MMPoint d = sub(toward, c);
  float a = nb.w / 2, b = nb.h / 2;
  if (!(fabsf(d.x) > 1e-4f) && !(fabsf(d.y) > 1e-4f)) return c;
  float t;
  switch (ctx->g->nodes.data[n].shape) {
    case Diamond:
      t = 1.0f / (fabsf(d.x) / a + fabsf(d.y) / b);
      break;
    case Circle:
      t = 1.0f / sqrtf((d.x / a) * (d.x / a) + (d.y / b) * (d.y / b));
      break;
    default: {
      float tx = fabsf(d.x) > 1e-4f ? a / fabsf(d.x) : 1e9f;
      float ty = fabsf(d.y) > 1e-4f ? b / fabsf(d.y) : 1e9f;
      t = minf(tx, ty);
      break;
    }
  }
  if (!isfinite(t)) t = 0;
  return add(c, mul(d, minf(t, 1.0f)));
}

static MMPoint clip_box(Emitter *ctx, ClusterBox box, MMPoint from, MMPoint toward) {
  (void)ctx;
  MMPoint d = sub(toward, from);
  float t = 1;
  if (d.x > 1e-4f) t = minf(t, (box.x + box.w - from.x) / d.x);
  if (d.x < -1e-4f) t = minf(t, (box.x - from.x) / d.x);
  if (d.y > 1e-4f) t = minf(t, (box.y + box.h - from.y) / d.y);
  if (d.y < -1e-4f) t = minf(t, (box.y - from.y) / d.y);
  if (!isfinite(t) || t < 0) t = 0;
  return add(from, mul(d, t));
}

static MMPoint clip(Emitter *ctx, int endpoint, MMPoint from, MMPoint toward) {
  if (endpoint < 0) return clip_box(ctx, ctx->l->clusters.data[-endpoint - 1], from, toward);
  const NodeBox nb = ctx->l->nodes.data[endpoint];
  MMPoint c = {nb.cx, nb.cy};
  MMPoint d = sub(toward, c);
  float along = dot(d, ctx->axis);
  if (fabsf(along) < 1) return clip_node(ctx, endpoint, toward);
  MMPoint lateral = sub(d, mul(ctx->axis, along));
  float limit = (ctx->vertical ? nb.w : nb.h) / 4;
  float n = length(lateral);
  if (n > limit && n > 0) lateral = mul(lateral, limit / n);
  float reach = nb.w + nb.h;
  return clip_node(ctx, endpoint, add(c, add(mul(ctx->axis, along > 0 ? reach : -reach), lateral)));
}

static float line_width(Emitter *ctx, int style) { return style == MM_STROKE_THICK ? 2.5f * ctx->s : 1.25f * ctx->s; }

static void arrow(Emitter *ctx, MMPoint tip, MMPoint dir, int style) {
  float len = (style == MM_STROKE_THICK ? 10 : 8) * ctx->s;
  float half = (style == MM_STROKE_THICK ? 5.5f : 4.5f) * ctx->s;
  MMPoint base = sub(tip, mul(dir, len));
  MMPoint perp = {-dir.y, dir.x};
  points(ctx, MM_OP_FILL_POLYGON, MM_ROLE_EDGE_ARROW, POINT_VIEW(tip, add(base, mul(perp, half)), sub(base, mul(perp, half))), 0, MM_STROKE_SOLID);
}

static float arrow_inset(Emitter *ctx, int style) { return (style == MM_STROKE_THICK ? 9 : 7) * ctx->s; }

static MMPoint segment_tangent(Emitter *ctx, MMPoint a, MMPoint b) {
  float t = dot(sub(b, a), ctx->axis);
  if (fabsf(t) > 1) return t > 0 ? ctx->axis : mul(ctx->axis, -1);
  return unit(sub(b, a), ctx->axis);
}

/* The layout supplies a free channel between each pair of adjacent layers.
 * Connect through those channels, retaining the reserved dummy vertices. */
static void route_point(Arena *arena, PointVec *path, MMPoint p) {
  if (path->len) {
    MMPoint last = path->data[path->len - 1];
    MMPoint d = sub(p, last);
    if (length(d) < 1e-4f) return;
    if (path->len > 1) {
      MMPoint previous = sub(last, path->data[path->len - 2]);
      if (fabsf(previous.x * d.y - previous.y * d.x) < 1e-4f && dot(previous, d) > 0) {
        path->data[path->len - 1] = p;
        return;
      }
    }
  }
  V_PUSH(arena, *path, p);
}

static void cubic_line(Arena *arena, PointVec *curve, MMPoint end) {
  MMPoint start = curve->data[curve->len - 1];
  MMPoint d = sub(end, start);
  if (length(d) < 1e-4f) return;
  V_PUSH(arena, *curve, add(start, mul(d, 1.0f / 3)));
  V_PUSH(arena, *curve, add(start, mul(d, 2.0f / 3)));
  V_PUSH(arena, *curve, end);
}

static void rounded_route(Emitter *ctx, PointVec path, int style) {
  Arena *arena = ctx->arena;
  PointVec curve = {0};
  V_PUSH(arena, curve, path.data[0]);
  for (size_t i = 1; i + 1 < path.len; i++) {
    MMPoint corner = path.data[i];
    MMPoint in = sub(path.data[i - 1], corner);
    MMPoint out = sub(path.data[i + 1], corner);
    float radius = minf(7 * ctx->s, minf(length(in), length(out)) / 2);
    MMPoint a = add(corner, mul(unit(in, ctx->axis), radius));
    MMPoint b = add(corner, mul(unit(out, ctx->axis), radius));
    cubic_line(arena, &curve, a);
    V_PUSH(arena, curve, add(a, mul(sub(corner, a), 2.0f / 3)));
    V_PUSH(arena, curve, add(b, mul(sub(corner, b), 2.0f / 3)));
    V_PUSH(arena, curve, b);
  }
  cubic_line(arena, &curve, path.data[path.len - 1]);
  if (curve.len > 1) points(ctx, MM_OP_STROKE_CUBIC, MM_ROLE_EDGE_STROKE, curve, line_width(ctx, style), style);
}

static bool emit_rounded_path(Emitter *ctx, PointVec path, Edge edge) {
  if (path.len < 2) return false;
  MMPoint start = path.data[0], end = path.data[path.len - 1];
  MMPoint first_dir = unit(sub(path.data[1], start), ctx->axis);
  MMPoint last_dir = unit(sub(end, path.data[path.len - 2]), ctx->axis);
  float inset = arrow_inset(ctx, edge.style);
  if (edge.arrow_start) {
    float trim = minf(inset, length(sub(path.data[1], start)) / 2);
    path.data[0] = add(start, mul(first_dir, trim));
  }
  if (edge.arrow_end) {
    float trim = minf(inset, length(sub(end, path.data[path.len - 2])) / 2);
    path.data[path.len - 1] = sub(end, mul(last_dir, trim));
  }
  if (ctx->o.routing == MM_ROUTING_COMPOUND_BALANCED) {
    points(ctx, MM_OP_STROKE_POLYLINE, MM_ROLE_EDGE_STROKE, path, line_width(ctx, edge.style), edge.style);
  } else {
    rounded_route(ctx, path, edge.style);
  }
  if (edge.arrow_start) arrow(ctx, start, mul(first_dir, -1), edge.style);
  if (edge.arrow_end) arrow(ctx, end, last_dir, edge.style);
  return true;
}

static MMPoint orthogonal_port(Emitter *ctx, int endpoint, MMPoint center, MMPoint direction) {
  if (endpoint >= 0) {
    NodeBox box = ctx->l->nodes.data[endpoint];
    return clip_node(ctx, endpoint, add(center, mul(direction, box.w + box.h)));
  }
  ClusterBox box = ctx->l->clusters.data[-endpoint - 1];
  MMPoint middle = {box.x + box.w / 2, box.y + box.h / 2};
  return add(middle, mul(direction, ctx->vertical ? box.h / 2 : box.w / 2));
}

static bool orthogonal_edge(Emitter *ctx, EdgeRoute r, Edge edge) {
  Arena *arena = ctx->arena;
  PointVec path = {0};
  size_t last = r.waypoints.len - 1;
  MMPoint a = r.waypoints.data[0], b = r.waypoints.data[last];
  MMPoint direction = mul(ctx->axis, dot(sub(r.waypoints.data[1], a), ctx->axis) < 0 ? -1 : 1);
  MMPoint end_direction = mul(ctx->axis, dot(sub(b, r.waypoints.data[last - 1]), ctx->axis) < 0 ? -1 : 1);
  MMPoint start = orthogonal_port(ctx, edge.from, a, direction);
  MMPoint end = orthogonal_port(ctx, edge.to, b, mul(end_direction, -1));
  if (dot(sub(end, start), direction) <= 1e-4f) return false;
  size_t first = 0, final = last - 1;
  /* A cluster boundary may lie several ranks beyond its representative
   * vertex. Skip intermediate waypoints inside that endpoint's boundary. */
  if (edge.from < 0) {
    while (first < final && dot(sub(r.waypoints.data[first + 1], start), direction) <= 0) first++;
  }
  if (edge.to < 0) {
    while (final > first && dot(sub(r.waypoints.data[final], end), direction) >= 0) final--;
  }
  route_point(arena, &path, start);
  for (size_t i = first; i <= final; i++) {
    MMPoint p = i == first ? start : r.waypoints.data[i];
    MMPoint q = i == final ? end : r.waypoints.data[i + 1];
    MMPoint channel = r.channels.data[i];
    if (ctx->vertical) {
      float y = maxf(minf(p.y, q.y), minf(maxf(p.y, q.y), channel.y));
      if ((edge.from < 0 && i == first) || (edge.to < 0 && i == final)) {
        if (y == p.y || y == q.y) y = (p.y + q.y) / 2;
      }
      route_point(arena, &path, (MMPoint){p.x, y});
      route_point(arena, &path, (MMPoint){q.x, y});
    } else {
      float x = maxf(minf(p.x, q.x), minf(maxf(p.x, q.x), channel.x));
      if ((edge.from < 0 && i == first) || (edge.to < 0 && i == final)) {
        if (x == p.x || x == q.x) x = (p.x + q.x) / 2;
      }
      route_point(arena, &path, (MMPoint){x, p.y});
      route_point(arena, &path, (MMPoint){x, q.y});
    }
    route_point(arena, &path, q);
  }
  return emit_rounded_path(ctx, path, edge);
}

/* Monotone breadth interpolation lets Classic Curves pass through reserved
 * label waypoints without restarting an S-curve at every intermediate rank. */
static float classic_slope(Emitter *ctx, PointVec path, size_t i) {
  if (!i || i + 1 >= path.len) return 0;
  MMPoint a = sub(path.data[i], path.data[i - 1]);
  MMPoint b = sub(path.data[i + 1], path.data[i]);
  float ra = dot(a, ctx->axis), rb = dot(b, ctx->axis);
  if (fabsf(ra) < 1e-4f || fabsf(rb) < 1e-4f || ra * rb <= 0) return 0;
  MMPoint breadth = breadth_dir(ctx);
  float m1 = dot(a, breadth) / ra, m2 = dot(b, breadth) / rb;
  if (m1 * m2 <= 0) return 0;
  return 2 * m1 * m2 / (m1 + m2);
}

static void edge(Emitter *ctx, size_t e) {
  Arena *arena = ctx->arena;
  const EdgeRoute r = ctx->l->edges.data[e];
  const Edge edge = ctx->g->edges.data[e];
  if (!r.drawn || edge.invisible) return;
  if (r.self_loop) { self_loop(ctx, e); return; }
  if (r.waypoints.len < 2) return;
  if (r.perimeter) {
    PointVec path = {0};
    for (size_t i = 0; i < r.waypoints.len; i++) route_point(arena, &path, r.waypoints.data[i]);
    emit_rounded_path(ctx, path, edge);
    return;
  }
  bool cluster_endpoint = edge.from < 0 || edge.to < 0;
  if ((orthogonal_routing(ctx->o) || (compound_layout(ctx->o) && cluster_endpoint)) &&
      (compound_layout(ctx->o) || !cluster_endpoint) &&
      r.channels.len == r.waypoints.len - 1 && orthogonal_edge(ctx, r, edge)) return;
  PointVec q = {0};
  V_COPY(arena, q, r.waypoints);
  size_t m = q.len - 1;
  MMPoint start = clip(ctx, edge.from, q.data[0], q.data[1]);
  MMPoint end = clip(ctx, edge.to, q.data[m], q.data[m - 1]);
  q.data[0] = start;
  q.data[m] = end;
  int style = edge.style;
  MMPoint end_dir = segment_tangent(ctx, q.data[m - 1], q.data[m]);
  MMPoint start_dir = mul(segment_tangent(ctx, q.data[0], q.data[1]), -1);
  if (edge.arrow_end) q.data[m] = sub(end, mul(end_dir, arrow_inset(ctx, style)));
  if (edge.arrow_start) q.data[0] = sub(start, mul(start_dir, arrow_inset(ctx, style)));
  PointVec pts = {0};
  V_RESERVE(arena, pts, 1 + 3 * m);
  V_PUSH(arena, pts, q.data[0]);
  for (size_t i = 0; i < m; i++) {
    MMPoint a = q.data[i], b = q.data[i + 1];
    float t = dot(sub(b, a), ctx->axis);
    MMPoint c1, c2;
    if (fabsf(t) > 1 && ctx->o.routing == MM_ROUTING_COMPOUND_CURVED) {
      MMPoint breadth = breadth_dir(ctx);
      c1 = add(a, add(mul(ctx->axis, t / 3), mul(breadth, classic_slope(ctx, q, i) * t / 3)));
      c2 = sub(b, add(mul(ctx->axis, t / 3), mul(breadth, classic_slope(ctx, q, i + 1) * t / 3)));
    } else if (fabsf(t) > 1) {
      c1 = add(a, mul(ctx->axis, t / 2));
      c2 = sub(b, mul(ctx->axis, t / 2));
    } else {
      c1 = add(a, mul(sub(b, a), 1.0f / 3));
      c2 = add(a, mul(sub(b, a), 2.0f / 3));
    }
    V_PUSH(arena, pts, c1);
    V_PUSH(arena, pts, c2);
    V_PUSH(arena, pts, b);
  }
  points(ctx, MM_OP_STROKE_CUBIC, MM_ROLE_EDGE_STROKE, pts, line_width(ctx, style), style);
  if (edge.arrow_end) arrow(ctx, end, end_dir, style);
  if (edge.arrow_start) arrow(ctx, start, start_dir, style);
}

static MMPoint breadth_dir(Emitter *ctx) { return ctx->vertical ? (MMPoint){1, 0} : (MMPoint){0, 1}; }

static MMPoint rank_dir(Emitter *ctx) { return ctx->vertical ? (MMPoint){0, 1} : (MMPoint){1, 0}; }

static void self_loop(Emitter *ctx, size_t e) {
  const Edge edge = ctx->g->edges.data[e];
  const NodeBox nb = ctx->l->nodes.data[edge.from];
  MMPoint c = {nb.cx, nb.cy};
  MMPoint B = breadth_dir(ctx), R = rank_dir(ctx);
  float hb = ctx->vertical ? nb.w / 2 : nb.h / 2;
  float hd = ctx->vertical ? nb.h / 2 : nb.w / 2;
  float L = ctx->l->self_loop_size;
  MMPoint start = clip_node(ctx, edge.from, add(c, sub(mul(B, hb * 2), mul(R, hd * 0.8f))));
  MMPoint end = clip_node(ctx, edge.from, add(c, add(mul(B, hb * 2), mul(R, hd * 0.8f))));
  MMPoint c1 = add(start, sub(mul(B, L * 1.4f), mul(R, L * 0.3f)));
  MMPoint c2 = add(end, add(mul(B, L * 1.4f), mul(R, L * 0.3f)));
  int style = edge.style;
  MMPoint dir = unit(sub(end, c2), mul(B, -1));
  MMPoint tail = edge.arrow_end ? sub(end, mul(dir, arrow_inset(ctx, style))) : end;
  points(ctx, MM_OP_STROKE_CUBIC, MM_ROLE_EDGE_STROKE, POINT_VIEW(start, c1, c2, tail), line_width(ctx, style), style);
  if (edge.arrow_end) arrow(ctx, end, dir, style);
}

static void edge_label(Emitter *ctx, size_t e) {
  const EdgeRoute r = ctx->l->edges.data[e];
  if (!r.drawn || !r.has_label) return;
  float cx = r.label_cx, cy = r.label_cy;
  if (r.self_loop) {
    const NodeBox nb = ctx->l->nodes.data[ctx->g->edges.data[e].from];
    MMPoint B = breadth_dir(ctx);
    float hb = ctx->vertical ? nb.w / 2 : nb.h / 2;
    float lb = ctx->vertical ? r.label_w : r.label_h;
    MMPoint p = add((MMPoint){nb.cx, nb.cy}, mul(B, hb + ctx->l->self_loop_size * 1.2f + lb / 2 + 2 * ctx->s));
    cx = p.x;
    cy = p.y;
  }
  float w = r.label_w, h = r.label_h;
  rect(ctx, MM_OP_FILL_ROUNDED_RECT, MM_ROLE_EDGE_LABEL_BG, cx - w / 2, cy - h / 2, w, h, minf(h / 2, 6 * ctx->s), 0, MM_STROKE_SOLID);
  float tw = w - 2 * edge_label_pad_x(ctx->o), th = h - 2 * edge_label_pad_y(ctx->o);
  text(ctx, MM_ROLE_EDGE_LABEL_TEXT, ctx->g->edges.data[e].label, cx - tw / 2, cy - th / 2, tw, th, ctx->o.edge_label_font_size, MM_ALIGN_CENTER);
}

static void node(Emitter *ctx, size_t n) {
  Arena *arena = ctx->arena;
  const Node node = ctx->g->nodes.data[n];
  const NodeBox nb = ctx->l->nodes.data[n];
  int fill = node.accent ? MM_ROLE_ACCENT_FILL : MM_ROLE_NODE_FILL;
  int stroke = node.accent ? MM_ROLE_ACCENT_STROKE : MM_ROLE_NODE_STROKE;
  int ink = node.accent ? MM_ROLE_ACCENT_TEXT : MM_ROLE_NODE_TEXT;
  float lw = (node.accent ? 1.25f : 1.0f) * ctx->s;
  float x0 = nb.cx - nb.w / 2, y0 = nb.cy - nb.h / 2, w = nb.w, h = nb.h;
  float text_shift = 0;
  switch (node.shape) {
    case Rect:
    case Rounded:
    case Stadium: {
      float rect_radius = ctx->o.routing == MM_ROUTING_COMPOUND_BALANCED ? 0 :
                          (ctx->o.routing == MM_ROUTING_ORTHOGONAL || ctx->o.routing == MM_ROUTING_COMPOUND ? 7 : 4);
      float radius = node.shape == Rect ? rect_radius * ctx->s : node.shape == Rounded ? 10 * ctx->s : h / 2;
      if (node.shape == Rounded) radius = minf(radius, h / 2 - 1);
      rect(ctx, MM_OP_FILL_ROUNDED_RECT, fill, x0, y0, w, h, radius, 0, MM_STROKE_SOLID);
      rect(ctx, MM_OP_STROKE_ROUNDED_RECT, stroke, x0, y0, w, h, radius, lw, MM_STROKE_SOLID);
      break;
    }
    case Subroutine: {
      float inset = 8 * ctx->s;
      rect(ctx, MM_OP_FILL_ROUNDED_RECT, fill, x0, y0, w, h, 2 * ctx->s, 0, MM_STROKE_SOLID);
      rect(ctx, MM_OP_STROKE_ROUNDED_RECT, stroke, x0, y0, w, h, 2 * ctx->s, lw, MM_STROKE_SOLID);
      points(ctx, MM_OP_STROKE_POLYLINE, stroke, POINT_VIEW({x0 + inset, y0}, {x0 + inset, y0 + h}), lw, MM_STROKE_SOLID);
      points(ctx, MM_OP_STROKE_POLYLINE, stroke, POINT_VIEW({x0 + w - inset, y0}, {x0 + w - inset, y0 + h}), lw, MM_STROKE_SOLID);
      break;
    }
    case Diamond: {
      PointVec p = POINT_VIEW({nb.cx, y0}, {x0 + w, nb.cy}, {nb.cx, y0 + h}, {x0, nb.cy});
      points(ctx, MM_OP_FILL_POLYGON, fill, p, 0, MM_STROKE_SOLID);
      points(ctx, MM_OP_STROKE_POLYGON, stroke, p, lw, MM_STROKE_SOLID);
      break;
    }
    case Hexagon: {
      float i = h / 4;
      PointVec p = POINT_VIEW({x0 + i, y0}, {x0 + w - i, y0}, {x0 + w, nb.cy},
                                {x0 + w - i, y0 + h}, {x0 + i, y0 + h}, {x0, nb.cy});
      points(ctx, MM_OP_FILL_POLYGON, fill, p, 0, MM_STROKE_SOLID);
      points(ctx, MM_OP_STROKE_POLYGON, stroke, p, lw, MM_STROKE_SOLID);
      break;
    }
    case Circle:
      rect(ctx, MM_OP_FILL_ELLIPSE, fill, x0, y0, w, h, 0, 0, MM_STROKE_SOLID);
      rect(ctx, MM_OP_STROKE_ELLIPSE, stroke, x0, y0, w, h, 0, lw, MM_STROKE_SOLID);
      break;
    case Cylinder: {
      float ry = minf(maxf(w * 0.1f, 4 * ctx->s), 10 * ctx->s);
      float rx = w / 2;
      const int steps = 12;
      PointVec p = {0};
      V_RESERVE(arena, p, 2 * (steps + 1));
      for (int k = 0; k <= steps; k++) {
        float a = kPi - kPi * (float)k / steps;
        V_PUSH(arena, p, (MMPoint){nb.cx + rx * cosf(a), y0 + ry - ry * sinf(a)});
      }
      for (int k = 0; k <= steps; k++) {
        float a = kPi * (float)k / steps;
        V_PUSH(arena, p, (MMPoint){nb.cx + rx * cosf(a), y0 + h - ry + ry * sinf(a)});
      }
      points(ctx, MM_OP_FILL_POLYGON, fill, p, 0, MM_STROKE_SOLID);
      points(ctx, MM_OP_STROKE_POLYGON, stroke, p, lw, MM_STROKE_SOLID);
      rect(ctx, MM_OP_STROKE_ELLIPSE, stroke, x0, y0, w, 2 * ry, 0, lw, MM_STROKE_SOLID);
      text_shift = ry / 2;
      break;
    }
  }
  text(ctx, ink, node.label, nb.cx - nb.text_w / 2, nb.cy - nb.text_h / 2 + text_shift, nb.text_w, nb.text_h, ctx->o.font_size, MM_ALIGN_CENTER);
}

static void finish(Emitter *ctx) {
  Arena *arena = ctx->arena;
  Bounds bounds = {0};
  for (size_t i_c = 0; i_c < ctx->dl->commands.len; i_c++) {
    MMCommand c = ctx->dl->commands.data[i_c];
    if (c.point_count > 0) {
      for (uint32_t i = 0; i < c.point_count; i++) {
        const MMPoint p = ctx->dl->points.data[c.point_off + i];
        include(&bounds, p.x, p.y);
      }
    } else {
      float grow = c.line_width / 2;
      include(&bounds, c.x - grow, c.y - grow);
      include(&bounds, c.x + c.w + grow, c.y + c.h + grow);
    }
  }
  float pad = ctx->o.padding;
  float dx = pad - bounds.min_x, dy = pad - bounds.min_y;
  for (size_t i_c = 0; i_c < ctx->dl->commands.len; i_c++) {
    MMCommand *c = &ctx->dl->commands.data[i_c];
    if (c->point_count == 0) {
      c->x = finite_or(c->x + dx, 0);
      c->y = finite_or(c->y + dy, 0);
    }
  }
  for (size_t i_p = 0; i_p < ctx->dl->points.len; i_p++) {
    MMPoint *p = &ctx->dl->points.data[i_p];
    p->x = finite_or(p->x + dx, 0);
    p->y = finite_or(p->y + dy, 0);
  }
  float w = finite_or(bounds.max_x - bounds.min_x + 2 * pad, 2 * pad);
  float h = finite_or(bounds.max_y - bounds.min_y + 2 * pad, 2 * pad);
  ctx->dl->bounds = (MMRect){0, 0, w, h};
  MMCommand surface = command(ctx, MM_OP_FILL_ROUNDED_RECT, MM_ROLE_SURFACE);
  surface.w = w;
  surface.h = h;
  V_RESERVE(arena, ctx->dl->commands, ctx->dl->commands.len + 1);
  if (ctx->dl->commands.len) memmove(ctx->dl->commands.data + 1, ctx->dl->commands.data, ctx->dl->commands.len * sizeof(MMCommand));
  ctx->dl->commands.data[0] = surface;
  ctx->dl->commands.len++;
}

void emit(Arena *arena, const Graph *g, const Layout *l, Options o, MMDrawList *dl) {
  Emitter ctx = {.arena = arena, .g = g, .l = l, .o = o, .dl = dl, .s = o.scale, .pad = 10 * o.scale};
    switch (l->direction) {
      case BT:
        ctx.axis = (MMPoint){0, -1};
        break;
      case LR:
        ctx.axis = (MMPoint){1, 0};
        break;
      case RL:
        ctx.axis = (MMPoint){-1, 0};
        break;
      default:
        ctx.axis = (MMPoint){0, 1};
        break;
    }
    ctx.vertical = l->direction == TB || l->direction == BT;
  run(&ctx);
}
