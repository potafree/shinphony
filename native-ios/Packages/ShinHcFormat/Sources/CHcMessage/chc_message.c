#include "chc_message.h"

/* C99 compile-time ABI checks also run on the iOS cross compiler. */
#define ABI_ASSERT(name, condition) typedef char name[(condition) ? 1 : -1]
ABI_ASSERT(status_width, sizeof(CHcStatus) == 4);
ABI_ASSERT(slice_layout, sizeof(CHcSlice) == 8 && offsetof(CHcSlice, len) == 4);
ABI_ASSERT(attr_layout, sizeof(CHcAttr) == 16 && offsetof(CHcAttr, value) == 8);
ABI_ASSERT(segment_layout, sizeof(CHcSegment) == 104 && offsetof(CHcSegment, raw) == 8
           && offsetof(CHcSegment, sender_addr) == 80 && offsetof(CHcSegment, attr_off) == 96);
ABI_ASSERT(stats_layout, sizeof(CHcParseStats) == 32 && offsetof(CHcParseStats, work_units) == 28);
ABI_ASSERT(summary_layout, offsetof(CHcSummaryResult, required_sender_len) == (sizeof(size_t) == 8 ? 16 : 12)
           && sizeof(CHcSummaryResult) == offsetof(CHcSummaryResult, required_sender_len) + 6 * sizeof(size_t));
ABI_ASSERT(clean_layout, sizeof(CHcCleanResult) == offsetof(CHcCleanResult, required_len) + 2 * sizeof(size_t));
#undef ABI_ASSERT

typedef struct {
    const unsigned char *bytes;
    uint32_t len, pos, opts, code_run, work;
    int leading, ambiguous_leading;
    CHcStatus status;
} Scanner;

typedef struct {
    CHcAttr attrs[CHC_MAX_ATTRS];
    uint32_t count, end, work;
    int self_closing;
} Tag;

typedef struct {
    char *out;
    size_t cap, required, written;
} Writer;

static int space(unsigned char c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static int alpha(unsigned char c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

static int digit(unsigned char c)
{
    return c >= '0' && c <= '9';
}

static int key_start(unsigned char c)
{
    return alpha(c) || c == '_';
}

static int key_next(unsigned char c)
{
    return key_start(c) || digit(c) || c == '-';
}

static CHcSlice slice(uint32_t start, uint32_t end)
{
    CHcSlice result = {start, end - start};
    return result;
}

static int equal_bytes(const unsigned char *a, const unsigned char *b, size_t n)
{
    for (size_t i = 0; i < n; i++) if (a[i] != b[i]) return 0;
    return 1;
}

static int key_is(const unsigned char *s, CHcSlice key, const char *name, uint32_t len)
{
    return key.len == len && equal_bytes(s + key.off, (const unsigned char *)name, len);
}

/* Integer-address subtraction avoids pointer ordering across unrelated
 * objects, and avoids wraparound from computing pointer + capacity. */
static int overlap(const void *a, size_t an, const void *b, size_t bn)
{
    if (!an || !bn) return 0;
    uintptr_t x = (uintptr_t)a, y = (uintptr_t)b;
    return x <= y ? y - x < an : x - y < bn;
}

static CHcStatus input_status(const char *input, size_t len)
{
    if (!input && len) return CHC_ERR_INVALID_ARG;
    if (len > CHC_MAX_INPUT_BYTES) return CHC_ERR_INPUT_TOO_LARGE;
    return CHC_OK;
}

/* Escape payload is never interpreted. Unterminated OSC consumes the
 * remaining bounded input. CSI stops at its final byte or invalid syntax. */
static uint32_t skip_escape(const unsigned char *s, uint32_t i, uint32_t n)
{
    if (++i == n) return i;
    if (s[i] == ']') {
        for (i++; i < n; i++) {
            if (s[i] == 7) return i + 1;
            if (s[i] == 27 && i + 1 < n && s[i + 1] == '\\') return i + 2;
        }
        return n;
    }
    if (s[i] == '[') {
        i++;
        while (i < n && s[i] >= 0x30 && s[i] <= 0x3f) i++;
        while (i < n && s[i] >= 0x20 && s[i] <= 0x2f) i++;
        if (i < n && s[i] >= 0x40 && s[i] <= 0x7e) i++;
        return i;
    }
    return s[i] >= 0x20 && s[i] <= 0x7e ? i + 1 : i;
}

/* Only exact raw syntax is accepted. ANSI is skipped outside tags, never
 * inside attribute syntax, so every accepted slice is contiguous. */
static CHcStatus read_tag(const unsigned char *s, uint32_t n, uint32_t start, Tag *tag)
{
    uint32_t i = start + 3;
    uint32_t limit = n - start > CHC_MAX_TAG_BYTES ? start + CHC_MAX_TAG_BYTES : n;
    tag->count = 0;
    tag->work = 0;
    tag->self_closing = 0;
    int needs_space = 0;
    while (i < limit) {
        int separated = space(s[i]);
        while (i < limit && space(s[i])) i++;
        if (i == limit) break;
        if (s[i] == '>') {
            tag->end = i + 1;
            return CHC_OK;
        }
        if (s[i] == '/') {
            if (i + 1 == limit) { i++; break; }
            if (s[i + 1] == '>') {
                tag->self_closing = 1;
                tag->end = i + 2;
                return CHC_OK;
            }
        }
        if ((needs_space && !separated) || !key_start(s[i]) || tag->count == CHC_MAX_ATTRS) {
            tag->end = i;
            return CHC_ERR_MALFORMED;
        }
        uint32_t key_start_pos = i++;
        while (i < limit && key_next(s[i])) i++;
        CHcSlice key = slice(key_start_pos, i);
        if (i == limit) break;
        if (s[i++] != '=') {
            tag->end = i - 1;
            return CHC_ERR_MALFORMED;
        }
        int duplicate = 0;
        for (uint32_t j = 0; j < tag->count; j++) {
            CHcSlice previous = tag->attrs[j].key;
            if (key.len == previous.len) {
                tag->work += key.len;
                if (equal_bytes(s + key.off, s + previous.off, key.len)) {
                    duplicate = 1;
                    break;
                }
            }
        }
        if (i == limit) {
            if (duplicate) {
                tag->end = n;
                return CHC_ERR_MALFORMED;
            }
            break;
        }
        unsigned char quote = s[i];
        if (quote != '"' && quote != '\'') {
            tag->end = i;
            return CHC_ERR_MALFORMED;
        }
        uint32_t value_start = ++i;
        int invalid = 0;
        while (i < limit && s[i] != quote) {
            if (s[i] == 27) invalid = 1;
            i++;
        }
        if (i == limit) {
            if (limit < n || invalid || duplicate) {
                /* Ambiguous quote boundary: consume the remainder as plain. */
                tag->end = n;
                return CHC_ERR_MALFORMED;
            }
            break;
        }
        CHcSlice value = slice(value_start, i++);
        if (invalid || duplicate) {
            tag->end = invalid ? n : i;
            return CHC_ERR_MALFORMED;
        }
        tag->attrs[tag->count++] = (CHcAttr){key, value};
        needs_space = 1;
    }
    tag->end = n;
    return limit == n ? CHC_ERR_INCOMPLETE : CHC_ERR_MALFORMED;
}

static int is_open(const unsigned char *s, uint32_t i, uint32_t n)
{
    return n - i >= 3 && s[i] == '<' && s[i + 1] == 'h' && s[i + 2] == 'c'
        && (n - i == 3 || s[i + 3] == '>' || s[i + 3] == '/' || space(s[i + 3]));
}

static int is_close(const unsigned char *s, uint32_t i, uint32_t n)
{
    return n - i >= 5 && equal_bytes(s + i, (const unsigned char *)"</hc>", 5);
}

/* A single monotonic lexer cursor. Matching inline backtick runs close
 * only at equal length; runs >= 3 are fences closed by >= opener length.
 * Backslash escapes protect the next backslash, backtick or angle bracket.
 * An unmatched code span conservatively suppresses tags through EOF. */
static int skip_literal(Scanner *scanner)
{
    const unsigned char *s = scanner->bytes;
    uint32_t i = scanner->pos, n = scanner->len;
    if ((scanner->opts & CHC_OPT_IGNORE_ANSI) && s[i] == 27) {
        scanner->pos = skip_escape(s, i, n);
        return 1;
    }
    if (!scanner->code_run && s[i] == '\\' && i + 1 < n && (s[i + 1] == '\\' || s[i + 1] == '<' || s[i + 1] == '`')) {
        scanner->pos += 2;
        scanner->leading = 0;
        return 1;
    }
    if ((scanner->opts & CHC_OPT_RESPECT_CODE_SPANS) && s[i] == '`') {
        uint32_t end = i + 1;
        while (end < n && s[end] == '`') end++;
        uint32_t run = end - i;
        if (!scanner->code_run) scanner->code_run = run;
        else if (run == scanner->code_run || (scanner->code_run >= 3 && run >= scanner->code_run))
            scanner->code_run = 0;
        scanner->pos = end;
        scanner->leading = 0;
        return 1;
    }
    if (scanner->code_run) {
        scanner->pos++;
        return 1;
    }
    return 0;
}

static void split_sender(const unsigned char *s, CHcSegment *seg)
{
    uint32_t begin = seg->attr_from.off, end = begin + seg->attr_from.len;
    while (begin < end && space(s[begin])) begin++;
    while (end > begin && space(s[end - 1])) end--;
    uint32_t token = begin;
    while (token < end && !space(s[token])) token++;
    uint32_t address = begin;
    uint32_t slash = begin;
    while (slash < token && s[slash] != '/') slash++;
    if (slash < token) {
        int valid = slash > begin && slash - begin <= 64 && (alpha(s[begin]) || digit(s[begin]));
        for (uint32_t i = begin; valid && i < slash; i++)
            valid = alpha(s[i]) || digit(s[i]) || s[i] == '.' || s[i] == '_' || s[i] == '-';
        if (valid) address = slash + 1;
    }
    int valid = token - address >= 2 && s[address] == 't';
    for (uint32_t i = address + 1; valid && i < token; i++)
        valid = digit(s[i]) || (s[i] >= 'a' && s[i] <= 'z');
    if (valid) {
        if (address != begin) seg->sender_machine = slice(begin, slash);
        seg->sender_addr = slice(begin, token);
        while (token < end && space(s[token])) token++;
        if (token < end) seg->sender_name = slice(token, end);
    } else if (begin < end) {
        seg->sender_name = slice(begin, end);
    }
}

static void assign_attrs(const unsigned char *s, const Tag *tag, CHcSegment *seg)
{
    for (uint32_t i = 0; i < tag->count; i++) {
        CHcAttr attr = tag->attrs[i];
        if (key_is(s, attr.key, "from", 4)) seg->attr_from = attr.value;
        else if (key_is(s, attr.key, "to", 2)) seg->attr_to = attr.value;
        else if (key_is(s, attr.key, "reach", 5)) seg->attr_reach = attr.value;
        else if (key_is(s, attr.key, "kind", 4)) seg->attr_kind = attr.value;
    }
    split_sender(s, seg);
    seg->attr_count = tag->count;
}

static void note_failure(Scanner *scanner, CHcStatus status, int leading)
{
    if (scanner->status != CHC_ERR_MALFORMED) scanner->status = status;
    if (leading) scanner->ambiguous_leading = 1;
}

static int next_message(Scanner *scanner, CHcSegment *seg, Tag *outer)
{
    const unsigned char *s = scanner->bytes;
    uint32_t n = scanner->len;
    while (scanner->pos < n) {
        uint32_t start = scanner->pos;
        scanner->work++;
        if (skip_literal(scanner)) {
            scanner->work += scanner->pos - start;
            continue;
        }
        int leading = scanner->leading;
        if (!space(s[start])) scanner->leading = 0;
        if (!is_open(s, start, n)) {
            scanner->pos++;
            continue;
        }
        int allow_truncated = leading && (scanner->opts & CHC_OPT_ALLOW_TRUNCATED);
        CHcStatus status = read_tag(s, n, start, outer);
        scanner->pos = outer->end;
        scanner->work += outer->end - start + outer->work;
        if (status != CHC_OK && !(status == CHC_ERR_INCOMPLETE && allow_truncated)) {
            note_failure(scanner, status, leading);
            continue;
        }
        *seg = (CHcSegment){0};
        seg->kind = CHC_SEG_HC_MESSAGE;
        seg->open_tag = slice(start, scanner->pos);
        assign_attrs(s, outer, seg);
        if (status == CHC_ERR_INCOMPLETE) {
            seg->flags = CHC_FLAG_TRUNCATED_TAG;
        } else if (outer->self_closing) {
            seg->flags = CHC_FLAG_COMPLETE | CHC_FLAG_SELF_CLOSING;
        } else {
            uint32_t body_start = scanner->pos, body_end = n, depth = 1;
            while (scanner->pos < n) {
                uint32_t pos = scanner->pos;
                scanner->work++;
                if (skip_literal(scanner)) {
                    scanner->work += scanner->pos - pos;
                    continue;
                }
                if (is_close(s, pos, n)) {
                    scanner->pos += 5;
                    scanner->work += 5;
                    if (--depth == 0) {
                        seg->body = slice(body_start, pos);
                        seg->close_tag = slice(pos, scanner->pos);
                        seg->flags |= CHC_FLAG_COMPLETE;
                        break;
                    }
                } else if (allow_truncated && depth == 1 && n - pos >= 3 && n - pos < 5
                           && equal_bytes(s + pos, (const unsigned char *)"</hc>", n - pos)) {
                    /* A known truncated envelope can end inside its closing tag. */
                    body_end = pos;
                    scanner->pos = n;
                    break;
                } else if (is_open(s, pos, n)) {
                    Tag inner;
                    status = read_tag(s, n, pos, &inner);
                    scanner->work += inner.end - pos + inner.work;
                    if (status != CHC_OK || depth == CHC_MAX_DEPTH) {
                        note_failure(scanner, status == CHC_OK ? CHC_ERR_MALFORMED : status, leading);
                        scanner->pos = n;
                        return 0;
                    }
                    scanner->pos = inner.end;
                    if (!inner.self_closing) depth++;
                    seg->flags |= CHC_FLAG_NESTED_HC;
                } else {
                    scanner->pos++;
                }
            }
            if (depth) {
                if (!allow_truncated || depth != 1) {
                    note_failure(scanner, CHC_ERR_INCOMPLETE, leading);
                    return 0;
                }
                seg->body = slice(body_start, body_end);
                seg->flags |= CHC_FLAG_TRUNCATED_BODY;
            }
        }
        seg->raw = slice(start, scanner->pos);
        return 1;
    }
    return 0;
}

static void emit(CHcParseStats *stats, CHcSegment *segs, uint32_t seg_cap,
                 CHcAttr *attrs, uint32_t attr_cap, CHcSegment seg, const Tag *tag)
{
    stats->required_segment_count++;
    stats->required_attr_count += seg.attr_count;
    if (stats->status == CHC_ERR_CAP_EXCEEDED || stats->stored_segment_count == seg_cap
        || seg.attr_count > attr_cap - stats->stored_attr_count) {
        stats->status = CHC_ERR_CAP_EXCEEDED;
        return;
    }
    seg.attr_off = stats->stored_attr_count;
    for (uint32_t i = 0; i < seg.attr_count; i++)
        attrs[stats->stored_attr_count++] = tag->attrs[i];
    segs[stats->stored_segment_count++] = seg;
}

static void emit_plain(CHcParseStats *stats, CHcSegment *segs, uint32_t seg_cap,
                       CHcAttr *attrs, uint32_t attr_cap, uint32_t start, uint32_t end)
{
    if (start == end) return;
    CHcSegment plain = {0};
    plain.raw = slice(start, end);
    emit(stats, segs, seg_cap, attrs, attr_cap, plain, NULL);
}

CHcParseStats chc_parse_document(const char *utf8, size_t len, uint32_t opts,
                                CHcSegment *segs, uint32_t seg_cap,
                                CHcAttr *attrs, uint32_t attr_cap)
{
    CHcParseStats result = {0};
    result.status = input_status(utf8, len);
    if (result.status != CHC_OK) return result;
    if ((!segs && seg_cap) || (!attrs && attr_cap)
        || (uint64_t)seg_cap * sizeof *segs > SIZE_MAX
        || (uint64_t)attr_cap * sizeof *attrs > SIZE_MAX) {
        result.status = CHC_ERR_INVALID_ARG;
        return result;
    }
    size_t sb = (size_t)seg_cap * sizeof *segs, ab = (size_t)attr_cap * sizeof *attrs;
    if (overlap(utf8, len, segs, sb) || overlap(utf8, len, attrs, ab) || overlap(segs, sb, attrs, ab)) {
        result.status = CHC_ERR_INVALID_ARG;
        return result;
    }
    Scanner scanner = {(const unsigned char *)utf8, (uint32_t)len, 0, opts, 0, 0, 1, 0, CHC_OK};
    CHcSegment seg;
    Tag tag;
    uint32_t end = 0;
    while (next_message(&scanner, &seg, &tag)) {
        emit_plain(&result, segs, seg_cap, attrs, attr_cap, end, seg.raw.off);
        emit(&result, segs, seg_cap, attrs, attr_cap, seg, &tag);
        end = seg.raw.off + seg.raw.len;
        result.hc_message_count++;
    }
    emit_plain(&result, segs, seg_cap, attrs, attr_cap, end, (uint32_t)len);
    result.scanned_bytes = scanner.pos;
    result.work_units = scanner.work;
    if (result.status != CHC_ERR_CAP_EXCEEDED)
        result.status = scanner.status != CHC_OK ? scanner.status :
            (result.hc_message_count ? CHC_OK : CHC_NO_MATCH);
    return result;
}

static int scalar_valid(uint32_t cp)
{
    return cp <= 0x10ffff && !(cp >= 0xd800 && cp <= 0xdfff);
}

static uint32_t decode_scalar(const unsigned char *s, uint32_t n, uint32_t *width)
{
    unsigned char c = s[0];
    *width = 1;
    if (c < 128) return c;
    uint32_t count, cp, minimum;
    if (c >= 0xc2 && c <= 0xdf) { count = 2; cp = c & 31; minimum = 0x80; }
    else if (c >= 0xe0 && c <= 0xef) { count = 3; cp = c & 15; minimum = 0x800; }
    else if (c >= 0xf0 && c <= 0xf4) { count = 4; cp = c & 7; minimum = 0x10000; }
    else return 0xfffd;
    if (count > n) return 0xfffd;
    for (uint32_t i = 1; i < count; i++) {
        if ((s[i] & 0xc0) != 0x80) return 0xfffd;
        cp = (cp << 6) | (s[i] & 63);
    }
    if (cp < minimum || !scalar_valid(cp)) return 0xfffd;
    *width = count;
    return cp;
}

static int entity(const unsigned char *s, uint32_t n, uint32_t *width, uint32_t *cp)
{
    if (n < 4) return 0;
    if (s[1] == '#') {
        uint32_t i = 2, base = 10, value = 0;
        if (i < n && (s[i] == 'x' || s[i] == 'X')) { i++; base = 16; }
        uint32_t first = i;
        int overflowed = 0;
        while (i < n && s[i] != ';') {
            uint32_t d;
            if (digit(s[i])) d = s[i] - '0';
            else if (s[i] >= 'a' && s[i] <= 'f') d = s[i] - 'a' + 10u;
            else if (s[i] >= 'A' && s[i] <= 'F') d = s[i] - 'A' + 10u;
            else return 0;
            if (d >= base) return 0;
            if (value > (0x10ffffu - d) / base) overflowed = 1;
            if (!overflowed) value = value * base + d;
            i++;
        }
        if (i == n || i == first || overflowed || !scalar_valid(value)) return 0;
        *width = i + 1;
        *cp = value;
        return 1;
    }
    static const struct { const char *name; uint32_t len, cp; } names[] = {
        {"&lt;", 4, '<'}, {"&gt;", 4, '>'}, {"&amp;", 5, '&'},
        {"&quot;", 6, '"'}, {"&apos;", 6, '\''}
    };
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
        if (n >= names[i].len && equal_bytes(s, (const unsigned char *)names[i].name, names[i].len)) {
            *width = names[i].len;
            *cp = names[i].cp;
            return 1;
        }
    }
    return 0;
}

static void write_scalar(Writer *writer, uint32_t cp)
{
    if (cp < 0x20 || (cp >= 0x7f && cp <= 0x9f)
        || (cp >= 0x202a && cp <= 0x202e) || (cp >= 0x2066 && cp <= 0x2069)) return;
    unsigned char bytes[4];
    uint32_t count;
    if (cp < 0x80) {
        count = 1; bytes[0] = (unsigned char)cp;
    } else {
        count = cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
        for (uint32_t i = count - 1; i > 0; i--) {
            bytes[i] = (unsigned char)(0x80 | (cp & 63));
            cp >>= 6;
        }
        bytes[0] = (unsigned char)((count == 2 ? 0xc0 : count == 3 ? 0xe0 : 0xf0) | cp);
    }
    /* Once a scalar cannot fit, preserve the prefix even if subsequent
     * smaller scalars fit. Length expansion is bounded by 3 * input + 3. */
    if (writer->written == writer->required && writer->cap
        && count <= writer->cap - 1 - writer->written) {
        for (uint32_t i = 0; i < count; i++) writer->out[writer->written++] = (char)bytes[i];
    }
    writer->required += count;
}

static void clean(Writer *writer, const unsigned char *s, CHcSlice span)
{
    uint32_t end = span.off + span.len;
    for (uint32_t i = span.off; i < end;) {
        if (s[i] == 27) { i = skip_escape(s, i, end); continue; }
        uint32_t width, cp;
        if (s[i] != '&' || !entity(s + i, end - i, &width, &cp))
            cp = decode_scalar(s + i, end - i, &width);
        write_scalar(writer, cp);
        i += width;
    }
}

static void terminate(Writer *writer)
{
    if (writer->cap) writer->out[writer->written] = 0;
}

CHcCleanResult chc_clean_text(const char *utf8, size_t len, char *out, size_t cap)
{
    CHcCleanResult result = {0};
    result.status = input_status(utf8, len);
    if (result.status != CHC_OK) return result;
    if ((!out && cap) || overlap(utf8, len, out, cap)) {
        result.status = CHC_ERR_INVALID_ARG;
        return result;
    }
    Writer writer = {out, cap, 0, 0};
    clean(&writer, (const unsigned char *)utf8, slice(0, (uint32_t)len));
    terminate(&writer);
    result.written_len = writer.written;
    result.required_len = writer.required;
    if (writer.written != writer.required) result.status = CHC_ERR_CAP_EXCEEDED;
    return result;
}

CHcSummaryResult chc_format_summary(const char *utf8, size_t len, uint32_t opts,
                                   char *sender, size_t sender_cap,
                                   char *body, size_t body_cap,
                                   char *reach, size_t reach_cap)
{
    CHcSummaryResult result = {0};
    result.status = input_status(utf8, len);
    if (result.status != CHC_OK) return result;
    if ((!sender && sender_cap) || (!body && body_cap) || (!reach && reach_cap)
        || overlap(utf8, len, sender, sender_cap) || overlap(utf8, len, body, body_cap)
        || overlap(utf8, len, reach, reach_cap) || overlap(sender, sender_cap, body, body_cap)
        || overlap(sender, sender_cap, reach, reach_cap) || overlap(body, body_cap, reach, reach_cap)) {
        result.status = CHC_ERR_INVALID_ARG;
        return result;
    }
    Writer sender_writer = {sender, sender_cap, 0, 0};
    Writer body_writer = {body, body_cap, 0, 0};
    Writer reach_writer = {reach, reach_cap, 0, 0};
    Scanner scanner = {(const unsigned char *)utf8, (uint32_t)len, 0, opts, 0, 0, 1, 0, CHC_OK};
    CHcSegment seg;
    Tag tag;
    int found = next_message(&scanner, &seg, &tag);
    if ((opts & CHC_OPT_ALLOW_TRUNCATED) && scanner.ambiguous_leading) {
        result.status = scanner.status;
    } else if (found) {
        result.is_hc = 1;
        result.flags = seg.flags;
        clean(&sender_writer, scanner.bytes, seg.sender_name);
        int name = sender_writer.required != 0;
        if (seg.sender_addr.len) {
            if (name) { write_scalar(&sender_writer, ' '); write_scalar(&sender_writer, '('); }
            clean(&sender_writer, scanner.bytes, seg.sender_addr);
            if (name) write_scalar(&sender_writer, ')');
        }
        clean(&body_writer, scanner.bytes, seg.body);
        clean(&reach_writer, scanner.bytes, seg.attr_reach);
    } else {
        result.status = scanner.status == CHC_OK ? CHC_NO_MATCH : scanner.status;
        clean(&body_writer, scanner.bytes, slice(0, (uint32_t)len));
    }
    terminate(&sender_writer);
    terminate(&body_writer);
    terminate(&reach_writer);
    result.required_sender_len = sender_writer.required;
    result.written_sender_len = sender_writer.written;
    result.required_body_len = body_writer.required;
    result.written_body_len = body_writer.written;
    result.required_reach_len = reach_writer.required;
    result.written_reach_len = reach_writer.written;
    if (sender_writer.written != sender_writer.required || body_writer.written != body_writer.required
        || reach_writer.written != reach_writer.required) result.status = CHC_ERR_CAP_EXCEEDED;
    return result;
}
