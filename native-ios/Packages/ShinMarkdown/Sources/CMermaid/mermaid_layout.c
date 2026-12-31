// Sugiyama layout: cycle breaking, longest-path layering with dummy
// vertices, barycentre crossing reduction, coordinate assignment and
// subgraph boxes. Works in an internal frame where y is the rank axis and
// x the breadth axis, then maps to the requested direction.

#include "mermaid_internal.h"

typedef struct {
  float key;
  int id;
} PathEntry;
VECTOR(PathEntryVec, PathEntry);

static bool path_less(PathEntryVec a, PathEntryVec b) {
  size_t n = a.len < b.len ? a.len : b.len;
  for (size_t i = 0; i < n; i++) {
    if (a.data[i].key != b.data[i].key) return a.data[i].key < b.data[i].key;
    if (a.data[i].id != b.data[i].id) return a.data[i].id < b.data[i].id;
  }
  return a.len < b.len;
}

typedef struct {
  int layer;
  float b, d, rx;
  int node;
  int leaf;
  bool labeled;
  float x, y;
  int pos;
  float bary;
  IntVec up, down;
  PathEntryVec path;
} Vertex;
VECTOR(VertexVec, Vertex);

typedef struct {
  float l, r, t, b;
  bool valid;
} Box;
VECTOR(BoxVec, Box);

/* A small set of tracks per inter-layer gap keeps overlapping lateral runs
 * apart without widening the diagram or changing node placement. */
typedef struct { float left, right; bool used; } ChannelTrack;
typedef struct { ChannelTrack track[5]; } ChannelGap;

typedef struct {
  int u, v, edge;
  bool reversed, perimeter;
  IntVec chain;
  int label_vertex;
} DagEdge;
VECTOR(DagEdgeVec, DagEdge);
typedef struct { int first; size_t second; } Pair;
VECTOR(PairVec, Pair);
typedef struct { PathEntryVec path; Box box; bool cluster; } Element;
VECTOR(ElementVec, Element);

static void node_size(Node n, TextSize t, Options o, float *width, float *height) {
  float w, h;
  float px = o.node_padding_x, py = o.node_padding_y, s = o.scale;
  float min_w = 2 * o.font_size;
  switch (n.shape) {
    case Diamond:
      w = t.w / 0.6f + px;
      h = t.h / 0.4f + py;
      break;
    case Circle: {
      float dia = sqrtf(t.w * t.w + t.h * t.h) + 2 * py;
      w = h = fmaxf(dia, min_w);
      *width = w; *height = h;
      return;
    }
    case Stadium:
      h = t.h + 2 * py;
      w = t.w + 2 * px + h * 0.5f;
      break;
    case Subroutine:
      h = t.h + 2 * py;
      w = t.w + 2 * px + 16 * s;
      break;
    case Hexagon:
      h = t.h + 2 * py;
      w = t.w + 2 * px + h * 0.5f;
      break;
    case Cylinder: {
      w = fmaxf(t.w + 2 * px, min_w);
      float ry = fminf(fmaxf(w * 0.1f, 4 * s), 10 * s);
      h = t.h + 2 * py + 2 * ry;
      *width = w; *height = h;
      return;
    }
    default:
      w = t.w + 2 * px;
      h = t.h + 2 * py;
      break;
  }
  w = fmaxf(w, min_w);
  h = fmaxf(h, o.font_size + 2 * py);
  *width = w; *height = h;
}

static TextSize sane(TextSize t) {
  if (!isfinite(t.w) || t.w < 0) t.w = 0;
  if (!isfinite(t.h) || t.h < 0) t.h = 0;
  return t;
}

typedef struct {
  Arena *arena;
  const Graph *g;
  Options o;
  Layout *out;
  bool vertical;
  float pad;
  DagEdgeVec dag;
  IntVec rank;
  VertexVec vertices;
  IntVecVec layers, chains;
  IntVec first_layer, last_layer;
  FloatVec start_off, end_off, end_extra;
  FloatVec layer_top, layer_bottom;
  FloatVec cluster_key;
  BoxVec boxes;
  IntVecVec cluster_vertices;
  FloatVec label_w, label_h;
  float total_y;
} LayoutBuilder;

static void reverse_ints(IntVec v) {
  for (size_t i = 0; i < v.len / 2; ++i) {
    int t = v.data[i]; v.data[i] = v.data[v.len - i - 1]; v.data[v.len - i - 1] = t;
  }
}
static void reverse_points(PointVec v) {
  for (size_t i = 0; i < v.len / 2; ++i) {
    MMPoint t = v.data[i]; v.data[i] = v.data[v.len - i - 1]; v.data[v.len - i - 1] = t;
  }
}
static bool vertex_less(void *ctx, int a, int b) {
  LayoutBuilder *builder = ctx;
  return path_less(builder->vertices.data[a].path, builder->vertices.data[b].path);
}
static bool parent_less(void *ctx, int a, int b) {
  LayoutBuilder *builder = ctx;
  return builder->chains.data[a].len > builder->chains.data[b].len;
}
static bool element_less(void *ctx, int a, int b) {
  ElementVec *elements = ctx;
  return path_less(elements->data[a].path, elements->data[b].path);
}
static void add_box(Box *box, Box b) {
  if (!box->valid) { *box = b; box->valid = true; return; }
  box->l = minf(box->l, b.l); box->r = maxf(box->r, b.r);
  box->t = minf(box->t, b.t); box->b = maxf(box->b, b.b);
}
static float consider(ElementVec elements, IntVec order, FloatVec off, Element ej,
                      size_t i, float gap, float running, float need) {
  Element ei = elements.data[order.data[i]];
  if (!(ei.box.t < ej.box.b && ej.box.t < ei.box.b)) return need;
  return maxf(need, ei.box.r + off.data[i] + gap - (ej.box.l + running));
}

static void run(LayoutBuilder *builder);
static bool header_start(LayoutBuilder *builder);
static bool header_end(LayoutBuilder *builder);
static bool header_breadth(LayoutBuilder *builder);
static void measure(LayoutBuilder *builder);
static void build_dag(LayoutBuilder *builder);
static void break_cycles(LayoutBuilder *builder);
static int dag_from(DagEdge d);
static int dag_to(DagEdge d);
static void rank(LayoutBuilder *builder);
static void rank_compound(LayoutBuilder *builder);
static int lca(LayoutBuilder *builder, int a, int b);
static int endpoint_cluster(LayoutBuilder *builder, int endpoint);
static void build_vertices(LayoutBuilder *builder);
static void initial_order(LayoutBuilder *builder);
static float normalized(LayoutBuilder *builder, int v);
static void compute_cluster_keys(LayoutBuilder *builder);
static void build_path(LayoutBuilder *builder, int v);
static void sort_layer(LayoutBuilder *builder, int layer);
static void barycentres(LayoutBuilder *builder, int layer, bool from_up);
static void order(LayoutBuilder *builder);
static void cluster_spans(LayoutBuilder *builder);
static bool cluster_live(LayoutBuilder *builder, size_t c);
static void compute_offsets(LayoutBuilder *builder);
static void place_layers(LayoutBuilder *builder);
static float cluster_top(LayoutBuilder *builder, size_t c);
static float cluster_bottom(LayoutBuilder *builder, size_t c);
static void assign_y(LayoutBuilder *builder);
static float gap_between(LayoutBuilder *builder, Vertex a, Vertex b);
static float separation(LayoutBuilder *builder, int a, int b);
static void place_layer(LayoutBuilder *builder, IntVec layer, FloatVec desired);
static void assign_x(LayoutBuilder *builder);
static void compact_cluster_rows(LayoutBuilder *builder);
static void align_simple_links(LayoutBuilder *builder);
static void align_cluster_connections(LayoutBuilder *builder);
static void straighten_dummy_chains(LayoutBuilder *builder);
static Box vertex_box(LayoutBuilder *builder, int i);
static void compute_boxes(LayoutBuilder *builder);
static PathEntryVec cluster_path(LayoutBuilder *builder, int c);
static bool prefix_of(PathEntryVec prefix, PathEntryVec path);
static void separate_level(LayoutBuilder *builder, int parent);
static void separate_clusters(LayoutBuilder *builder);
static MMPoint map(LayoutBuilder *builder, float x, float y);
static void finish(LayoutBuilder *builder);
static void compute_boxes_if_needed(LayoutBuilder *builder);

static void run(LayoutBuilder *builder) {
  builder->out->direction = builder->g->direction;
  builder->out->self_loop_size = 22 * builder->o.scale;
  builder->pad = 10 * builder->o.scale;
  measure(builder);
  build_dag(builder);
  break_cycles(builder);
  if (compound_layout(builder->o) && builder->g->clusters.len) rank_compound(builder);
  else rank(builder);
  build_vertices(builder);
  if (builder->vertices.len) {
    order(builder);
    assign_y(builder);
    assign_x(builder);
    if (compound_layout(builder->o)) {
      compact_cluster_rows(builder);
      if (builder->o.routing == MM_ROUTING_COMPOUND) align_simple_links(builder);
      if (builder->o.routing != MM_ROUTING_COMPOUND_BALANCED) align_cluster_connections(builder);
      else if (builder->g->clusters.len) compute_boxes(builder);
    }
    if (orthogonal_routing(builder->o)) straighten_dummy_chains(builder);
    separate_clusters(builder);
  }
  finish(builder);
}

static bool header_start(LayoutBuilder *builder) { return builder->g->direction == TB; }

static bool header_end(LayoutBuilder *builder) { return builder->g->direction == BT; }

static bool header_breadth(LayoutBuilder *builder) { return !builder->vertical; }

static void measure(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  V_FILL(arena, builder->out->nodes, builder->g->nodes.len, (NodeBox){0});
  for (size_t i = 0; i < builder->g->nodes.len; i++) {
    TextSize t = sane(measure_text(builder->o, builder->g->nodes.data[i].label, builder->o.font_size, builder->o.max_label_width));
    NodeBox *nb = &builder->out->nodes.data[i];
    nb->text_w = t.w;
    nb->text_h = t.h;
    node_size(builder->g->nodes.data[i], t, builder->o, &nb->w, &nb->h);
  }
  V_FILL(arena, builder->out->clusters, builder->g->clusters.len, (ClusterBox){0});
  for (size_t c = 0; c < builder->g->clusters.len; c++) {
    if (!builder->g->clusters.data[c].present || !builder->g->clusters.data[c].title.len) continue;
    TextSize t = sane(measure_text(builder->o, builder->g->clusters.data[c].title, builder->o.title_font_size, 0));
    builder->out->clusters.data[c].title_w = t.w;
    builder->out->clusters.data[c].title_h = t.h;
  }
  V_FILL(arena, builder->label_w, builder->g->edges.len, 0);
  V_FILL(arena, builder->label_h, builder->g->edges.len, 0);
  V_FILL(arena, builder->out->edges, builder->g->edges.len, (EdgeRoute){0});
  for (size_t e = 0; e < builder->g->edges.len; e++) {
    const Edge edge = builder->g->edges.data[e];
    if (!edge.label.len || edge.invisible) continue;
    TextSize t = sane(measure_text(builder->o, edge.label, builder->o.edge_label_font_size, builder->o.max_label_width));
    builder->label_w.data[e] = t.w;
    builder->label_h.data[e] = t.h;
    builder->out->edges.data[e].has_label = true;
    builder->out->edges.data[e].label_w = t.w + 2 * edge_label_pad_x(builder->o);
    builder->out->edges.data[e].label_h = t.h + 2 * edge_label_pad_y(builder->o);
  }
}

static void build_dag(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t C = builder->g->clusters.len;
  IntVec first = {0};
  V_FILL(arena, first, C, -1);
  IntVec last = {0};
  V_FILL(arena, last, C, -1);
  for (size_t i = 0; i < builder->g->nodes.len; i++) {
    for (int c = builder->g->nodes.data[i].cluster; c >= 0; c = builder->g->clusters.data[c].parent) {
      if (first.data[c] < 0) first.data[c] = (int)i;
      last.data[c] = (int)i;
    }
  }
  for (size_t e = 0; e < builder->g->edges.len; e++) {
    const Edge edge = builder->g->edges.data[e];
    int u = edge.from >= 0 ? edge.from : last.data[-edge.from - 1];
    int v = edge.to >= 0 ? edge.to : first.data[-edge.to - 1];
    EdgeRoute *route = &builder->out->edges.data[e];
    route->from = edge.from;
    route->to = edge.to;
    if (u < 0 || v < 0) continue;
    if (u == v) {
      if (edge.from >= 0 && edge.from == edge.to && !edge.invisible) {
        route->drawn = true;
        route->self_loop = true;
      }
      continue;
    }
    DagEdge d = {.label_vertex = -1};
    d.u = u;
    d.v = v;
    d.edge = (int)e;
    V_PUSH(arena, builder->dag, d);
  }
}

static void break_cycles(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t N = builder->g->nodes.len;
  IntVecVec outs = {0};
  V_FILL(arena, outs, N, (IntVec){0});
  for (size_t k = 0; k < builder->dag.len; k++) V_PUSH(arena, outs.data[builder->dag.data[k].u], (int)k);
  IntVec state = {0};
  V_FILL(arena, state, N, 0);
  PairVec stack = {0};
  for (size_t root = 0; root < N; root++) {
    if (state.data[root]) continue;
    state.data[root] = 1;
    V_PUSH(arena, stack, (Pair){(int)root, 0});
    while (stack.len) {
      Pair *top = &stack.data[stack.len - 1];
      int n = top->first;
      if (top->second < outs.data[n].len) {
        int k = outs.data[n].data[top->second++];
        int w = builder->dag.data[k].v;
        if (state.data[w] == 1) {
          builder->dag.data[k].reversed = true;
        } else if (state.data[w] == 0) {
          state.data[w] = 1;
          V_PUSH(arena, stack, (Pair){w, 0});
        }
      } else {
        state.data[n] = 2;
        stack.len--;
      }
    }
  }
}

static int dag_from(DagEdge d) { return d.reversed ? d.v : d.u; }

static int dag_to(DagEdge d) { return d.reversed ? d.u : d.v; }

static void rank(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t N = builder->g->nodes.len;
  IntVecVec outs = {0};
  V_FILL(arena, outs, N, (IntVec){0});
  IntVec indeg = {0};
  V_FILL(arena, indeg, N, 0);
  for (size_t k = 0; k < builder->dag.len; k++) {
    V_PUSH(arena, outs.data[dag_from(builder->dag.data[k])], dag_to(builder->dag.data[k]));
    indeg.data[dag_to(builder->dag.data[k])]++;
  }
  IntVec remaining = {0};
  V_COPY(arena, remaining, indeg);
  IntVec topo = {0};
  V_RESERVE(arena, topo, N);
  for (size_t i = 0; i < N; i++) {
    if (remaining.data[i] == 0) V_PUSH(arena, topo, (int)i);
  }
  V_FILL(arena, builder->rank, N, 0);
  for (size_t h = 0; h < topo.len; h++) {
    int n = topo.data[h];
    for (size_t range_w = 0; range_w < outs.data[n].len; range_w++) {
      int w = outs.data[n].data[range_w];
      builder->rank.data[w] = maxi(builder->rank.data[w], builder->rank.data[n] + 1);
      if (--remaining.data[w] == 0) V_PUSH(arena, topo, w);
    }
  }
  for (size_t h = topo.len; h-- > 0;) {
    int n = topo.data[h];
    if (indeg.data[n] != 0 || !outs.data[n].len) continue;
    int best = builder->rank.data[outs.data[n].data[0]];
    for (size_t range_w = 0; range_w < outs.data[n].len; range_w++) {
      int w = outs.data[n].data[range_w];
    best = mini(best, builder->rank.data[w]);
    }
    builder->rank.data[n] = maxi(builder->rank.data[n], best - 1);
  }
  int lowest = 0;
  for (size_t i = 0; i < N; i++) lowest = i == 0 ? builder->rank.data[i] : mini(lowest, builder->rank.data[i]);
  for (size_t i = 0; i < N; i++) builder->rank.data[i] -= lowest;
}

/* Rank children within their own container first. At the next level a
 * container occupies one contiguous interval, weighted by its internal depth.
 * Feedback across containers is broken at that level, leaving internal ranks
 * independent of external paths that would otherwise stretch the container. */
typedef struct {
  int parent, depth, span, offset, indegree, state;
  IntVec children, outgoing;
} RankUnit;

static void rank_compound(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  int N = (int)builder->g->nodes.len, C = (int)builder->g->clusters.len;
  int root = N + C;
  RankUnit *units = arena_alloc(arena, (size_t)root + 1, sizeof *units);
  memset(units, 0, ((size_t)root + 1) * sizeof *units);
  for (int c = 0; c < C; c++) {
    int id = N + c;
    int parent = builder->g->clusters.data[c].parent;
    units[id].parent = parent < 0 ? root : N + parent;
    units[id].depth = units[units[id].parent].depth + 1;
    V_PUSH(arena, units[units[id].parent].children, id);
  }
  for (int n = 0; n < N; n++) {
    int parent = builder->g->nodes.data[n].cluster;
    units[n].parent = parent < 0 ? root : N + parent;
    units[n].depth = units[units[n].parent].depth + 1;
    units[n].span = 1;
    V_PUSH(arena, units[units[n].parent].children, n);
  }
  Pair *ends = arena_alloc(arena, builder->dag.len, sizeof *ends);
  for (size_t e = 0; e < builder->dag.len; e++) {
    int a = dag_from(builder->dag.data[e]), b = dag_to(builder->dag.data[e]);
    while (units[a].parent != units[b].parent) {
      if (units[a].depth >= units[b].depth) a = units[a].parent;
      else b = units[b].parent;
    }
    ends[e] = (Pair){a, (size_t)b};
    V_PUSH(arena, units[a].outgoing, (int)e);
  }
  /* Every edge in this quotient graph connects siblings. Reorient DFS
   * back-edges before ranking the individual sibling graphs. */
  PairVec stack = {0};
  for (int u = 0; u < root; u++) {
    if (units[u].state) continue;
    units[u].state = 1;
    V_PUSH(arena, stack, (Pair){u, 0});
    while (stack.len) {
      Pair *top = &stack.data[stack.len - 1];
      RankUnit *unit = &units[top->first];
      if (top->second == unit->outgoing.len) {
        unit->state = 2;
        stack.len--;
        continue;
      }
      int e = unit->outgoing.data[top->second++];
      int v = (int)ends[e].second;
      if (units[v].state == 1) {
        builder->dag.data[e].reversed = !builder->dag.data[e].reversed;
        ends[e] = (Pair){v, (size_t)top->first};
      } else if (!units[v].state) {
        units[v].state = 1;
        V_PUSH(arena, stack, (Pair){v, 0});
      }
    }
  }
  for (int u = 0; u < root; u++) units[u].outgoing.len = 0;
  for (size_t e = 0; e < builder->dag.len; e++) {
    V_PUSH(arena, units[ends[e].first].outgoing, (int)e);
    units[ends[e].second].indegree++;
  }
  IntVec queue = {0};
  /* Cluster parents are created before their children. Process them in
   * reverse order, followed by the root. */
  for (int step = C - 1; step >= -1; step--) {
    int p = step < 0 ? root : N + step;
    IntVec children = units[p].children;
    queue.len = 0;
    for (size_t i = 0; i < children.len; i++) {
      int u = children.data[i];
      if (!units[u].indegree) V_PUSH(arena, queue, u);
    }
    for (size_t h = 0; h < queue.len; h++) {
      int u = queue.data[h];
      int end = units[u].offset + units[u].span;
      units[p].span = maxi(units[p].span, end);
      for (size_t i = 0; i < units[u].outgoing.len; i++) {
        int e = units[u].outgoing.data[i];
        int v = (int)ends[e].second;
        units[v].offset = maxi(units[v].offset, end);
        if (--units[v].indegree == 0) V_PUSH(arena, queue, v);
      }
    }
    /* Keep independent siblings aligned with the flow where possible. */
    for (size_t h = queue.len; h-- > 0;) {
      int u = queue.data[h];
      if (!units[u].outgoing.len) continue;
      int latest = units[p].span;
      for (size_t i = 0; i < units[u].outgoing.len; i++) {
        int v = (int)ends[units[u].outgoing.data[i]].second;
        latest = mini(latest, units[v].offset);
      }
      units[u].offset = maxi(units[u].offset, latest - units[u].span);
    }
  }
  V_FILL(arena, builder->rank, (size_t)N, 0);
  for (int n = 0; n < N; n++) {
    for (int u = n; u != root; u = units[u].parent) builder->rank.data[n] += units[u].offset;
  }
}

static int lca(LayoutBuilder *builder, int a, int b) {
  if (a < 0 || b < 0) return -1;
  const IntVec ca = builder->chains.data[a];
  const IntVec cb = builder->chains.data[b];
  int result = -1;
  for (size_t i = 0; i < ca.len && i < cb.len && ca.data[i] == cb.data[i]; i++) result = ca.data[i];
  return result;
}

static int endpoint_cluster(LayoutBuilder *builder, int endpoint) { return endpoint >= 0 ? builder->g->nodes.data[endpoint].cluster : -endpoint - 1; }

static void build_vertices(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t N = builder->g->nodes.len, C = builder->g->clusters.len;
  V_FILL(arena, builder->chains, C, (IntVec){0});
  for (size_t c = 0; c < C; c++) {
    IntVec chain = {0};
    for (int a = (int)c; a >= 0; a = builder->g->clusters.data[a].parent) V_PUSH(arena, chain, a);
    reverse_ints(chain);
    builder->chains.data[c] = chain;
  }
  V_FILL(arena, builder->vertices, N, (Vertex){.node = -1, .leaf = -1});
  float loop = builder->out->self_loop_size;
  for (size_t i = 0; i < N; i++) {
    Vertex *v = &builder->vertices.data[i];
    v->node = (int)i;
    v->layer = 2 * builder->rank.data[i];
    v->leaf = builder->g->nodes.data[i].cluster;
    const NodeBox nb = builder->out->nodes.data[i];
    v->b = builder->vertical ? nb.w : nb.h;
    v->d = builder->vertical ? nb.h : nb.w;
  }
  for (size_t e = 0; e < builder->g->edges.len; e++) {
    const EdgeRoute route = builder->out->edges.data[e];
    if (!route.self_loop) continue;
    Vertex *v = &builder->vertices.data[builder->g->edges.data[e].from];
    float extra = loop * 1.2f;
    if (route.has_label) extra += (builder->vertical ? route.label_w : route.label_h) + 4 * builder->o.scale;
    v->rx = maxf(v->rx, extra);
  }
  for (size_t range_d = 0; range_d < builder->dag.len; range_d++) {
    DagEdge *d = &builder->dag.data[range_d];
    int a = dag_from((*d)), b = dag_to((*d));
    int span = builder->vertices.data[b].layer - builder->vertices.data[a].layer;
    const Edge edge = builder->g->edges.data[d->edge];
    int leaf = lca(builder, endpoint_cluster(builder, edge.from), endpoint_cluster(builder, edge.to));
    if (compound_layout(builder->o) && d->reversed && leaf < 0 &&
        edge.from >= 0 && edge.to >= 0 && !edge.invisible) {
      d->perimeter = true;
      continue;
    }
    int count = span - 1;
    int label_index = -1;
    if (builder->out->edges.data[d->edge].has_label && count > 0) {
      label_index = (count - 1) / 2;
      if ((builder->vertices.data[a].layer + 1 + label_index) % 2 == 0 && label_index > 0) label_index--;
    }
    V_PUSH(arena, d->chain, a);
    for (int k = 0; k < count; k++) {
      Vertex dummy = {.node = -1, .leaf = -1};
      dummy.layer = builder->vertices.data[a].layer + 1 + k;
      dummy.leaf = leaf;
      if (k == label_index) {
        const EdgeRoute route = builder->out->edges.data[d->edge];
        dummy.labeled = true;
        dummy.b = builder->vertical ? route.label_w : route.label_h;
        dummy.d = builder->vertical ? route.label_h : route.label_w;
        d->label_vertex = (int)builder->vertices.len;
      }
      V_PUSH(arena, d->chain, (int)builder->vertices.len);
      V_PUSH(arena, builder->vertices, dummy);
    }
    V_PUSH(arena, d->chain, b);
    for (size_t k = 0; k + 1 < d->chain.len; k++) {
      V_PUSH(arena, builder->vertices.data[d->chain.data[k]].down, d->chain.data[k + 1]);
      V_PUSH(arena, builder->vertices.data[d->chain.data[k + 1]].up, d->chain.data[k]);
    }
  }
  int max_layer = 0;
  for (size_t range_v = 0; range_v < builder->vertices.len; range_v++) {
    Vertex v = builder->vertices.data[range_v];
    max_layer = maxi(max_layer, v.layer);
    }
  V_FILL(arena, builder->layers, !builder->vertices.len ? 0 : max_layer + 1, (IntVec){0});
  V_FILL(arena, builder->cluster_vertices, C, (IntVec){0});
  for (size_t i = 0; i < builder->vertices.len; i++) {
    if (builder->vertices.data[i].leaf >= 0) V_PUSH(arena, builder->cluster_vertices.data[builder->vertices.data[i].leaf], (int)i);
  }
}

static void initial_order(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  CharVec seen = {0};
  V_FILL(arena, seen, builder->vertices.len, 0);
  IntVec stack = {0};
  for (size_t start = 0; start < builder->vertices.len + builder->g->nodes.len; start++) {
    if (start < builder->g->nodes.len && builder->vertices.data[start].up.len) continue;
    if (start >= builder->g->nodes.len && seen.data[start - builder->g->nodes.len]) continue;
    int first = start < builder->g->nodes.len ? (int)start : (int)(start - builder->g->nodes.len);
    V_PUSH(arena, stack, first);
    while (stack.len) {
      int v = stack.data[stack.len - 1];
      stack.len--;
      if (seen.data[v]) continue;
      seen.data[v] = 1;
      V_PUSH(arena, builder->layers.data[builder->vertices.data[v].layer], v);
      const IntVec down = builder->vertices.data[v].down;
      for (size_t k = down.len; k-- > 0;) {
        if (!seen.data[down.data[k]]) V_PUSH(arena, stack, down.data[k]);
      }
    }
  }
  for (size_t range_layer = 0; range_layer < builder->layers.len; range_layer++) {
    IntVec layer = builder->layers.data[range_layer];
    for (size_t p = 0; p < layer.len; p++) builder->vertices.data[layer.data[p]].pos = (int)p;
  }
}

static float normalized(LayoutBuilder *builder, int v) {
  const Vertex x = builder->vertices.data[v];
  return (x.pos + 0.5f) / (float)builder->layers.data[x.layer].len;
}

static void compute_cluster_keys(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t C = builder->g->clusters.len;
  V_FILL(arena, builder->cluster_key, C, 0);
  if (C == 0) return;
  IntVec count = {0};
  V_FILL(arena, count, C, 0);
  for (size_t v = 0; v < builder->vertices.len; v++) {
    if (builder->vertices.data[v].leaf < 0) continue;
    float p = normalized(builder, (int)v);
    for (size_t range_c = 0; range_c < builder->chains.data[builder->vertices.data[v].leaf].len; range_c++) {
      int c = builder->chains.data[builder->vertices.data[v].leaf].data[range_c];
      builder->cluster_key.data[c] += p;
      count.data[c]++;
    }
  }
  for (size_t c = 0; c < C; c++) {
    if (count.data[c]) builder->cluster_key.data[c] /= (float)count.data[c];
  }
}

static void build_path(LayoutBuilder *builder, int v) {
  Arena *arena = builder->arena;
  Vertex *x = &builder->vertices.data[v];
  x->path.len = 0;
  if (x->leaf >= 0) {
    for (size_t range_c = 0; range_c < builder->chains.data[x->leaf].len; range_c++) {
      int c = builder->chains.data[x->leaf].data[range_c];
    V_PUSH(arena, x->path, (PathEntry){builder->cluster_key.data[c], c});
    }
  }
  V_PUSH(arena, x->path, (PathEntry){x->bary, -(v + 1)});
}

static void sort_layer(LayoutBuilder *builder, int layer) {
  Arena *arena = builder->arena;
  IntVec l = builder->layers.data[layer];
  for (size_t range_v = 0; range_v < l.len; range_v++) {
    int v = l.data[range_v];
    build_path(builder, v);
    }
  stable_sort(arena, l, vertex_less, builder);
  for (size_t p = 0; p < l.len; p++) builder->vertices.data[l.data[p]].pos = (int)p;
}

static void barycentres(LayoutBuilder *builder, int layer, bool from_up) {
  for (size_t range_v = 0; range_v < builder->layers.data[layer].len; range_v++) {
    int v = builder->layers.data[layer].data[range_v];
    const IntVec n = from_up ? builder->vertices.data[v].up : builder->vertices.data[v].down;
    if (!n.len) {
      builder->vertices.data[v].bary = normalized(builder, v);
      continue;
    }
    float sum = 0;
    for (size_t range_w = 0; range_w < n.len; range_w++) {
      int w = n.data[range_w];
    sum += normalized(builder, w);
    }
    builder->vertices.data[v].bary = sum / (float)n.len;
  }
}

static void order(LayoutBuilder *builder) {
  initial_order(builder);
  int L = (int)builder->layers.len;
  /* Balanced ranks retain the traversal/model order of sibling branches;
   * the other modes reorder siblings to minimize crossings. */
  int sweeps = builder->o.routing == MM_ROUTING_COMPOUND_BALANCED ? 0 : 4;
  for (int sweep = 0; sweep < sweeps; sweep++) {
    compute_cluster_keys(builder);
    if (sweep % 2 == 0) {
      for (int l = 1; l < L; l++) {
        barycentres(builder, l, true);
        sort_layer(builder, l);
      }
    } else {
      for (int l = L - 2; l >= 0; l--) {
        barycentres(builder, l, false);
        sort_layer(builder, l);
      }
    }
  }
  compute_cluster_keys(builder);
  for (int l = 0; l < L; l++) {
    for (size_t range_v = 0; range_v < builder->layers.data[l].len; range_v++) {
      int v = builder->layers.data[l].data[range_v];
    builder->vertices.data[v].bary = normalized(builder, v);
    }
    sort_layer(builder, l);
  }
}

static void cluster_spans(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t C = builder->g->clusters.len;
  V_FILL(arena, builder->first_layer, C, -1);
  V_FILL(arena, builder->last_layer, C, -1);
  for (size_t i = 0; i < builder->g->nodes.len; i++) {
    for (int c = builder->g->nodes.data[i].cluster; c >= 0; c = builder->g->clusters.data[c].parent) {
      int l = builder->vertices.data[i].layer;
      if (builder->first_layer.data[c] < 0 || l < builder->first_layer.data[c]) builder->first_layer.data[c] = l;
      if (builder->last_layer.data[c] < 0 || l > builder->last_layer.data[c]) builder->last_layer.data[c] = l;
    }
  }
}

static bool cluster_live(LayoutBuilder *builder, size_t c) { return builder->g->clusters.data[c].present && builder->first_layer.data[c] >= 0; }

static void compute_offsets(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t C = builder->g->clusters.len;
  V_FILL(arena, builder->start_off, C, 0);
  V_FILL(arena, builder->end_off, C, 0);
  for (size_t c = C; c-- > 0;) {
    if (!cluster_live(builder, c)) continue;
    float title = builder->out->clusters.data[c].title_h;
    float inner_start = 0, inner_end = 0;
    for (size_t range_child = 0; range_child < builder->g->clusters.data[c].children.len; range_child++) {
      int child = builder->g->clusters.data[c].children.data[range_child];
      if (!cluster_live(builder, child)) continue;
      if (builder->first_layer.data[child] == builder->first_layer.data[c]) inner_start = maxf(inner_start, builder->start_off.data[child]);
      if (builder->last_layer.data[child] == builder->last_layer.data[c]) inner_end = maxf(inner_end, builder->end_off.data[child]);
    }
    builder->start_off.data[c] = (header_start(builder) ? 2 * builder->pad + title : builder->pad) + inner_start;
    builder->end_off.data[c] = (header_end(builder) ? 2 * builder->pad + title : builder->pad) + builder->end_extra.data[c] + inner_end;
  }
}

static void place_layers(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  compute_offsets(builder);
  size_t L = builder->layers.len, C = builder->g->clusters.len;
  FloatVec depth = {0};
  V_FILL(arena, depth, L, 0);
  FloatVec above = {0};
  V_FILL(arena, above, L, 0);
  FloatVec below = {0};
  V_FILL(arena, below, L, 0);
  for (size_t l = 0; l < L; l++) {
    for (size_t range_v = 0; range_v < builder->layers.data[l].len; range_v++) {
      int v = builder->layers.data[l].data[range_v];
    depth.data[l] = maxf(depth.data[l], builder->vertices.data[v].d);
    }
  }
  for (size_t c = 0; c < C; c++) {
    if (!cluster_live(builder, c)) continue;
    above.data[builder->first_layer.data[c]] = maxf(above.data[builder->first_layer.data[c]], builder->start_off.data[c]);
    below.data[builder->last_layer.data[c]] = maxf(below.data[builder->last_layer.data[c]], builder->end_off.data[c]);
  }
  V_FILL(arena, builder->layer_top, L, 0);
  V_FILL(arena, builder->layer_bottom, L, 0);
  float y = above.data[0];
  for (size_t l = 0; l < L; l++) {
    if (l > 0) y = builder->layer_bottom.data[l - 1] + below.data[l - 1] + builder->o.rank_gap / 2 + above.data[l];
    builder->layer_top.data[l] = y;
    builder->layer_bottom.data[l] = y + depth.data[l];
  }
  builder->total_y = builder->layer_bottom.data[L - 1] + below.data[L - 1];
  for (size_t range_v = 0; range_v < builder->vertices.len; range_v++) {
    Vertex *v = &builder->vertices.data[range_v]; v->y = builder->layer_top.data[v->layer] + depth.data[v->layer] / 2; }
}

static float cluster_top(LayoutBuilder *builder, size_t c) { return builder->layer_top.data[builder->first_layer.data[c]] - builder->start_off.data[c]; }

static float cluster_bottom(LayoutBuilder *builder, size_t c) { return builder->layer_bottom.data[builder->last_layer.data[c]] + builder->end_off.data[c]; }

static void assign_y(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  cluster_spans(builder);
  V_FILL(arena, builder->end_extra, builder->g->clusters.len, 0);
  place_layers(builder);
  if (!header_breadth(builder)) return;
  for (int round = 0; round < 3; round++) {
    bool changed = false;
    for (size_t c = 0; c < builder->g->clusters.len; c++) {
      if (!cluster_live(builder, c)) continue;
      float need = builder->out->clusters.data[c].title_w + 2 * builder->pad;
      float have = cluster_bottom(builder, c) - cluster_top(builder, c);
      if (have + 0.01f < need) {
        builder->end_extra.data[c] += need - have;
        changed = true;
      }
    }
    if (!changed) break;
    place_layers(builder);
  }
}

static float gap_between(LayoutBuilder *builder, Vertex a, Vertex b) {
  bool ra = a.node >= 0, rb = b.node >= 0;
  if (ra && rb) return builder->o.node_gap;
  if (!ra && !rb && !a.labeled && !b.labeled) return builder->o.node_gap / 4;
  return builder->o.node_gap / 2;
}

static float separation(LayoutBuilder *builder, int a, int b) {
  const Vertex va = builder->vertices.data[a];
  const Vertex vb = builder->vertices.data[b];
  return va.b / 2 + va.rx + vb.b / 2 + gap_between(builder, va, vb);
}

static void place_layer(LayoutBuilder *builder, IntVec layer, FloatVec desired) {
  Arena *arena = builder->arena;
  size_t n = layer.len;
  if (n == 0) return;
  FloatVec left = {0};
  V_FILL(arena, left, n, 0);
  FloatVec right = {0};
  V_FILL(arena, right, n, 0);
  left.data[0] = desired.data[0];
  for (size_t i = 1; i < n; i++) left.data[i] = maxf(desired.data[i], left.data[i - 1] + separation(builder, layer.data[i - 1], layer.data[i]));
  right.data[n - 1] = desired.data[n - 1];
  for (size_t i = n - 1; i-- > 0;) right.data[i] = minf(desired.data[i], right.data[i + 1] - separation(builder, layer.data[i], layer.data[i + 1]));
  for (size_t i = 0; i < n; i++) builder->vertices.data[layer.data[i]].x = (left.data[i] + right.data[i]) / 2;
}

static void assign_x(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  bool balanced = builder->o.routing == MM_ROUTING_COMPOUND_BALANCED;
  for (size_t range_layer = 0; range_layer < builder->layers.len; range_layer++) {
    IntVec layer = builder->layers.data[range_layer];
    float x = 0;
    float real_min = INFINITY, real_max = -INFINITY;
    for (size_t i = 0; i < layer.len; i++) {
      if (i > 0) x += separation(builder, layer.data[i - 1], layer.data[i]);
      Vertex *v = &builder->vertices.data[layer.data[i]];
      v->x = x;
      if (v->node >= 0) {
        real_min = minf(real_min, x - v->b / 2);
        real_max = maxf(real_max, x + v->b / 2);
      }
    }
    float mid = balanced && real_min <= real_max ? (real_min + real_max) / 2 : x / 2;
    for (size_t range_v = 0; range_v < layer.len; range_v++) {
      int v = layer.data[range_v];
    builder->vertices.data[v].x -= mid;
    }
  }
  int L = (int)builder->layers.len;
  FloatVec desired = {0};
  for (int pass = 0; pass < 8; pass++) {
    bool down = pass % 2 == 0;
    bool both = pass >= 6;
    for (int k = 0; k < L; k++) {
      int l = down ? k : L - 1 - k;
      const IntVec layer = builder->layers.data[l];
      /* In the balanced mode, keep actual rows centered on the diagram
       * axis. Only the routing-only layers follow adjacent node coordinates. */
      if (balanced && l % 2 == 0) {
        bool has_node = false;
        for (size_t i = 0; i < layer.len; i++) {
          if (builder->vertices.data[layer.data[i]].node >= 0) { has_node = true; break; }
        }
        if (has_node) continue;
      }
      V_FILL(arena, desired, layer.len, 0);
      for (size_t i = 0; i < layer.len; i++) {
        const Vertex v = builder->vertices.data[layer.data[i]];
        float sum = 0;
        int count = 0;
        if (down || both) {
          for (size_t range_w = 0; range_w < v.up.len; range_w++) {
            int w = v.up.data[range_w];
            sum += builder->vertices.data[w].x;
            count++;
          }
        }
        if (!down || both) {
          for (size_t range_w = 0; range_w < v.down.len; range_w++) {
            int w = v.down.data[range_w];
            sum += builder->vertices.data[w].x;
            count++;
          }
        }
        desired.data[i] = count ? sum / (float)count : v.x;
      }
      place_layer(builder, layer, desired);
    }
  }
}

/* External edges should not pull disconnected siblings far apart inside a
 * compound box. Pack contiguous rows of its direct children around their
 * existing center while preserving their layer order and reserved widths. */
static void compact_cluster_rows(LayoutBuilder *builder) {
  for (size_t l = 0; l < builder->layers.len; l++) {
    IntVec layer = builder->layers.data[l];
    for (size_t first = 0; first < layer.len;) {
      int leaf = builder->vertices.data[layer.data[first]].leaf;
      size_t end = first + 1;
      while (end < layer.len && builder->vertices.data[layer.data[end]].leaf == leaf) end++;
      if (leaf >= 0 && end - first > 1) {
        float span = 0;
        for (size_t i = first + 1; i < end; i++) {
          span += separation(builder, layer.data[i - 1], layer.data[i]);
        }
        float left = builder->vertices.data[layer.data[first]].x;
        float right = builder->vertices.data[layer.data[end - 1]].x;
        float x = (left + right - span) / 2;
        for (size_t i = first; i < end; i++) {
          if (i > first) x += separation(builder, layer.data[i - 1], layer.data[i]);
          builder->vertices.data[layer.data[i]].x = x;
        }
      }
      first = end;
    }
  }
}

static void align_vertex(LayoutBuilder *builder, int id, float x) {
  Vertex *v = &builder->vertices.data[id];
  IntVec layer = builder->layers.data[v->layer];
  float lower = -INFINITY, upper = INFINITY;
  if (v->pos > 0) {
    int left = layer.data[v->pos - 1];
    lower = builder->vertices.data[left].x + separation(builder, left, id);
  }
  if ((size_t)v->pos + 1 < layer.len) {
    int right = layer.data[v->pos + 1];
    upper = builder->vertices.data[right].x - separation(builder, id, right);
  }
  if (lower <= upper) v->x = maxf(lower, minf(upper, x));
}

/* Give uninterrupted forward chains a straight axis without disturbing
 * sibling order, branch centering or the minimum space between nodes. */
static void align_simple_links(LayoutBuilder *builder) {
  for (size_t l = 0; l < builder->layers.len; l++) {
    IntVec layer = builder->layers.data[l];
    for (size_t i = 0; i < layer.len; i++) {
      Vertex v = builder->vertices.data[layer.data[i]];
      if (v.down.len != 1) continue;
      int next = v.down.data[0];
      Vertex child = builder->vertices.data[next];
      if (child.up.len == 1 && v.leaf == child.leaf) align_vertex(builder, next, v.x);
    }
  }
}

static float cluster_center_x(LayoutBuilder *builder, int endpoint, float fallback) {
  if (endpoint >= 0) return fallback;
  int c = -endpoint - 1;
  if ((size_t)c >= builder->boxes.len || !builder->boxes.data[c].valid) return fallback;
  Box box = builder->boxes.data[c];
  return (box.l + box.r) / 2;
}

/* A direct edge to a cluster is incident to the cluster's outside port,
 * rather than to the first/last node used to represent it during ranking. */
static void align_cluster_connections(LayoutBuilder *builder) {
  if (!builder->g->clusters.len) return;
  compute_boxes(builder);
  for (size_t e = 0; e < builder->dag.len; e++) {
    DagEdge d = builder->dag.data[e];
    Edge edge = builder->g->edges.data[d.edge];
    if ((edge.from < 0) == (edge.to < 0) || d.chain.len < 2 || edge.invisible) continue;
    bool cluster_at_start = (edge.from < 0) != d.reversed;
    int endpoint = edge.from < 0 ? edge.from : edge.to;
    float x = cluster_center_x(builder, endpoint, 0);
    int current = d.chain.data[cluster_at_start ? 1 : d.chain.len - 2];
    while (true) {
      Vertex v = builder->vertices.data[current];
      if (v.leaf >= 0) break;
      IntVec toward = cluster_at_start ? v.up : v.down;
      IntVec away = cluster_at_start ? v.down : v.up;
      if (toward.len != 1) break;
      align_vertex(builder, current, x);
      if (away.len != 1) break;
      current = away.data[0];
    }
  }
}

/* Align an edge's dummy vertices on one trunk wherever layer spacing permits.
 * Prefer an endpoint coordinate to eliminate an otherwise unnecessary bend. */
static void straighten_dummy_chains(LayoutBuilder *builder) {
  for (size_t e = 0; e < builder->dag.len; e++) {
    IntVec chain = builder->dag.data[e].chain;
    if (chain.len < 3) continue;
    float lower = -INFINITY, upper = INFINITY;
    float sum = 0;
    for (size_t i = 1; i + 1 < chain.len; i++) {
      int id = chain.data[i];
      Vertex v = builder->vertices.data[id];
      IntVec layer = builder->layers.data[v.layer];
      if (v.pos > 0) {
        int left = layer.data[v.pos - 1];
        lower = maxf(lower, builder->vertices.data[left].x + separation(builder, left, id));
      }
      if ((size_t)v.pos + 1 < layer.len) {
        int right = layer.data[v.pos + 1];
        upper = minf(upper, builder->vertices.data[right].x - separation(builder, id, right));
      }
      sum += v.x;
    }
    if (lower > upper) continue;
    float center = sum / (float)(chain.len - 2);
    float a = builder->vertices.data[chain.data[0]].x;
    float b = builder->vertices.data[chain.data[chain.len - 1]].x;
    if (compound_layout(builder->o)) {
      DagEdge d = builder->dag.data[e];
      Edge edge = builder->g->edges.data[d.edge];
      a = cluster_center_x(builder, d.reversed ? edge.to : edge.from, a);
      b = cluster_center_x(builder, d.reversed ? edge.from : edge.to, b);
    }
    float x = maxf(lower, minf(upper, center));
    bool a_fits = a >= lower && a <= upper;
    bool b_fits = b >= lower && b <= upper;
    if (a_fits && (!b_fits || fabsf(a - center) < fabsf(b - center))) x = a;
    else if (b_fits) x = b;
    for (size_t i = 1; i + 1 < chain.len; i++) builder->vertices.data[chain.data[i]].x = x;
  }
}

static Box vertex_box(LayoutBuilder *builder, int i) {
  const Vertex v = builder->vertices.data[i];
  Box b = {0};
  b.l = v.x - v.b / 2;
  b.r = v.x + v.b / 2 + v.rx;
  b.t = v.y - v.d / 2;
  b.b = v.y + v.d / 2;
  b.valid = true;
  return b;
}

static void compute_boxes(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t C = builder->g->clusters.len;
  V_FILL(arena, builder->boxes, C, (Box){0});
  for (size_t c = C; c-- > 0;) {
    if (!cluster_live(builder, c)) continue;
    Box box = {0};
    for (size_t range_v = 0; range_v < builder->cluster_vertices.data[c].len; range_v++) {
      int v = builder->cluster_vertices.data[c].data[range_v];
    add_box(&box, vertex_box(builder, v));
    }
    for (size_t range_child = 0; range_child < builder->g->clusters.data[c].children.len; range_child++) {
      int child = builder->g->clusters.data[c].children.data[range_child];
      if (builder->boxes.data[child].valid) add_box(&box, builder->boxes.data[child]);
    }
    if (!box.valid) continue;
    box.l -= builder->pad + (header_breadth(builder) ? builder->pad + builder->out->clusters.data[c].title_h : 0);
    box.r += builder->pad;
    box.t = minf(box.t, cluster_top(builder, c));
    box.b = maxf(box.b, cluster_bottom(builder, c));
    if (builder->vertical) box.r = maxf(box.r, box.l + builder->out->clusters.data[c].title_w + 2 * builder->pad);
    builder->boxes.data[c] = box;
  }
}

static PathEntryVec cluster_path(LayoutBuilder *builder, int c) {
  Arena *arena = builder->arena;
  PathEntryVec p = {0};
  if (c < 0) return p;
  for (size_t range_a = 0; range_a < builder->chains.data[c].len; range_a++) {
    int a = builder->chains.data[c].data[range_a];
    V_PUSH(arena, p, (PathEntry){builder->cluster_key.data[a], a});
    }
  return p;
}

static bool prefix_of(PathEntryVec prefix, PathEntryVec path) {
  if (prefix.len > path.len) return false;
  for (size_t i = 0; i < prefix.len; i++) {
    if (prefix.data[i].id != path.data[i].id) return false;
  }
  return true;
}

static void separate_level(LayoutBuilder *builder, int parent) {
  Arena *arena = builder->arena;
  ElementVec elements = {0};
  IntVec elem_of_cluster = {0};
  V_FILL(arena, elem_of_cluster, builder->g->clusters.len, -1);
  IntVec elem_of_vertex = {0};
  V_FILL(arena, elem_of_vertex, builder->vertices.len, -1);
  IntVec children = {0};
  IntVec roots = {0};
  if (parent >= 0) {
    children = builder->g->clusters.data[parent].children;
  } else {
    for (size_t c = 0; c < builder->g->clusters.len; c++) {
      if (builder->g->clusters.data[c].parent < 0) V_PUSH(arena, roots, (int)c);
    }
    children = roots;
  }
  for (size_t range_c = 0; range_c < children.len; range_c++) {
    int c = children.data[range_c];
    if (!cluster_live(builder, c) || !builder->boxes.data[c].valid) continue;
    Element e = {0};
    e.path = cluster_path(builder, c);
    e.box = builder->boxes.data[c];
    e.cluster = true;
    V_PUSH(arena, elements, e);
  }
  if (!elements.len) return;
  for (size_t v = 0; v < builder->vertices.len; v++) {
    if (builder->vertices.data[v].leaf != parent) continue;
    Element e = {0};
    e.path = builder->vertices.data[v].path;
    e.box = vertex_box(builder, (int)v);
    V_PUSH(arena, elements, e);
  }
  IntVec order = {0};
  V_FILL(arena, order, elements.len, 0);
  for (size_t i = 0; i < order.len; i++) order.data[i] = (int)i;
  stable_sort(arena, order, element_less, &elements);
  IntVec rank = {0};
  V_FILL(arena, rank, elements.len, 0);
  for (size_t i = 0; i < order.len; i++) rank.data[order.data[i]] = (int)i;
  float gap = builder->o.node_gap / 2;
  FloatVec off = {0};
  V_FILL(arena, off, elements.len, 0);
  float running = 0;
  SizeVec clusters_seen = {0};
  bool compact = compound_layout(builder->o);
  IntVec layer_previous = {0};
  if (compact) V_FILL(arena, layer_previous, builder->layers.len, -1);
  for (size_t j = 0; j < order.len; j++) {
    const Element ej = elements.data[order.data[j]];
    float need = 0;
    float base = compact ? 0 : running;
    if (ej.cluster) {
      for (size_t i = 0; i < j; i++) {
        need = consider(elements, order, off, ej, i, gap, base, need);
      }
      V_PUSH(arena, clusters_seen, j);
    } else {
      for (size_t range_i = 0; range_i < clusters_seen.len; range_i++) {
        size_t i = clusters_seen.data[range_i];
        need = consider(elements, order, off, ej, i, gap, base, need);
      }
      if (compact) {
        int v = -ej.path.data[ej.path.len - 1].id - 1;
        int layer = builder->vertices.data[v].layer;
        int previous = layer_previous.data[layer];
        if (previous >= 0) need = consider(elements, order, off, ej, (size_t)previous, gap, base, need);
        layer_previous.data[layer] = (int)j;
      }
    }
    off.data[j] = base + maxf(0, need);
    running = maxf(running, off.data[j]);
  }
  if (running <= 0) return;
  for (size_t i = 0; i < elements.len; i++) {
    if (elements.data[i].cluster) elem_of_cluster.data[elements.data[i].path.data[elements.data[i].path.len - 1].id] = rank.data[i];
  }
  size_t depth = parent >= 0 ? builder->chains.data[parent].len : 0;
  PathEntryVec parent_path = cluster_path(builder, parent);
  for (size_t i = 0; i < elements.len; i++) {
    if (!elements.data[i].cluster) elem_of_vertex.data[-elements.data[i].path.data[elements.data[i].path.len - 1].id - 1] = rank.data[i];
  }
  for (size_t v = 0; v < builder->vertices.len; v++) {
    Vertex *x = &builder->vertices.data[v];
    if (elem_of_vertex.data[v] >= 0) {
      x->x += off.data[elem_of_vertex.data[v]];
      continue;
    }
    if (prefix_of(parent_path, x->path) && x->path.len > depth + 1) {
      int child = x->path.data[depth].id;
      if (elem_of_cluster.data[child] >= 0) x->x += off.data[elem_of_cluster.data[child]];
      continue;
    }
    if (!compact && parent >= 0 && path_less(parent_path, x->path) && !prefix_of(parent_path, x->path)) x->x += running;
  }
}

static void separate_clusters(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  size_t C = builder->g->clusters.len;
  if (C == 0) return;
  for (size_t range_layer = 0; range_layer < builder->layers.len; range_layer++) {
    IntVec layer = builder->layers.data[range_layer];
    for (size_t range_v = 0; range_v < layer.len; range_v++) {
      int v = layer.data[range_v];
    build_path(builder, v);
    }
  }
  IntVec parents = {0};
  for (size_t c = 0; c < C; c++) {
    if (cluster_live(builder, c) && builder->g->clusters.data[c].children.len) V_PUSH(arena, parents, (int)c);
  }
  stable_sort(arena, parents, parent_less, builder);
  compute_boxes(builder);
  for (size_t range_p = 0; range_p < parents.len; range_p++) {
    int p = parents.data[range_p];
    separate_level(builder, p);
    compute_boxes(builder);
  }
  separate_level(builder, -1);
  compute_boxes(builder);
}

static MMPoint map(LayoutBuilder *builder, float x, float y) {
  switch (builder->g->direction) {
    case BT:
      return (MMPoint){x, builder->total_y - y};
    case LR:
      return (MMPoint){y, x};
    case RL:
      return (MMPoint){builder->total_y - y, x};
    default:
      return (MMPoint){x, y};
  }
}

static float channel_y(LayoutBuilder *builder, ChannelGap *gap, Vertex a, Vertex b) {
  float top = builder->layer_bottom.data[a.layer];
  float bottom = builder->layer_top.data[b.layer];
  float center = (top + bottom) / 2;
  float left = minf(a.x, b.x), right = maxf(a.x, b.x);
  if (right - left < 1e-4f) return center;
  const int offsets[] = {0, -1, 1, -2, 2};
  for (size_t i = 0; i < 5; i++) {
    ChannelTrack *track = &gap->track[i];
    if (track->used && left < track->right && right > track->left) continue;
    track->left = track->used ? minf(track->left, left) : left;
    track->right = track->used ? maxf(track->right, right) : right;
    track->used = true;
    return center + offsets[i] * minf(6 * builder->o.scale, (bottom - top) / 6);
  }
  return center;
}

typedef struct {
  int count, labels;
  float source_sum, label_half, lane;
  bool assigned;
} FeedbackLane;

static float allocate_feedback_lane(LayoutBuilder *builder, Box bounds, float source_sum,
                                    float target, int count, float label_half,
                                    float *left_space, float *right_space) {
  float clearance = maxf(12 * builder->o.scale, label_half + 6 * builder->o.scale);
  float left = bounds.l - *left_space - clearance;
  float right = bounds.r + *right_space + clearance;
  float cost_left = source_sum + target - (count + 1) * left;
  float cost_right = (count + 1) * right - source_sum - target;
  float space = clearance + label_half + 8 * builder->o.scale;
  if (cost_left <= cost_right) {
    *left_space += space;
    return left;
  }
  *right_space += space;
  return right;
}

static void perimeter_route(LayoutBuilder *builder, DagEdge d, Box bounds, FeedbackLane *group,
                            float *left_space, float *right_space) {
  Arena *arena = builder->arena;
  EdgeRoute *route = &builder->out->edges.data[d.edge];
  Vertex source = builder->vertices.data[d.u], target = builder->vertices.data[d.v];
  float gap = builder->o.rank_gap / 2;
  float below = builder->layer_bottom.data[source.layer];
  float above = builder->layer_top.data[target.layer];
  float exit = below + gap / 2;
  float entry = above - gap / 2;
  if ((size_t)source.layer + 1 < builder->layers.len) {
    exit = (below + builder->layer_top.data[source.layer + 1]) / 2;
  }
  if (target.layer > 0) entry = (above + builder->layer_bottom.data[target.layer - 1]) / 2;
  float label_half = route->has_label ? (builder->vertical ? route->label_w : route->label_h) / 2 : 0;
  float lane;
  /* Returns with one common destination can share their trunk and entry.
   * Multiple labeled returns keep independent lanes so labels remain legible. */
  if (group->count > 1 && group->labels <= 1) {
    if (!group->assigned) {
      group->lane = allocate_feedback_lane(builder, bounds, group->source_sum, target.x,
                                           group->count, group->label_half, left_space, right_space);
      group->assigned = true;
    }
    lane = group->lane;
  } else {
    lane = allocate_feedback_lane(builder, bounds, source.x, target.x, 1, label_half, left_space, right_space);
  }
  MMPoint path[] = {
    {source.x, source.y + source.d / 2}, {source.x, exit},
    {lane, exit}, {lane, entry}, {target.x, entry},
    {target.x, target.y - target.d / 2}
  };
  for (size_t i = 0; i < sizeof path / sizeof *path; i++) {
    V_PUSH(arena, route->waypoints, map(builder, path[i].x, path[i].y));
  }
  MMPoint label = map(builder, lane, (entry + exit) / 2);
  route->label_cx = label.x;
  route->label_cy = label.y;
  route->perimeter = true;
}

static void finish(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  ChannelGap *gaps = NULL;
  if ((orthogonal_routing(builder->o) || compound_layout(builder->o)) && builder->layers.len > 1) {
    gaps = arena_alloc(arena, builder->layers.len - 1, sizeof *gaps);
    memset(gaps, 0, (builder->layers.len - 1) * sizeof *gaps);
  }
  for (size_t i = 0; i < builder->g->nodes.len && i < builder->vertices.len; i++) {
    MMPoint p = map(builder, builder->vertices.data[i].x, builder->vertices.data[i].y);
    builder->out->nodes.data[i].cx = p.x;
    builder->out->nodes.data[i].cy = p.y;
  }
  if (builder->boxes.len != builder->g->clusters.len) compute_boxes_if_needed(builder);
  for (size_t c = 0; c < builder->g->clusters.len; c++) {
    ClusterBox *cb = &builder->out->clusters.data[c];
    if (c >= builder->boxes.len || !builder->boxes.data[c].valid) {
      cb->w = cb->h = 0;
      continue;
    }
    const Box b = builder->boxes.data[c];
    MMPoint a = map(builder, b.l, b.t), z = map(builder, b.r, b.b);
    cb->x = minf(a.x, z.x);
    cb->y = minf(a.y, z.y);
    cb->w = fabsf(z.x - a.x);
    cb->h = fabsf(z.y - a.y);
  }
  Box perimeter_bounds = {0};
  FeedbackLane *feedback = NULL;
  if (compound_layout(builder->o)) {
    feedback = arena_alloc(arena, builder->g->nodes.len, sizeof *feedback);
    memset(feedback, 0, builder->g->nodes.len * sizeof *feedback);
    for (size_t v = 0; v < builder->vertices.len; v++) add_box(&perimeter_bounds, vertex_box(builder, (int)v));
    for (size_t c = 0; c < builder->boxes.len; c++) {
      if (builder->boxes.data[c].valid) add_box(&perimeter_bounds, builder->boxes.data[c]);
    }
    for (size_t i = 0; i < builder->dag.len; i++) {
      DagEdge d = builder->dag.data[i];
      if (!d.perimeter) continue;
      FeedbackLane *group = &feedback[d.v];
      EdgeRoute route = builder->out->edges.data[d.edge];
      group->count++;
      group->source_sum += builder->vertices.data[d.u].x;
      if (route.has_label) {
        group->labels++;
        group->label_half = maxf(group->label_half, (builder->vertical ? route.label_w : route.label_h) / 2);
      }
    }
  }
  float left_space = 0, right_space = 0;
  for (size_t range_d = 0; range_d < builder->dag.len; range_d++) {
    DagEdge d = builder->dag.data[range_d];
    EdgeRoute *route = &builder->out->edges.data[d.edge];
    if (builder->g->edges.data[d.edge].invisible) continue;
    route->drawn = true;
    route->waypoints.len = 0;
    if (d.perimeter) {
      perimeter_route(builder, d, perimeter_bounds, &feedback[d.v], &left_space, &right_space);
      continue;
    }
    for (size_t range_v = 0; range_v < d.chain.len; range_v++) {
      int v = d.chain.data[range_v];
    V_PUSH(arena, route->waypoints, map(builder, builder->vertices.data[v].x, builder->vertices.data[v].y));
    }
    if (gaps) {
      for (size_t i = 0; i + 1 < d.chain.len; i++) {
        Vertex a = builder->vertices.data[d.chain.data[i]];
        Vertex b = builder->vertices.data[d.chain.data[i + 1]];
        float channel = channel_y(builder, &gaps[a.layer], a, b);
        V_PUSH(arena, route->channels, map(builder, 0, channel));
      }
      if (d.reversed) reverse_points(route->channels);
    }
    if (d.reversed) reverse_points(route->waypoints);
    if (d.label_vertex >= 0) {
      MMPoint p = map(builder, builder->vertices.data[d.label_vertex].x, builder->vertices.data[d.label_vertex].y);
      route->label_cx = p.x;
      route->label_cy = p.y;
    } else if (route->has_label && route->waypoints.len >= 2) {
      const MMPoint a = route->waypoints.data[0];
      const MMPoint b = route->waypoints.data[route->waypoints.len - 1];
      route->label_cx = (a.x + b.x) / 2;
      route->label_cy = (a.y + b.y) / 2;
    }
  }
}

static void compute_boxes_if_needed(LayoutBuilder *builder) {
  Arena *arena = builder->arena;
  if (!builder->vertices.len || builder->first_layer.len != builder->g->clusters.len) {
    V_FILL(arena, builder->boxes, builder->g->clusters.len, (Box){0});
    return;
  }
  compute_boxes(builder);
}

void layout_graph(Arena *arena, const Graph *g, Options o, Layout *out) {
  LayoutBuilder builder = {.arena = arena, .g = g, .o = o, .out = out,
    .vertical = g->direction == TB || g->direction == BT};
  run(&builder);
}
