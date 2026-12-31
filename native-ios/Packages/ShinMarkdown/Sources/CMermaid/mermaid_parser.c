// Mermaid flowchart parser: source text -> Graph.
#include "mermaid_internal.h"
#include <stdio.h>

static const size_t kMaxSourceBytes = 1u << 20;
static const size_t kMaxNodes = 5000;
static const size_t kMaxEdges = 20000;
static const size_t kMaxClusters = 1000;

static const char *const kUnsupported[] = {
    "sequenceDiagram", "stateDiagram", "stateDiagram-v2", "classDiagram", "classDiagram-v2",
    "erDiagram", "gantt", "pie", "gitGraph", "mindmap",
    "timeline", "journey", "quadrantChart", "requirementDiagram", "C4Context",
    "C4Container", "C4Component", "C4Deployment", "C4Dynamic", "sankey-beta",
    "xychart-beta", "block-beta", "packet-beta", "kanban", "architecture-beta",
    "radar-beta", "zenuml", "info",
};

typedef struct { String text; int line; } Statement;
VECTOR(StatementVec, Statement);
typedef struct { String first, second; } Assignment;
VECTOR(AssignmentVec, Assignment);
typedef struct {
  Arena *arena;
  const char *src;
  size_t len;
  ParseResult *out;
  Graph *g;
  StatementVec statements;
  IntVec stack;
  HashMap node_index, accent_classes;
  AssignmentVec class_assignments;
  StringVec styled_ids;
  bool failed;
} Parser;

static bool is_space(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\f' || c == '\v'; }
static String trim(String s) {
  size_t a = 0, b = s.len;
  while (a < b && (is_space(s.data[a]) || s.data[a] == '\n')) a++;
  while (b > a && (is_space(s.data[b - 1]) || s.data[b - 1] == '\n')) b--;
  return substring(s, a, b - a);
}
static bool id_char(unsigned char c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c >= 0x80;
}
static char lower(char c) { return (c >= 'A' && c <= 'Z') ? (char)(c - 'A' + 'a') : c; }

static String normalize_label(Arena *arena, String raw) {
  String s = trim(raw);
  if (s.len >= 2 && s.data[0] == '"' && s.data[s.len - 1] == '"') s = substring(s, 1, s.len - 2);
  if (s.len >= 2 && s.data[0] == '`' && s.data[s.len - 1] == '`') s = substring(s, 1, s.len - 2);
  if (!s.len) return s;
  String out = {0};
  V_RESERVE(arena, out, s.len);
  for (size_t i = 0; i < s.len; i++) {
    if (s.data[i] == '<' && i + 2 < s.len && lower(s.data[i + 1]) == 'b' && lower(s.data[i + 2]) == 'r') {
      size_t j = i + 3;
      while (j < s.len && is_space(s.data[j])) j++;
      if (j < s.len && s.data[j] == '/') j++;
      if (j < s.len && s.data[j] == '>') {
        V_PUSH(arena, out, '\n');
        i = j;
        continue;
      }
    }
    if (s.data[i] == '\\' && i + 1 < s.len && s.data[i + 1] == 'n') {
      V_PUSH(arena, out, '\n');
      i++;
      continue;
    }
    V_PUSH(arena, out, s.data[i]);
  }
  String joined = {0};
  size_t start = 0;
  for (size_t i = 0; i <= out.len; i++) {
    if (i == out.len || out.data[i] == '\n') {
      string_append(arena, &joined, trim(substring(out, start, i - start)));
      if (i < out.len) V_PUSH(arena, joined, '\n');
      start = i + 1;
    }
  }
  return trim(joined);
}

static bool fail_message(Parser *p, int line, String message) {
  if (p->failed) return false;
  p->failed = true;
  p->out->status = MM_STATUS_PARSE_ERROR;
  String error = {0};
  if (line > 0) {
    char prefix[40];
    int count = snprintf(prefix, sizeof prefix, "line %d: ", line);
    string_append(p->arena, &error, string_view(prefix, (size_t)count));
  }
  string_append(p->arena, &error, message);
  p->out->error = error;
  return false;
}
static bool fail(Parser *p, int line, const char *message) { return fail_message(p, line, literal(message)); }
static bool fail_quoted(Parser *p, int line, const char *prefix, String word, const char *suffix) {
  String message = {0};
  string_append(p->arena, &message, literal(prefix));
  string_append(p->arena, &message, word);
  string_append(p->arena, &message, literal(suffix));
  return fail_message(p, line, message);
}
static void push_statement(Parser *p, String piece, int line) {
  String t = trim(piece);
  if (t.len) V_PUSH(p->arena, p->statements, (Statement){t, line});
}

static void split_statements(Parser *p) {
  StringVec lines = {0};
  // Copy input once, dropping embedded NUL bytes as in the original parser.
  char *buffer = arena_alloc(p->arena, p->len + 1, 1);
  size_t pos = 0, start = 0;
  for (size_t i = 0; i < p->len; i++) {
    char c = p->src[i];
    if (c == '\n') {
      V_PUSH(p->arena, lines, string_view(buffer + start, pos - start));
      start = pos;
    } else if (c != '\0') buffer[pos++] = c;
  }
  V_PUSH(p->arena, lines, string_view(buffer + start, pos - start));
  start = 0;
  while (start < lines.len && !trim(lines.data[start]).len) start++;
  if (start < lines.len && equals(trim(lines.data[start]), "---")) {
    size_t j = start + 1;
    while (j < lines.len && !equals(trim(lines.data[j]), "---")) j++;
    if (j < lines.len) start = j + 1;
  }
  for (size_t li = start; li < lines.len; li++) {
    String line = lines.data[li];
    size_t piece = 0, i = 0;
    bool quoted = false;
    for (; i < line.len; i++) {
      char c = line.data[i];
      if (c == '"') quoted = !quoted;
      if (!quoted && c == '%' && i + 1 < line.len && line.data[i + 1] == '%') break;
      if (!quoted && c == ';') {
        push_statement(p, substring(line, piece, i - piece), (int)li + 1);
        piece = i + 1;
      }
    }
    push_statement(p, substring(line, piece, i - piece), (int)li + 1);
  }
}

static String first_word(String s, size_t *end) {
  size_t i = 0;
  while (i < s.len && !is_space(s.data[i])) i++;
  if (end) *end = i;
  return substring(s, 0, i);
}

static bool header(Parser *p, Statement st) {
  size_t end = 0;
  String word = first_word(st.text, &end);
  for (size_t i = 0; i < sizeof kUnsupported / sizeof *kUnsupported; i++) {
    const char *kind = kUnsupported[i];
    if (equals(word, kind)) {
      p->out->status = MM_STATUS_UNSUPPORTED_DIAGRAM;
      p->out->kind = literal(kind);
      String error = {0};
      string_append(p->arena, &error, literal("unsupported diagram type: "));
      string_append(p->arena, &error, literal(kind));
      p->out->error = error;
      p->failed = true;
      return false;
    }
  }
  if (!equals(word, "graph") && !equals(word, "flowchart") && !equals(word, "flowchart-elk"))
    return fail_quoted(p, st.line, "expected 'flowchart' or 'graph', found '", word, "'");
  String rest = trim(substring(st.text, end, SIZE_MAX));
  if (!rest.len) return true;
  size_t dir_end = 0;
  String dir = first_word(rest, &dir_end);
  if (equals(dir, "TD") || equals(dir, "TB")) p->g->direction = TB;
  else if (equals(dir, "BT")) p->g->direction = BT;
  else if (equals(dir, "LR")) p->g->direction = LR;
  else if (equals(dir, "RL")) p->g->direction = RL;
  else return fail_quoted(p, st.line, "unknown flowchart direction '", dir, "'");
  String tail = trim(substring(rest, dir_end, SIZE_MAX));
  if (tail.len) {
    V_RESERVE(p->arena, p->statements, p->statements.len + 1);
    memmove(p->statements.data + 2, p->statements.data + 1, (p->statements.len - 1) * sizeof(Statement));
    p->statements.data[1] = (Statement){tail, st.line};
    p->statements.len++;
  }
  return true;
}
static int current_cluster(Parser *p) { return p->stack.len ? p->stack.data[p->stack.len - 1] : -1; }

static bool subgraph(Parser *p, Statement st, String rest) {
  if (p->g->clusters.len >= kMaxClusters) return fail(p, st.line, "too many subgraphs");
  Cluster c = {.parent = current_cluster(p), .present = true};
  if (!rest.len) {
    char id[40];
    int n = snprintf(id, sizeof id, "subgraph-%zu", p->g->clusters.len);
    string_append(p->arena, &c.id, string_view(id, (size_t)n));
  } else if (rest.data[0] == '"') {
    c.title = normalize_label(p->arena, rest);
    c.id = c.title;
  } else {
    size_t i = 0;
    while (i < rest.len && !is_space(rest.data[i]) && rest.data[i] != '[') i++;
    c.id = substring(rest, 0, i);
    String after = trim(substring(rest, i, SIZE_MAX));
    if (after.len && after.data[0] == '[') {
      size_t close = rfind_char(after, ']');
      if (close == SIZE_MAX || close == 0) return fail(p, st.line, "unterminated subgraph title");
      c.title = normalize_label(p->arena, substring(after, 1, close - 1));
    } else if (after.len) c.title = normalize_label(p->arena, rest);
    else c.title = c.id;
  }
  int index = (int)p->g->clusters.len;
  if (c.parent >= 0) V_PUSH(p->arena, p->g->clusters.data[c.parent].children, index);
  V_PUSH(p->arena, p->g->clusters, c);
  V_PUSH(p->arena, p->stack, index);
  return true;
}

static int node(Parser *p, String id) {
  int index = hash_get(&p->node_index, id);
  if (index >= 0) {
    Node *n = &p->g->nodes.data[index];
    if (n->cluster < 0) n->cluster = current_cluster(p);
    return index;
  }
  Node n = {.id = id, .label = id, .cluster = current_cluster(p)};
  index = (int)p->g->nodes.len;
  V_PUSH(p->arena, p->g->nodes, n);
  hash_set(p->arena, &p->node_index, id, index);
  return index;
}
typedef struct { String t; size_t p; } Cursor;
static bool at_end(Cursor c) { return c.p >= c.t.len; }
static char peek(Cursor c, size_t k) { return c.p + k < c.t.len ? c.t.data[c.p + k] : '\0'; }
static void skip(Cursor *c) { while (c->p < c->t.len && is_space(c->t.data[c->p])) c->p++; }
static bool starts(Cursor c, const char *s) { return starts_at(c.t, c.p, s); }

static String read_id(Cursor *c) {
  size_t start = c->p;
  while (!at_end(*c)) {
    unsigned char ch = (unsigned char)peek(*c, 0);
    if (id_char(ch)) c->p++;
    else if ((ch == '-' || ch == '.') && c->p > start && id_char((unsigned char)peek(*c, 1))) c->p++;
    else break;
  }
  return substring(c->t, start, c->p - start);
}

static bool read_delimited(Parser *p, Cursor *c, char open_c, const char *close, String *label, int line) {
  size_t close_len = strlen(close), q = c->p;
  while (q < c->t.len && is_space(c->t.data[q])) q++;
  if (q < c->t.len && c->t.data[q] == '"') {
    size_t end_quote = find_char(c->t, q + 1, '"');
    if (end_quote == SIZE_MAX) return fail(p, line, "unterminated quoted label");
    size_t after = end_quote + 1;
    while (after < c->t.len && is_space(c->t.data[after])) after++;
    if (starts_at(c->t, after, close)) {
      *label = normalize_label(p->arena, substring(c->t, q + 1, end_quote - q - 1));
      c->p = after + close_len;
      return true;
    }
  }
  int depth = 0;
  for (size_t i = c->p; i < c->t.len; i++) {
    char ch = c->t.data[i];
    if (depth == 0 && starts_at(c->t, i, close)) {
      *label = normalize_label(p->arena, substring(c->t, c->p, i - c->p));
      c->p = i + close_len;
      return true;
    }
    if (ch == open_c) depth++;
    else if (ch == close[0] && depth > 0) depth--;
  }
  return fail_quoted(p, line, "missing '", literal(close), "' after node label");
}

static bool read_shape(Parser *p, Cursor *c, Node *n, int line) {
  static const struct { const char *open, *close; Shape shape; } forms[] = {
      {"(((", ")))", Circle}, {"([", "])", Stadium}, {"[[", "]]", Subroutine},
      {"[(", ")]", Cylinder}, {"((", "))", Circle}, {"{{", "}}", Hexagon},
      {"[", "]", Rect}, {"(", ")", Rounded}, {"{", "}", Diamond}, {">", "]", Rect},
  };
  size_t save = c->p;
  Cursor probe = *c;
  skip(&probe);
  char first = peek(probe, 0);
  if (first == '>' && probe.p != c->p) return true;
  if (first != '[' && first != '(' && first != '{' && first != '>') return true;
  c->p = probe.p;
  for (size_t i = 0; i < sizeof forms / sizeof *forms; ++i) {
    if (!starts(*c, forms[i].open)) continue;
    size_t len = strlen(forms[i].open);
    c->p += len;
    String label = {0};
    if (!read_delimited(p, c, forms[i].open[len - 1], forms[i].close, &label, line)) return false;
    if (forms[i].shape == Rect && label.len >= 2 &&
        (label.data[0] == '/' || label.data[0] == '\\') &&
        (label.data[label.len - 1] == '/' || label.data[label.len - 1] == '\\'))
      label = trim(substring(label, 1, label.len - 2));
    n->label = label;
    n->shape = forms[i].shape;
    n->has_shape = true;
    return true;
  }
  c->p = save;
  return true;
}

static bool node_ref(Parser *p, Cursor *c, int line, int *index) {
  skip(c);
  String id = read_id(c);
  if (!id.len) {
    if (at_end(*c)) return fail(p, line, "expected a node id");
    char ch = peek(*c, 0);
    return fail_quoted(p, line, "unexpected '", string_view(&ch, 1), "', expected a node id");
  }
  if (p->node_index.len >= kMaxNodes && hash_get(&p->node_index, id) < 0) return fail(p, line, "too many nodes");
  *index = node(p, id);
  if (!read_shape(p, c, &p->g->nodes.data[*index], line)) return false;
  if (starts(*c, ":::")) {
    c->p += 3;
    String cls = read_id(c);
    if (!cls.len) return fail(p, line, "expected a class name after ':::'");
    V_PUSH(p->arena, p->g->nodes.data[*index].classes, cls);
  }
  return true;
}
static bool group(Parser *p, Cursor *c, int line, IntVec *out) {
  for (;;) {
    int index = 0;
    if (!node_ref(p, c, line, &index)) return false;
    V_PUSH(p->arena, *out, index);
    skip(c);
    if (peek(*c, 0) != '&') return true;
    c->p++;
  }
}
static size_t count_run(Cursor c, size_t from, char ch) {
  size_t n = 0;
  while (from + n < c.t.len && c.t.data[from + n] == ch) n++;
  return n;
}
static int edge_error(Parser *p, int line, const char *message) {
  fail(p, line, message);
  return -1;
}
// Returns 1 if an edge was read, 0 if none starts here, -1 on error.
static int edge(Parser *p, Cursor *c, int line, Edge *e) {
  size_t q = c->p;
  bool start_arrow = false;
  if (q < c->t.len && c->t.data[q] == '<') {
    start_arrow = true;
    q++;
  }
  char ch = q < c->t.len ? c->t.data[q] : '\0';
  String label = {0};
  bool end_arrow = false;
  if (ch == '~') {
    size_t n = count_run(*c, q, '~');
    if (n < 3) return 0;
    e->invisible = true;
    q += n;
  } else if (ch == '-') {
    bool dotted = false;
    size_t n = count_run(*c, q, '-');
    if (n >= 2) {
      q += n;
      if (q < c->t.len && c->t.data[q] == '>') {
        end_arrow = true;
        q++;
      } else if (n == 2) {
        size_t k = find_string(c->t, q, "--");
        if (k == SIZE_MAX) return edge_error(p, line, "unterminated link label");
        label = substring(c->t, q, k - q);
        q = k;
        size_t n2 = count_run(*c, q, '-');
        q += n2;
        if (q < c->t.len && c->t.data[q] == '>') {
          end_arrow = true;
          q++;
        } else if (n2 < 3) {
          return edge_error(p, line, "expected '-->' or '---' to close the link label");
        }
      }
    } else {
      if (q + 1 >= c->t.len || c->t.data[q + 1] != '.') return 0;
      dotted = true;
      q++;
      q += count_run(*c, q, '.');
      if (q < c->t.len && c->t.data[q] == '-') {
        q++;
        if (q < c->t.len && c->t.data[q] == '>') {
          end_arrow = true;
          q++;
        }
      } else {
        size_t k = find_string(c->t, q, ".-");
        if (k == SIZE_MAX) return edge_error(p, line, "unterminated dotted link label");
        label = substring(c->t, q, k - q);
        q = k + 2;
        if (q < c->t.len && c->t.data[q] == '>') {
          end_arrow = true;
          q++;
        }
      }
    }
    e->style = dotted ? MM_STROKE_DASHED : MM_STROKE_SOLID;
  } else if (ch == '=') {
    size_t n = count_run(*c, q, '=');
    if (n < 2) return 0;
    q += n;
    if (q < c->t.len && c->t.data[q] == '>') {
      end_arrow = true;
      q++;
    } else if (n == 2) {
      size_t k = find_string(c->t, q, "==");
      if (k == SIZE_MAX) return edge_error(p, line, "unterminated thick link label");
      label = substring(c->t, q, k - q);
      q = k;
      size_t n2 = count_run(*c, q, '=');
      q += n2;
      if (q < c->t.len && c->t.data[q] == '>') {
        end_arrow = true;
        q++;
      } else if (n2 < 3) {
        return edge_error(p, line, "expected '==>' or '===' to close the link label");
      }
    }
    e->style = MM_STROKE_THICK;
  } else {
    return 0;
  }
  c->p = q;
  skip(c);
  if (peek(*c, 0) == '|') {
    size_t close = find_char(c->t, c->p + 1, '|');
    if (close == SIZE_MAX) return edge_error(p, line, "unterminated '|' link label");
    label = substring(c->t, c->p + 1, close - c->p - 1);
    c->p = close + 1;
  }
  e->label = normalize_label(p->arena, label);
  e->arrow_end = end_arrow;
  e->arrow_start = start_arrow && end_arrow;
  return 1;
}

static bool chain(Parser *p, Statement st) {
  Cursor c = {st.text, 0};
  IntVec left = {0}, right = {0};
  if (!group(p, &c, st.line, &left)) return false;
  for (;;) {
    skip(&c);
    if (at_end(c)) return true;
    Edge proto = {.style = MM_STROKE_SOLID};
    int got = edge(p, &c, st.line, &proto);
    if (got < 0) return false;
    if (!got) {
      char ch = peek(c, 0);
      return fail_quoted(p, st.line, "unexpected '", string_view(&ch, 1), "'");
    }
    right.len = 0;
    skip(&c);
    if (at_end(c)) return fail(p, st.line, "link has no target node");
    if (!group(p, &c, st.line, &right)) return false;
    for (size_t i = 0; i < left.len; i++) {
      for (size_t j = 0; j < right.len; j++) {
        if (p->g->edges.len >= kMaxEdges) return fail(p, st.line, "too many links");
        Edge e = proto;
        e.from = left.data[i];
        e.to = right.data[j];
        V_PUSH(p->arena, p->g->edges, e);
      }
    }
    IntVec temp = left; left = right; right = temp;
  }
}

static bool statement(Parser *p, Statement st) {
  String t = st.text;
  size_t end = 0;
  String word = first_word(t, &end);
  if (equals(t, "end")) {
    if (!p->stack.len) return fail(p, st.line, "'end' without an open subgraph");
    p->stack.len--;
    return true;
  }
  if (equals(word, "subgraph")) return subgraph(p, st, trim(substring(t, end, SIZE_MAX)));
  if (equals(word, "direction")) return true;
  if (equals(word, "classDef") || equals(word, "class")) {
    bool definition = equals(word, "classDef");
    String rest = trim(substring(t, end, SIZE_MAX));
    size_t ids_end = 0;
    String ids = first_word(rest, &ids_end);
    String cls = trim(substring(rest, ids_end, SIZE_MAX));
    if (!definition && (!ids.len || !cls.len)) return fail(p, st.line, "expected 'class <ids> <className>'");
    size_t pos = 0;
    while (pos <= ids.len) {
      size_t q = find_char(ids, pos, ',');
      if (q == SIZE_MAX) q = ids.len;
      String id = trim(substring(ids, pos, q - pos));
      if (id.len) {
        if (!definition) V_PUSH(p->arena, p->class_assignments, (Assignment){id, cls});
        else if (!equals(id, "default")) hash_set(p->arena, &p->accent_classes, id, 1);
      }
      pos = q + 1;
    }
    return true;
  }
  if (equals(word, "style")) {
    String rest = trim(substring(t, end, SIZE_MAX));
    V_PUSH(p->arena, p->styled_ids, first_word(rest, NULL));
    return true;
  }
  if (equals(word, "linkStyle") || equals(word, "click") || equals(word, "title") ||
      starts_at(word, 0, "accTitle") || starts_at(word, 0, "accDescr")) return true;
  return chain(p, st);
}

static void finish(Parser *p) {
  Arena *arena = p->arena;
  Graph *g = p->g;
  HashMap cluster_by_id = {0}, by_id = {0};
  for (size_t i = 0; i < g->clusters.len; i++) {
    String id = g->clusters.data[i].id;
    if (hash_get(&cluster_by_id, id) < 0) hash_set(arena, &cluster_by_id, id, (int)i);
  }
  IntVec remap = {0};
  V_FILL(arena, remap, g->nodes.len, 0);
  NodeVec kept = {0};
  V_RESERVE(arena, kept, g->nodes.len);
  for (size_t i = 0; i < g->nodes.len; i++) {
    Node n = g->nodes.data[i];
    int index = hash_get(&cluster_by_id, n.id);
    if (!n.has_shape && index >= 0) remap.data[i] = -(index + 1);
    else {
      remap.data[i] = (int)kept.len;
      V_PUSH(arena, kept, n);
    }
  }
  g->nodes = kept;
  for (size_t i = 0; i < g->edges.len; i++) {
    Edge *e = &g->edges.data[i];
    e->from = remap.data[e->from];
    e->to = remap.data[e->to];
  }
  for (size_t i = 0; i < g->nodes.len; i++) {
    int c = g->nodes.data[i].cluster;
    if (c >= 0) V_PUSH(arena, g->clusters.data[c].nodes, (int)i);
  }
  IntVec populated = {0};
  V_FILL(arena, populated, g->clusters.len, 0);
  for (size_t i = g->clusters.len; i-- > 0;) {
    Cluster *cl = &g->clusters.data[i];
    if (cl->nodes.len) populated.data[i] = 1;
    for (size_t j = 0; j < cl->children.len; j++)
      if (populated.data[cl->children.data[j]]) populated.data[i] = 1;
  }
  for (size_t i = 0; i < g->clusters.len; i++) {
    if (populated.data[i]) continue;
    Cluster *cl = &g->clusters.data[i];
    cl->present = false;
    int ref = -((int)i + 1);
    bool referenced = false;
    for (size_t j = 0; j < g->edges.len; j++) {
      Edge e = g->edges.data[j];
      if (e.from == ref || e.to == ref) referenced = true;
    }
    if (!referenced) continue;
    Node n = {.id = cl->id, .label = cl->title.len ? cl->title : cl->id, .has_shape = true};
    int parent = cl->parent;
    while (parent >= 0 && !populated.data[parent]) parent = g->clusters.data[parent].parent;
    n.cluster = parent;
    int index = (int)g->nodes.len;
    V_PUSH(arena, g->nodes, n);
    if (parent >= 0) V_PUSH(arena, g->clusters.data[parent].nodes, index);
    for (size_t j = 0; j < g->edges.len; j++) {
      Edge *e = &g->edges.data[j];
      if (e->from == ref) e->from = index;
      if (e->to == ref) e->to = index;
    }
  }
  for (size_t i = 0; i < g->nodes.len; i++) hash_set(arena, &by_id, g->nodes.data[i].id, (int)i);
  for (size_t i = 0; i < p->class_assignments.len; i++) {
    Assignment assignment = p->class_assignments.data[i];
    int index = hash_get(&by_id, assignment.first);
    if (index >= 0) V_PUSH(arena, g->nodes.data[index].classes, assignment.second);
  }
  for (size_t i = 0; i < p->styled_ids.len; i++) {
    int index = hash_get(&by_id, p->styled_ids.data[i]);
    if (index >= 0) g->nodes.data[index].styled = true;
  }
  for (size_t i = 0; i < g->nodes.len; i++) {
    Node *n = &g->nodes.data[i];
    bool accent = n->styled;
    for (size_t j = 0; j < n->classes.len; j++)
      if (hash_get(&p->accent_classes, n->classes.data[j]) >= 0) accent = true;
    if (!n->classes.len && n->shape == Diamond) accent = true;
    n->accent = accent;
  }
}

void parse(Arena *arena, const char *src, size_t len, ParseResult *out) {
  *out = (ParseResult){.status = MM_STATUS_PARSE_ERROR};
  Parser p = {.arena = arena, .src = src, .len = len, .out = out, .g = &out->graph};
  if (len > kMaxSourceBytes) { fail(&p, 0, "diagram source is too large"); return; }
  split_statements(&p);
  if (!p.statements.len) { fail(&p, 0, "empty diagram"); return; }
  if (!header(&p, p.statements.data[0])) return;
  for (size_t i = 1; i < p.statements.len; i++)
    if (!statement(&p, p.statements.data[i])) return;
  if (p.stack.len) { fail(&p, p.statements.data[p.statements.len - 1].line, "subgraph without matching 'end'"); return; }
  finish(&p);
  out->status = MM_STATUS_OK;
}
