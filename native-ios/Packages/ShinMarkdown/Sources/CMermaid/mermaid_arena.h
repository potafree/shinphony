#ifndef CMERMAID_ARENA_H
#define CMERMAID_ARENA_H

#include <setjmp.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* The target types require no alignment greater than this union. */
typedef union { long double ld; void *p; int64_t i; } ArenaAlignment;
typedef struct ArenaBlock {
  struct ArenaBlock *next;
  size_t used, capacity;
  ArenaAlignment storage[];
} ArenaBlock;

typedef struct {
  ArenaBlock *head;
  jmp_buf failure;
} Arena;

static inline void arena_destroy(Arena *arena) {
  while (arena->head) {
    ArenaBlock *next = arena->head->next;
    free(arena->head);
    arena->head = next;
  }
}

static inline void *arena_alloc(Arena *arena, size_t count, size_t width) {
  if (!width || count > SIZE_MAX / width) longjmp(arena->failure, 1);
  size_t bytes = count * width;
  size_t align = sizeof(ArenaAlignment);
  if (bytes > SIZE_MAX - align) longjmp(arena->failure, 1);
  bytes = ((bytes + align - 1) / align) * align;
  if (!bytes) bytes = align;
  ArenaBlock *block = arena->head;
  if (!block || bytes > block->capacity - block->used) {
    size_t capacity = bytes > 16384 ? bytes : 16384;
    if (capacity > SIZE_MAX - sizeof(ArenaBlock)) longjmp(arena->failure, 1);
    block = malloc(sizeof(ArenaBlock) + capacity);
    if (!block) longjmp(arena->failure, 1);
    block->next = arena->head;
    block->used = 0;
    block->capacity = capacity;
    arena->head = block;
  }
  void *result = (unsigned char *)block->storage + block->used;
  block->used += bytes;
  return result;
}

static inline void *arena_grow(Arena *arena, const void *data, size_t len,
                               size_t *capacity, size_t need, size_t width) {
  if (need <= *capacity) return (void *)data;
  size_t next = *capacity ? *capacity : 8;
  while (next < need) {
    if (next > SIZE_MAX / 2) longjmp(arena->failure, 1);
    next *= 2;
  }
  void *result = arena_alloc(arena, next, width);
  if (len) memcpy(result, data, len * width);
  *capacity = next;
  return result;
}

#define VECTOR(name, type) typedef struct { type *data; size_t len, cap; } name
#define V_RESERVE(a, v, n) ((v).data = arena_grow((a), (v).data, (v).len, &(v).cap, (n), sizeof *(v).data))
#define V_PUSH(a, v, ...) do { \
  if ((v).len == SIZE_MAX) longjmp((a)->failure, 1); \
  V_RESERVE(a, v, (v).len + 1); \
  (v).data[(v).len++] = (__VA_ARGS__); \
} while (0)
#define V_FILL(a, v, n, ...) do { \
  size_t fill_count_ = (n); \
  V_RESERVE(a, v, fill_count_); \
  (v).len = fill_count_; \
  for (size_t fill_i_ = 0; fill_i_ < fill_count_; ++fill_i_) (v).data[fill_i_] = (__VA_ARGS__); \
} while (0)
#define V_COPY(a, v, source) do { \
  V_RESERVE(a, v, (source).len); \
  (v).len = (source).len; \
  if ((v).len) memcpy((v).data, (source).data, (v).len * sizeof *(v).data); \
} while (0)

VECTOR(IntVec, int);
VECTOR(FloatVec, float);
VECTOR(CharVec, char);
VECTOR(SizeVec, size_t);
VECTOR(IntVecVec, IntVec);

typedef CharVec String;
VECTOR(StringVec, String);

static inline String string_view(const char *data, size_t len) {
  return (String){(char *)data, len, 0};
}
static inline String literal(const char *data) { return string_view(data, strlen(data)); }
static inline String substring(String s, size_t start, size_t count) {
  if (start > s.len) start = s.len;
  if (count > s.len - start) count = s.len - start;
  return string_view(s.data ? s.data + start : "", count);
}
static inline bool string_equal(String a, String b) {
  return a.len == b.len && (!a.len || memcmp(a.data, b.data, a.len) == 0);
}
static inline bool equals(String s, const char *t) { return string_equal(s, literal(t)); }
static inline bool starts_at(String s, size_t p, const char *t) {
  size_t len = strlen(t);
  return p <= s.len && len <= s.len - p && (!len || memcmp(s.data + p, t, len) == 0);
}
static inline size_t find_string(String s, size_t p, const char *t) {
  for (; p < s.len; ++p) if (starts_at(s, p, t)) return p;
  return SIZE_MAX;
}
static inline size_t find_char(String s, size_t p, char c) {
  for (; p < s.len; ++p) if (s.data[p] == c) return p;
  return SIZE_MAX;
}
static inline size_t rfind_char(String s, char c) {
  for (size_t i = s.len; i-- > 0;) if (s.data[i] == c) return i;
  return SIZE_MAX;
}
static inline void string_append(Arena *a, String *out, String s) {
  if (!s.len) return;
  if (s.len > SIZE_MAX - out->len) longjmp(a->failure, 1);
  V_RESERVE(a, *out, out->len + s.len);
  memcpy(out->data + out->len, s.data, s.len);
  out->len += s.len;
}

/* FNV-1a keys use string slices that live as long as the arena. */
typedef struct { String key; int value; bool used; } HashEntry;
typedef struct { HashEntry *entries; size_t len, cap; } HashMap;
static inline size_t hash_string(String s) {
  uint32_t h = UINT32_C(2166136261);
  for (size_t i = 0; i < s.len; ++i) {
    h ^= (unsigned char)s.data[i];
    h *= UINT32_C(16777619);
  }
  return h;
}
static inline HashEntry *hash_slot(HashEntry *entries, size_t cap, String key) {
  size_t i = hash_string(key) & (cap - 1);
  while (entries[i].used && !string_equal(entries[i].key, key)) i = (i + 1) & (cap - 1);
  return &entries[i];
}
static inline int hash_get(const HashMap *map, String key) {
  if (!map->cap) return -1;
  HashEntry *entry = hash_slot(map->entries, map->cap, key);
  return entry->used ? entry->value : -1;
}
static inline void hash_set(Arena *a, HashMap *map, String key, int value) {
  if (!map->cap || map->len >= map->cap / 2) {
    if (map->cap > SIZE_MAX / 2) longjmp(a->failure, 1);
    size_t cap = map->cap ? map->cap * 2 : 16;
    HashEntry *entries = arena_alloc(a, cap, sizeof *entries);
    memset(entries, 0, cap * sizeof *entries);
    for (size_t i = 0; i < map->cap; ++i)
      if (map->entries[i].used) *hash_slot(entries, cap, map->entries[i].key) = map->entries[i];
    map->entries = entries;
    map->cap = cap;
  }
  HashEntry *entry = hash_slot(map->entries, map->cap, key);
  if (!entry->used) map->len++;
  *entry = (HashEntry){key, value, true};
}

typedef bool (*IndexLess)(void *context, int a, int b);
static inline void merge_sort_range(int *data, int *temp, size_t lo, size_t hi,
                                    IndexLess less, void *context) {
  if (hi - lo < 2) return;
  size_t mid = lo + (hi - lo) / 2;
  merge_sort_range(data, temp, lo, mid, less, context);
  merge_sort_range(data, temp, mid, hi, less, context);
  if (!less(context, data[mid], data[mid - 1])) return;
  size_t i = lo, j = mid, k = lo;
  while (i < mid && j < hi) temp[k++] = less(context, data[j], data[i]) ? data[j++] : data[i++];
  while (i < mid) temp[k++] = data[i++];
  while (j < hi) temp[k++] = data[j++];
  memcpy(data + lo, temp + lo, (hi - lo) * sizeof *data);
}
static inline void stable_sort(Arena *a, IntVec v, IndexLess less, void *context) {
  if (v.len < 2) return;
  int *temp = arena_alloc(a, v.len, sizeof *temp);
  merge_sort_range(v.data, temp, 0, v.len, less, context);
}
#endif
