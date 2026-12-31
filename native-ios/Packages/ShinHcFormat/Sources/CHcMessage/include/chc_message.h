#ifndef CHC_MESSAGE_H
#define CHC_MESSAGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    CHC_ABI_VERSION = 1,
    CHC_MAX_INPUT_BYTES = 4 * 1024 * 1024,
    CHC_MAX_TAG_BYTES = 1024,
    CHC_MAX_ATTRS = 16,
    CHC_MAX_DEPTH = 8
};

typedef enum {
    CHC_OK = 0,
    CHC_ERR_INVALID_ARG,
    CHC_ERR_INPUT_TOO_LARGE,
    CHC_ERR_CAP_EXCEEDED,
    CHC_NO_MATCH,
    CHC_ERR_MALFORMED,
    CHC_ERR_INCOMPLETE
} CHcStatus;

enum {
    CHC_SEG_PLAIN = 0,
    CHC_SEG_HC_MESSAGE = 1
};

enum {
    CHC_FLAG_COMPLETE = 1u << 0,
    CHC_FLAG_TRUNCATED_BODY = 1u << 1,
    CHC_FLAG_TRUNCATED_TAG = 1u << 2,
    CHC_FLAG_SELF_CLOSING = 1u << 3,
    CHC_FLAG_NESTED_HC = 1u << 7
};

enum {
    CHC_OPT_NONE = 0,
    CHC_OPT_IGNORE_ANSI = 1u << 0,
    CHC_OPT_RESPECT_CODE_SPANS = 1u << 1,
    CHC_OPT_ALLOW_TRUNCATED = 1u << 2
};

/* All slices index the original bytes. Copy before releasing that buffer.
 * Absent fields are zero initialized. All content is untrusted display text. */
typedef struct {
    uint32_t off;
    uint32_t len;
} CHcSlice;

typedef struct {
    CHcSlice key;
    CHcSlice value;
} CHcAttr;

typedef struct {
    uint32_t kind, flags;
    CHcSlice raw, open_tag, body, close_tag;
    CHcSlice attr_from, attr_to, attr_reach, attr_kind;
    CHcSlice sender_machine, sender_addr, sender_name;
    uint32_t attr_off, attr_count;
} CHcSegment;

typedef struct {
    CHcStatus status;
    uint32_t stored_segment_count, required_segment_count;
    uint32_t stored_attr_count, required_attr_count;
    uint32_t hc_message_count;
    uint32_t scanned_bytes, work_units;
} CHcParseStats;

typedef struct {
    CHcStatus status;
    size_t required_len, written_len;
} CHcCleanResult;

typedef struct {
    CHcStatus status;
    int32_t is_hc;
    uint32_t flags;
    size_t required_sender_len, written_sender_len;
    size_t required_body_len, written_body_len;
    size_t required_reach_len, written_reach_len;
} CHcSummaryResult;

/* NULL is valid only with zero length/capacity. All buffers must be disjoint.
 * Capacity counts elements for document arrays and bytes (including NUL)
 * for text buffers. Invalid arguments and oversized inputs leave buffers
 * untouched. Text results always terminate valid nonempty output buffers.
 *
 * Document output is a prefix of atomic records; required counts are exact.
 * CHC_ERR_CAP_EXCEEDED takes precedence over recognition status. NULL/0
 * output arrays measure the required counts without storing records.
 * scanned_bytes counts the monotonic recognition cursor's raw byte advances.
 * work_units counts lexer iterations, raw tag/escape spans consumed and
 * upper-bounded duplicate-key byte comparisons. Constant work per unit.
 * Truncation is enabled only for a leading message in a known context.
 * Unknown attributes are retained, duplicate keys invalidate the candidate,
 * and ANSI within tag syntax is rejected (no discontinuous slices).
 */
CHcParseStats chc_parse_document(const char *utf8, size_t len, uint32_t opts,
                                CHcSegment *segs, uint32_t seg_cap,
                                CHcAttr *attrs, uint32_t attr_cap);

/* Single-pass entity decoding followed by Unicode scalar filtering. ANSI
 * CSI/OSC, C0/C1 (including NUL), DEL and bidi overrides/isolate controls are
 * removed. Invalid UTF-8 becomes U+FFFD. Numeric entities must be valid
 * Unicode scalars, otherwise their spelling is preserved. No recursive
 * decoding. Required/written lengths exclude NUL. A short output contains
 * the longest whole-scalar prefix, never a partial scalar. */
CHcCleanResult chc_clean_text(const char *utf8, size_t len, char *out, size_t out_cap);

/* First complete message, or a leading truncated envelope when enabled.
 * No match returns cleaned plain text. Malformed/incomplete leading
 * envelopes in a known message context yield empty display fields.
 * No segment array is allocated. */
CHcSummaryResult chc_format_summary(const char *utf8, size_t len, uint32_t opts,
                                   char *sender_out, size_t sender_cap,
                                   char *body_out, size_t body_cap,
                                   char *reach_out, size_t reach_cap);

#ifdef __cplusplus
}
#endif
#endif
