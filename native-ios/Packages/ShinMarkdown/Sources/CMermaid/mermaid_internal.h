// Internal C99 types for CMermaid. Not part of the public ABI.
#ifndef CMERMAID_INTERNAL_H
#define CMERMAID_INTERNAL_H

#include "cmermaid.h"
#include "mermaid_arena.h"
#include <math.h>

VECTOR(CommandVec, MMCommand);
VECTOR(PointVec, MMPoint);

struct MMDrawList {
  int32_t status;
  String error, unsupported_kind;
  MMRect bounds;
  CommandVec commands;
  PointVec points;
  String text;
  int32_t node_count, edge_count;
};

typedef enum { TB, BT, LR, RL } Direction;
typedef enum { Rect, Rounded, Stadium, Diamond, Circle, Subroutine, Cylinder, Hexagon } Shape;

typedef struct {
  String id, label;
  Shape shape;
  bool has_shape, styled, accent;
  int cluster;
  StringVec classes;
} Node;
VECTOR(NodeVec, Node);

typedef struct {
  int from, to, style;
  bool arrow_end, arrow_start, invisible;
  String label;
} Edge;
VECTOR(EdgeVec, Edge);

typedef struct {
  String id, title;
  int parent;
  bool present;
  IntVec children, nodes;
} Cluster;
VECTOR(ClusterVec, Cluster);

typedef struct {
  Direction direction;
  NodeVec nodes;
  EdgeVec edges;
  ClusterVec clusters;
} Graph;

typedef struct {
  int32_t status;
  String error, kind;
  Graph graph;
} ParseResult;

void parse(Arena *arena, const char *src, size_t len, ParseResult *out);

typedef struct {
  MMMeasureFn measure;
  void *measure_ctx;
  float font_size, edge_label_font_size, title_font_size, node_padding_x, node_padding_y;
  float rank_gap, node_gap, max_label_width, padding, scale;
  MMRouting routing;
} Options;

static inline bool compound_layout(Options o) {
  return o.routing == MM_ROUTING_COMPOUND || o.routing == MM_ROUTING_COMPOUND_CURVED ||
         o.routing == MM_ROUTING_COMPOUND_BALANCED;
}

static inline bool orthogonal_routing(Options o) {
  return o.routing == MM_ROUTING_ORTHOGONAL || o.routing == MM_ROUTING_COMPOUND ||
         o.routing == MM_ROUTING_COMPOUND_BALANCED;
}

Options resolve_options(const MMOptions *opts);
typedef struct { float w, h; } TextSize;
TextSize measure_text(Options o, String text, float font_size, float max_width);
float finite_or(float v, float fallback);

typedef struct { float cx, cy, w, h, text_w, text_h; } NodeBox;
VECTOR(NodeBoxVec, NodeBox);
typedef struct { float x, y, w, h, title_w, title_h; } ClusterBox;
VECTOR(ClusterBoxVec, ClusterBox);
typedef struct {
  bool drawn, self_loop, perimeter;
  int from, to;
  PointVec waypoints;
  PointVec channels;
  bool has_label;
  float label_cx, label_cy, label_w, label_h;
} EdgeRoute;
VECTOR(EdgeRouteVec, EdgeRoute);

typedef struct {
  Direction direction;
  NodeBoxVec nodes;
  ClusterBoxVec clusters;
  EdgeRouteVec edges;
  float self_loop_size;
} Layout;

void layout_graph(Arena *arena, const Graph *g, Options o, Layout *out);
void emit(Arena *arena, const Graph *g, const Layout *l, Options o, MMDrawList *dl);
float edge_label_pad_x(Options o);
float edge_label_pad_y(Options o);

static inline float minf(float a, float b) { return b < a ? b : a; }
static inline float maxf(float a, float b) { return a < b ? b : a; }
static inline int mini(int a, int b) { return b < a ? b : a; }
static inline int maxi(int a, int b) { return a < b ? b : a; }

#endif
