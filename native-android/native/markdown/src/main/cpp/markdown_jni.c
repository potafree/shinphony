#include <jni.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "md4c.h"
#include "entity.h"
#include "cmermaid.h"
#include "chc_message.h"

typedef struct {
    JNIEnv *env;
    jbyteArray array;
    jsize size;
    jbyte *data;
} Input;

static Input input_open(JNIEnv *env, jbyteArray array) {
    Input input = { .env = env, .array = array };
    if (array) {
        input.size = (*env)->GetArrayLength(env, array);
        input.data = (*env)->GetByteArrayElements(env, array, NULL);
    }
    return input;
}

static void input_close(Input input) {
    if (input.data) (*input.env)->ReleaseByteArrayElements(input.env, input.array, input.data, JNI_ABORT);
}

static const char *input_text(Input input) { return (const char *)input.data; }

// The supported Android ABIs and macOS hosts are little-endian.
// The fixed-width wire records contain no pointers or size_t.
typedef struct {
    uint8_t *data;
    size_t len, cap;
    bool failed;
} Bytes;

static bool reserve(Bytes *out, size_t need) {
    if (out->failed || need > INT32_MAX) {
        out->failed = true;
        return false;
    }
    if (need <= out->cap) return true;
    size_t cap = out->cap ? out->cap : 64;
    while (cap < need) {
        if (cap > INT32_MAX / 2) { cap = need; break; }
        cap *= 2;
    }
    uint8_t *data = realloc(out->data, cap);
    if (!data) {
        out->failed = true;
        return false;
    }
    out->data = data;
    out->cap = cap;
    return true;
}

static void append(Bytes *out, const void *data, size_t count, size_t width) {
    if (count == 0) return;
    if (!width || count > (INT32_MAX - out->len) / width) {
        out->failed = true;
        return;
    }
    size_t bytes = count * width;
    if (!reserve(out, out->len + bytes)) return;
    memcpy(out->data + out->len, data, bytes);
    out->len += bytes;
}

static void integer(Bytes *out, uint32_t value) { append(out, &value, 1, sizeof value); }
static void string(Bytes *out, const char *data, size_t size) {
    if (size > INT32_MAX) { out->failed = true; return; }
    integer(out, (uint32_t)size);
    append(out, data, size, 1);
}

static void throw_out_of_memory(JNIEnv *env) {
    if ((*env)->ExceptionCheck(env)) return;
    jclass error = (*env)->FindClass(env, "java/lang/OutOfMemoryError");
    if (error) {
        (*env)->ThrowNew(env, error, "Native Markdown output allocation failed");
        (*env)->DeleteLocalRef(env, error);
    }
}

static jbyteArray result(JNIEnv *env, Bytes *out) {
    jbyteArray array = NULL;
    if (!out->failed) {
        array = (*env)->NewByteArray(env, (jsize)out->len);
        if (array && out->len)
            (*env)->SetByteArrayRegion(env, array, 0, (jsize)out->len, (const jbyte *)out->data);
    }
    free(out->data);
    if (out->failed) throw_out_of_memory(env);
    return array;
}

static void append_scalar(Bytes *out, uint32_t cp) {
    if (!cp || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff)) cp = 0xfffd;
    uint8_t bytes[4];
    size_t len;
    if (cp < 0x80) {
        bytes[0] = (uint8_t)cp;
        len = 1;
    } else if (cp < 0x800) {
        bytes[0] = (uint8_t)(0xc0 | cp >> 6);
        bytes[1] = (uint8_t)(0x80 | (cp & 63));
        len = 2;
    } else if (cp < 0x10000) {
        bytes[0] = (uint8_t)(0xe0 | cp >> 12);
        bytes[1] = (uint8_t)(0x80 | ((cp >> 6) & 63));
        bytes[2] = (uint8_t)(0x80 | (cp & 63));
        len = 3;
    } else {
        bytes[0] = (uint8_t)(0xf0 | cp >> 18);
        bytes[1] = (uint8_t)(0x80 | ((cp >> 12) & 63));
        bytes[2] = (uint8_t)(0x80 | ((cp >> 6) & 63));
        bytes[3] = (uint8_t)(0x80 | (cp & 63));
        len = 4;
    }
    append(out, bytes, len, 1);
}

static void decode_text(Bytes *out, MD_TEXTTYPE type, const char *data, size_t size) {
    if (type == MD_TEXT_NULLCHAR) {
        append_scalar(out, 0xfffd);
    } else if (type == MD_TEXT_ENTITY && size > 2 && data[0] == '&' && data[size - 1] == ';') {
        if (data[1] == '#') {
            bool hex = data[2] == 'x' || data[2] == 'X';
            uint32_t cp = 0;
            for (size_t i = hex ? 3 : 2; i < size - 1; ++i) {
                const unsigned char c = data[i];
                const uint32_t digit = c <= '9' ? c - '0' : (c | 32) - 'a' + 10;
                cp = cp * (hex ? 16 : 10) + digit;
                if (cp > 0x10ffff) break;
            }
            append_scalar(out, cp);
        } else {
            const ENTITY *entity = entity_lookup(data, size);
            if (entity) {
                append_scalar(out, entity->codepoints[0]);
                if (entity->codepoints[1]) append_scalar(out, entity->codepoints[1]);
            } else append(out, data, size, 1);
        }
    } else if (size) append(out, data, size, 1);
}

static void attribute(Bytes *out, const MD_ATTRIBUTE *attr) {
    if (!attr || !attr->size) return;
    if (!attr->substr_types || !attr->substr_offsets) {
        append(out, attr->text, attr->size, 1);
        return;
    }
    for (size_t i = 0; attr->substr_offsets[i] < attr->size; ++i) {
        MD_OFFSET start = attr->substr_offsets[i];
        decode_text(out, attr->substr_types[i], attr->text + start, attr->substr_offsets[i + 1] - start);
    }
}

typedef enum { EnterBlock, LeaveBlock, EnterSpan, LeaveSpan, Text } Op;
// op/type share a word. Each event owns the next length bytes in the single
// string arena, so offsets never need to cross the JNI boundary.
typedef struct { uint32_t tag, value, length; } Event;
#define STATIC_ASSERT(name, condition) typedef char name[(condition) ? 1 : -1]
STATIC_ASSERT(event_size, sizeof(Event) == 12);
static uint32_t tag(Op op, uint32_t type) { return ((uint32_t)op << 8) | type; }
STATIC_ASSERT(block_values, MD_BLOCK_DOC == 0 && MD_BLOCK_QUOTE == 1 && MD_BLOCK_UL == 2 &&
    MD_BLOCK_OL == 3 && MD_BLOCK_LI == 4 && MD_BLOCK_HR == 5 && MD_BLOCK_H == 6 &&
    MD_BLOCK_CODE == 7 && MD_BLOCK_HTML == 8 && MD_BLOCK_P == 9 && MD_BLOCK_TABLE == 10 &&
    MD_BLOCK_THEAD == 11 && MD_BLOCK_TBODY == 12 && MD_BLOCK_TR == 13 &&
    MD_BLOCK_TH == 14 && MD_BLOCK_TD == 15 && MD_BLOCK_ADMONITION == 18);
STATIC_ASSERT(span_values, MD_SPAN_EM == 0 && MD_SPAN_STRONG == 1 && MD_SPAN_A == 2 &&
    MD_SPAN_IMG == 3 && MD_SPAN_CODE == 4 && MD_SPAN_DEL == 6);
STATIC_ASSERT(text_values, MD_TEXT_NORMAL == 0 && MD_TEXT_BR == 2 && MD_TEXT_SOFTBR == 3);
STATIC_ASSERT(align_values, MD_ALIGN_DEFAULT == 0 && MD_ALIGN_LEFT == 1 && MD_ALIGN_CENTER == 2 && MD_ALIGN_RIGHT == 3);
STATIC_ASSERT(mermaid_sizes, sizeof(MMCommand) == 60 && sizeof(MMPoint) == 8);
STATIC_ASSERT(hc_sizes, sizeof(CHcParseStats) == 32 && sizeof(CHcSegment) == 104 && sizeof(CHcAttr) == 16);

typedef struct { Bytes events, pool; } MarkdownOutput;

static int emit(MarkdownOutput *out, Op op, uint32_t type, uint32_t value, size_t start) {
    Event event = {tag(op, type), value, (uint32_t)(out->pool.len - start)};
    append(&out->events, &event, 1, sizeof event);
    return out->pool.failed || out->events.failed ? -1 : 0;
}

static int enter_block(MD_BLOCKTYPE type, void *detail, void *user) {
    MarkdownOutput *out = user;
    uint32_t value = 0;
    size_t start = out->pool.len;
    switch (type) {
    case MD_BLOCK_OL: value = ((MD_BLOCK_OL_DETAIL *)detail)->start; break;
    case MD_BLOCK_LI: {
        const MD_BLOCK_LI_DETAIL *li = detail;
        value = li->is_task ? (li->task_mark == ' ' ? 1 : 2) : 0;
        break;
    }
    case MD_BLOCK_H: value = ((MD_BLOCK_H_DETAIL *)detail)->level; break;
    case MD_BLOCK_CODE: attribute(&out->pool, &((MD_BLOCK_CODE_DETAIL *)detail)->lang); break;
    case MD_BLOCK_ADMONITION: attribute(&out->pool, &((MD_BLOCK_ADMONITION_DETAIL *)detail)->type); break;
    case MD_BLOCK_TH: case MD_BLOCK_TD: value = ((MD_BLOCK_TD_DETAIL *)detail)->align; break;
    default: break;
    }
    return emit(out, EnterBlock, type, value, start);
}

static int leave_block(MD_BLOCKTYPE type, void *detail, void *user) {
    (void)detail;
    MarkdownOutput *out = user;
    return emit(out, LeaveBlock, type, 0, out->pool.len);
}
static int enter_span(MD_SPANTYPE type, void *detail, void *user) {
    MarkdownOutput *out = user;
    size_t start = out->pool.len;
    if (type == MD_SPAN_A) attribute(&out->pool, &((MD_SPAN_A_DETAIL *)detail)->href);
    else if (type == MD_SPAN_IMG) attribute(&out->pool, &((MD_SPAN_IMG_DETAIL *)detail)->src);
    return emit(out, EnterSpan, type, 0, start);
}
static int leave_span(MD_SPANTYPE type, void *detail, void *user) {
    (void)detail;
    MarkdownOutput *out = user;
    return emit(out, LeaveSpan, type, 0, out->pool.len);
}
static int markdown_text(MD_TEXTTYPE type, const char *data, MD_SIZE size, void *user) {
    MarkdownOutput *out = user;
    MD_TEXTTYPE decoded_type = (type == MD_TEXT_ENTITY || type == MD_TEXT_NULLCHAR) ? MD_TEXT_NORMAL : type;
    size_t start = out->pool.len;
    if (decoded_type == MD_TEXT_BR || decoded_type == MD_TEXT_SOFTBR)
        return emit(out, Text, decoded_type, 0, start);
    // Use memcpy for the fixed-width wire record, without aliasing the byte buffer.
    Event last = {0};
    bool merge = false;
    if (out->events.len >= sizeof last) {
        memcpy(&last, out->events.data + out->events.len - sizeof last, sizeof last);
        merge = last.tag == tag(Text, decoded_type);
    }
    decode_text(&out->pool, type, data, size);
    if (out->pool.failed) return -1;
    if (!merge) return emit(out, Text, decoded_type, 0, start);
    last.length += (uint32_t)(out->pool.len - start);
    memcpy(out->events.data + out->events.len - sizeof last, &last, sizeof last);
    return 0;
}

typedef struct { JNIEnv *env; jobject callback; jmethodID method; } MeasureContext;
static int32_t measure(void *opaque, const char *text, int32_t len, float font,
                       float width, float *out_w, float *out_h) {
    MeasureContext *ctx = opaque;
    JNIEnv *env = ctx->env;
    if ((*env)->ExceptionCheck(env)) return 0;
    jbyteArray bytes = (*env)->NewByteArray(env, len);
    if (!bytes) return 0;
    if (len) (*env)->SetByteArrayRegion(env, bytes, 0, len, (const jbyte *)text);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->DeleteLocalRef(env, bytes);
        return 0;
    }
    jfloatArray dims = (jfloatArray)(*env)->CallObjectMethod(env, ctx->callback, ctx->method, bytes, font, width);
    (*env)->DeleteLocalRef(env, bytes);
    if ((*env)->ExceptionCheck(env) || !dims) return 0;
    float values[3];
    (*env)->GetFloatArrayRegion(env, dims, 0, 3, values);
    (*env)->DeleteLocalRef(env, dims);
    if ((*env)->ExceptionCheck(env)) return 0;
    *out_w = values[0];
    *out_h = values[1];
    return isfinite(values[2]) && values[2] >= 0 && (double)values[2] <= INT32_MAX ? (int32_t)values[2] : 0;
}

// C text capacities include a terminator. Bound temporary allocation by the
// largest possible UTF-8 replacement expansion, even for oversized requests.
static size_t capacity(int requested, int length) {
    if (length > CHC_MAX_INPUT_BYTES) return 1;
    int limit = length * 3 + 8;
    return (size_t)(requested < 0 ? 0 : requested < limit ? requested : limit) + 1;
}
static void *allocate(size_t count, size_t width) {
    if (count > SIZE_MAX / width) return NULL;
    return calloc(count ? count : 1, width);
}

#define JNI_METHOD(name) Java_net_potafree_shinphony_native_markdown_NativeMarkdownBridge_##name
JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)vm; (void)reserved; return JNI_VERSION_1_6;
}
JNIEXPORT void JNICALL JNI_OnUnload(JavaVM *vm, void *reserved) { (void)vm; (void)reserved; }

JNIEXPORT jbyteArray JNICALL JNI_METHOD(parseMarkdown)(JNIEnv *env, jobject self, jbyteArray source) {
    (void)self;
    Input input = input_open(env, source);
    if (!input.data) return NULL;
    MarkdownOutput output = {0};
    if (!reserve(&output.pool, (size_t)input.size) ||
        !reserve(&output.events, ((size_t)input.size / 8) * sizeof(Event))) {
        free(output.pool.data);
        free(output.events.data);
        input_close(input);
        throw_out_of_memory(env);
        return NULL;
    }
    MD_PARSER parser = {0};
    parser.flags = MD_DIALECT_GITHUB & ~MD_FLAG_FOOTNOTES;
    parser.enter_block = enter_block;
    parser.leave_block = leave_block;
    parser.enter_span = enter_span;
    parser.leave_span = leave_span;
    parser.text = markdown_text;
    int status = md_parse(input_text(input), input.size, &parser, &output);
    input_close(input);
    jbyteArray bytes = NULL;
    bool failed = output.pool.failed || output.events.failed ||
        output.events.len > INT32_MAX - 2 * sizeof(uint32_t) ||
        output.pool.len > INT32_MAX - 2 * sizeof(uint32_t) - output.events.len;
    if (!failed) {
        const uint32_t header[] = {(uint32_t)status, (uint32_t)(output.events.len / sizeof(Event))};
        jsize event_bytes = (jsize)output.events.len, pool_bytes = (jsize)output.pool.len;
        bytes = (*env)->NewByteArray(env, (jsize)sizeof header + event_bytes + pool_bytes);
        if (bytes) {
            (*env)->SetByteArrayRegion(env, bytes, 0, sizeof header, (const jbyte *)header);
            if (event_bytes) (*env)->SetByteArrayRegion(env, bytes, sizeof header, event_bytes, (const jbyte *)output.events.data);
            if (pool_bytes) (*env)->SetByteArrayRegion(env, bytes, (jsize)sizeof header + event_bytes, pool_bytes, (const jbyte *)output.pool.data);
        }
    }
    free(output.pool.data);
    free(output.events.data);
    if (failed) throw_out_of_memory(env);
    return bytes;
}

JNIEXPORT jbyteArray JNICALL JNI_METHOD(layoutMermaid)(
    JNIEnv *env, jobject self, jbyteArray source, jfloatArray options, jobject callback) {
    (void)self;
    Input input = input_open(env, source);
    if (!input.data) return NULL;
    float o[8] = {0};
    if (options) {
        (*env)->GetFloatArrayRegion(env, options, 0, 8, o);
        if ((*env)->ExceptionCheck(env)) { input_close(input); return NULL; }
    }
    MMOptions opts = {NULL, NULL, o[0], o[1], o[2], o[3], o[4], o[5], o[6], o[7]};
    MeasureContext ctx = {env, callback, NULL};
    if (callback) {
        jclass cls = (*env)->GetObjectClass(env, callback);
        if (cls) {
            ctx.method = (*env)->GetMethodID(env, cls, "measure", "([BFF)[F");
            (*env)->DeleteLocalRef(env, cls);
        }
        if (!ctx.method) { input_close(input); return NULL; }
        opts.measure = measure;
        opts.measure_ctx = &ctx;
    }
    MMDrawList *dl = mm_layout(input_text(input), input.size, &opts);
    input_close(input);
    if ((*env)->ExceptionCheck(env)) { mm_drawlist_free(dl); return NULL; }
    Bytes out = {0};
    integer(&out, mm_drawlist_status(dl));
    const char *error = mm_drawlist_error(dl), *kind = mm_drawlist_unsupported_kind(dl);
    string(&out, error, strlen(error));
    string(&out, kind, strlen(kind));
    MMRect bounds = mm_drawlist_bounds(dl);
    append(&out, &bounds, 1, sizeof bounds);
    integer(&out, mm_drawlist_node_count(dl));
    integer(&out, mm_drawlist_edge_count(dl));
    int32_t commands = mm_drawlist_command_count(dl), points = mm_drawlist_point_count(dl), text = mm_drawlist_text_len(dl);
    integer(&out, commands);
    integer(&out, points);
    integer(&out, text);
    append(&out, mm_drawlist_commands(dl), (size_t)commands, sizeof(MMCommand));
    append(&out, mm_drawlist_points(dl), (size_t)points, sizeof(MMPoint));
    append(&out, mm_drawlist_text(dl), (size_t)text, 1);
    mm_drawlist_free(dl);
    return result(env, &out);
}

JNIEXPORT jbyteArray JNICALL JNI_METHOD(parseHc)(
    JNIEnv *env, jobject self, jbyteArray source, jint opts, jint seg_cap, jint attr_cap) {
    (void)self;
    Input input = input_open(env, source);
    if (!input.data) return NULL;
    int segments_count = seg_cap > 0 ? seg_cap : 0, attrs_count = attr_cap > 0 ? attr_cap : 0;
    CHcSegment *segments = allocate((size_t)segments_count, sizeof *segments);
    CHcAttr *attrs = allocate((size_t)attrs_count, sizeof *attrs);
    Bytes out = {0};
    if (!segments || !attrs) out.failed = true;
    else {
        CHcParseStats stats = chc_parse_document(input_text(input), input.size, opts, segments,
                                                segments_count, attrs, attrs_count);
        append(&out, &stats, 1, sizeof stats);
        append(&out, segments, stats.stored_segment_count, sizeof *segments);
        append(&out, attrs, stats.stored_attr_count, sizeof *attrs);
    }
    free(segments);
    free(attrs);
    input_close(input);
    return result(env, &out);
}

JNIEXPORT jbyteArray JNICALL JNI_METHOD(summarizeHc)(
    JNIEnv *env, jobject self, jbyteArray source, jint opts, jint sender_cap, jint body_cap, jint reach_cap) {
    (void)self;
    Input input = input_open(env, source);
    if (!input.data) return NULL;
    size_t sender_len = capacity(sender_cap, input.size), body_len = capacity(body_cap, input.size),
           reach_len = capacity(reach_cap, input.size);
    char *sender = allocate(sender_len, 1), *body = allocate(body_len, 1), *reach = allocate(reach_len, 1);
    Bytes out = {0};
    if (!sender || !body || !reach) out.failed = true;
    else {
        CHcSummaryResult summary = chc_format_summary(input_text(input), input.size, opts,
            sender, sender_len, body, body_len, reach, reach_len);
        integer(&out, summary.status);
        integer(&out, summary.is_hc);
        integer(&out, summary.flags);
        integer(&out, summary.required_sender_len);
        string(&out, sender, summary.written_sender_len);
        integer(&out, summary.required_body_len);
        string(&out, body, summary.written_body_len);
        integer(&out, summary.required_reach_len);
        string(&out, reach, summary.written_reach_len);
    }
    free(sender);
    free(body);
    free(reach);
    input_close(input);
    return result(env, &out);
}

JNIEXPORT jbyteArray JNICALL JNI_METHOD(cleanHc)(JNIEnv *env, jobject self, jbyteArray source, jint cap) {
    (void)self;
    Input input = input_open(env, source);
    if (!input.data) return NULL;
    size_t len = capacity(cap, input.size);
    char *cleaned = allocate(len, 1);
    Bytes out = {0};
    if (!cleaned) out.failed = true;
    else {
        CHcCleanResult clean = chc_clean_text(input_text(input), input.size, cleaned, len);
        integer(&out, clean.status);
        integer(&out, clean.required_len);
        string(&out, cleaned, clean.written_len);
    }
    free(cleaned);
    input_close(input);
    return result(env, &out);
}
