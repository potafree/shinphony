#include <ghostty/vt.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stddef.h>

#define EXPORT __attribute__((visibility("default"))) __attribute__((used))
#define LIMIT (32u * 1024u * 1024u)
#define OUTPUT_LIMIT (4u * 1024u * 1024u)

typedef struct { size_t used; } Budget;
typedef struct { void *base; size_t bytes; } Allocation;
static void *bounded_alloc(void *ctx, size_t len, uint8_t alignment, uintptr_t ret) {
  (void)ret;
  Budget *budget = ctx;
  if (alignment > 16 || len > LIMIT) return NULL;
  size_t align = (size_t)1 << alignment;
  if (align < _Alignof(Allocation)) align = _Alignof(Allocation);
  size_t total = len + align + sizeof(Allocation);
  if (total > LIMIT - budget->used) return NULL;
  void *base = malloc(total);
  if (!base) return NULL;
  uintptr_t address = ((uintptr_t)base + sizeof(Allocation) + align - 1) & ~(align - 1);
  Allocation *header = (Allocation *)address - 1;
  header->base = base; header->bytes = total; budget->used += total;
  return (void *)address;
}
static bool bounded_resize(void *ctx, void *memory, size_t len, uint8_t alignment, size_t next, uintptr_t ret) {
  (void)ctx; (void)memory; (void)alignment; (void)ret;
  return next <= len; // Keep actual allocation charged until free.
}
static void bounded_free(void *ctx, void *memory, size_t len, uint8_t alignment, uintptr_t ret) {
  (void)len; (void)alignment; (void)ret;
  if (!memory) return;
  Allocation *header = (Allocation *)memory - 1;
  ((Budget *)ctx)->used -= header->bytes;
  free(header->base);
}
static void *bounded_remap(void *ctx, void *memory, size_t len, uint8_t alignment, size_t next, uintptr_t ret) {
  void *result = bounded_alloc(ctx, next, alignment, ret);
  if (!result) return NULL;
  memcpy(result, memory, len < next ? len : next);
  bounded_free(ctx, memory, len, alignment, ret);
  return result;
}
static const GhosttyAllocatorVtable budget_vtable = {
  .alloc = bounded_alloc, .resize = bounded_resize, .remap = bounded_remap, .free = bounded_free,
};

typedef struct { uint8_t *data; size_t len; size_t capacity; } Output;
static bool append(void *ctx, const uint8_t *data, size_t len) {
  Output *output = ctx;
  if (len > OUTPUT_LIMIT - output->len) return false;
  if (output->len + len > output->capacity) {
    size_t capacity = output->len + len;
    if (capacity < output->capacity * 2) capacity = output->capacity * 2;
    if (capacity > OUTPUT_LIMIT) capacity = OUTPUT_LIMIT;
    uint8_t *next = realloc(output->data, capacity);
    if (!next) return false;
    output->data = next; output->capacity = capacity;
  }
  memcpy(output->data + output->len, data, len); output->len += len;
  return true;
}

/// One bounded, offline conversion. Never executes a command or contacts Rex.
EXPORT int sp_rex_snapshot_vt(const uint8_t *input, size_t len, uint8_t **bytes, size_t *length, size_t *consumed) {
  *bytes = NULL; *length = 0; *consumed = 0;
  if (!input || len < 10 || len > OUTPUT_LIMIT) return -1;
  Budget budget = {0};
  GhosttyAllocator allocator = {.ctx = &budget, .vtable = &budget_vtable};
  GhosttySnapshotDecoder decoder = NULL;
  GhosttyTerminal terminal = NULL;
  GhosttyFormatter formatter = NULL;
  Output output = {0};
  GhosttyResult result = ghostty_snapshot_decoder_new_buf(&allocator, &decoder, input, len);
  if (result != GHOSTTY_SUCCESS) goto done;
  size_t continuation_limit = 64 * 1024;
  bool retain = true;
  result = ghostty_snapshot_decoder_set(decoder, GHOSTTY_SNAPSHOT_DECODER_OPT_MAX_CONTINUATION_BYTES, &continuation_limit);
  if (result != GHOSTTY_SUCCESS) goto done;
  result = ghostty_snapshot_decoder_set(decoder, GHOSTTY_SNAPSHOT_DECODER_OPT_RETAIN_CONTINUATION, &retain);
  if (result != GHOSTTY_SUCCESS) goto done;
  result = ghostty_snapshot_decoder_decode(decoder, &terminal);
  if (result != GHOSTTY_SUCCESS) goto done;
  result = ghostty_snapshot_decoder_get(decoder, GHOSTTY_SNAPSHOT_DECODER_DATA_SOURCE_OFFSET, consumed);
  if (result != GHOSTTY_SUCCESS) goto done;
  result = ghostty_formatter_terminal_new(&allocator, &formatter, terminal);
  if (result != GHOSTTY_SUCCESS) goto done;
  GhosttyFormatterFormat emit = GHOSTTY_FORMATTER_FORMAT_VT;
  result = ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &emit);
  if (result != GHOSTTY_SUCCESS) goto done;
  GhosttyFormatterExtras extras = GHOSTTY_FORMATTER_EXTRAS_ALL & ~GHOSTTY_FORMATTER_EXTRA_PALETTE;
  result = ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EXTRAS, &extras);
  if (result != GHOSTTY_SUCCESS) goto done;
  GhosttyWriter writer = {.write = append, .userdata = &output};
  result = ghostty_formatter_format(formatter, writer);
  if (result != GHOSTTY_SUCCESS) goto done;
  result = ghostty_terminal_continuation_write(terminal, writer);
  if (result != GHOSTTY_SUCCESS) goto done;
  *bytes = output.data; *length = output.len; output.data = NULL;
done:
  free(output.data);
  if (formatter) ghostty_formatter_free(formatter);
  if (decoder) ghostty_snapshot_decoder_free(decoder);
  if (terminal) ghostty_terminal_free(terminal);
  return result == GHOSTTY_SUCCESS ? 0 : (int)result + 100;
}
EXPORT void sp_rex_free(void *bytes) { free(bytes); }
