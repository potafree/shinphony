#include "chc_message.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#undef NDEBUG
#include <assert.h>

/* The shared fixture is an array of fixed-position arrays. This test-only
 * reader handles JSON strings (including escaped controls and BMP scalars). */
static void whitespace(FILE *file)
{
    int c;
    do { c = fgetc(file); } while (c == ' ' || c == '\n' || c == '\r' || c == '\t');
    if (c != EOF) ungetc(c, file);
}

static void expect(FILE *file, int expected)
{
    whitespace(file);
    int actual = fgetc(file);
    if (actual != expected) {
        fprintf(stderr, "JSON expected %c, got %c\n", expected, actual);
        abort();
    }
}

static void string(FILE *file, char *out, size_t cap)
{
    size_t i = 0;
    expect(file, '"');
    for (;;) {
        int c = fgetc(file);
        assert(c != EOF && i + 4 < cap);
        if (c == '"') break;
        if (c == '\\') {
            c = fgetc(file);
            switch (c) {
                case 'n': c = '\n'; break;
                case 'r': c = '\r'; break;
                case 't': c = '\t'; break;
                case 'b': c = '\b'; break;
                case 'f': c = '\f'; break;
                case 'u': {
                    char hex[5] = {0};
                    assert(fread(hex, 1, 4, file) == 4);
                    unsigned long cp = strtoul(hex, NULL, 16);
                    if (cp < 128) c = (int)cp;
                    else if (cp < 2048) {
                        out[i++] = (char)(0xc0 | (cp >> 6));
                        c = 0x80 | (cp & 63);
                    } else {
                        out[i++] = (char)(0xe0 | (cp >> 12));
                        out[i++] = (char)(0x80 | ((cp >> 6) & 63));
                        c = 0x80 | (cp & 63);
                    }
                    break;
                }
            }
        }
        out[i++] = (char)c;
    }
    out[i] = 0;
}

static unsigned number(FILE *file)
{
    unsigned result;
    whitespace(file);
    assert(fscanf(file, "%u", &result) == 1);
    return result;
}

static void vectors(const char *path)
{
    FILE *file = fopen(path, "rb");
    assert(file);
    unsigned count = 0;
    expect(file, '[');
    for (;;) {
        char name[128], input[2048], sender[512], body[2048], reach[512];
        char actual_sender[512], actual_body[2048], actual_reach[512];
        expect(file, '[');
        string(file, name, sizeof name); expect(file, ',');
        string(file, input, sizeof input); expect(file, ',');
        unsigned opts = number(file); expect(file, ',');
        unsigned is_hc = number(file); expect(file, ',');
        string(file, sender, sizeof sender); expect(file, ',');
        string(file, body, sizeof body); expect(file, ',');
        string(file, reach, sizeof reach); expect(file, ',');
        unsigned truncated = number(file); expect(file, ']');
        CHcSummaryResult result = chc_format_summary(input, strlen(input), opts,
            actual_sender, sizeof actual_sender, actual_body, sizeof actual_body,
            actual_reach, sizeof actual_reach);
        if ((unsigned)result.is_hc != is_hc || strcmp(sender, actual_sender) ||
            strcmp(body, actual_body) || strcmp(reach, actual_reach) ||
            !!(result.flags & (CHC_FLAG_TRUNCATED_BODY | CHC_FLAG_TRUNCATED_TAG)) != truncated) {
            fprintf(stderr, "Vector failed: %s\n", name);
            abort();
        }
        assert(result.written_sender_len == strlen(sender));
        assert(result.written_body_len == strlen(body));
        assert(result.written_reach_len == strlen(reach));
        count++;
        whitespace(file);
        int c = fgetc(file);
        if (c == ']') break;
        assert(c == ',');
    }
    fclose(file);
    printf("Shared vectors: %u\n", count);
}

static void capacities(void)
{
    const char text[] = "A中🙂B";
    const size_t prefix[] = {0, 0, 1, 1, 1, 4, 4, 4, 4, 8, 9};
    for (size_t cap = 0; cap <= sizeof text; cap++) {
        char out[sizeof text];
        memset(out, 0x55, sizeof out);
        CHcCleanResult result = chc_clean_text(text, sizeof text - 1, cap ? out : NULL, cap);
        assert(result.required_len == 9);
        assert(result.written_len == prefix[cap]);
        if (cap) {
            assert(out[result.written_len] == 0);
            assert(!memcmp(out, text, prefix[cap]));
        }
    }
    const char controls[] = "A\0\x01\x7f\xc2\x85&#0;&#x202e;\xe2\x81\xa6" "B";
    char out[32];
    CHcCleanResult result = chc_clean_text(controls, sizeof controls - 1, out, sizeof out);
    assert(result.required_len == 2 && !strcmp(out, "AB"));
    const char invalid[] = "\xc0\xaf\xed\xa0\x80";
    result = chc_clean_text(invalid, sizeof invalid - 1, out, sizeof out);
    assert(result.required_len == 15);
}

static size_t scalar_prefix(const char *text, size_t cap)
{
    size_t n = strlen(text);
    if (!cap) return 0;
    if (n < cap) return n;
    n = cap - 1;
    while (n && ((unsigned char)text[n] & 0xc0) == 0x80) n--;
    return n;
}

static void summary_capacities(void)
{
    const char source[] = "<hc from='t7 中' reach='🙂中'>A中🙂B</hc>";
    const char *expected[] = {"中 (t7)", "A中🙂B", "🙂中"};
    for (size_t cap = 0; cap <= 10; cap++) {
        char sender[12], body[12], reach[12];
        CHcSummaryResult r = chc_format_summary(source, sizeof source - 1, 0,
            cap ? sender : NULL, cap, cap ? body : NULL, cap, cap ? reach : NULL, cap);
        size_t required[] = {r.required_sender_len, r.required_body_len, r.required_reach_len};
        size_t written[] = {r.written_sender_len, r.written_body_len, r.written_reach_len};
        const char *actual[] = {sender, body, reach};
        assert(r.is_hc && r.status == (cap < 10 ? CHC_ERR_CAP_EXCEEDED : CHC_OK));
        for (unsigned i = 0; i < 3; i++) {
            assert(required[i] == strlen(expected[i]));
            assert(written[i] == scalar_prefix(expected[i], cap));
            if (cap) {
                assert(actual[i][written[i]] == 0);
                assert(!memcmp(actual[i], expected[i], written[i]));
            }
        }
    }
}

static void bounds(void)
{
    const char input[] = "a<hc from='t7 review' x='2'>body</hc>z";
    CHcSegment segs[3];
    CHcAttr attrs[2];
    CHcParseStats stats = chc_parse_document(input, sizeof input - 1, 0, segs, 3, attrs, 2);
    assert(stats.status == CHC_OK && stats.stored_segment_count == 3);
    assert(stats.required_attr_count == 2 && stats.stored_attr_count == 2);
    assert(segs[1].attr_off == 0 && segs[1].attr_count == 2);
    assert(segs[1].sender_addr.len == 2 && segs[1].sender_name.len == 6);
    assert(segs[1].body.len == 4 && !memcmp(input + segs[1].body.off, "body", 4));
    stats = chc_parse_document(input, sizeof input - 1, 0, segs, 3, attrs, 1);
    assert(stats.status == CHC_ERR_CAP_EXCEEDED && stats.stored_segment_count == 1);
    assert(stats.stored_attr_count == 0 && stats.required_segment_count == 3 && stats.required_attr_count == 2);
    assert(chc_parse_document(NULL, 1, 0, NULL, 0, NULL, 0).status == CHC_ERR_INVALID_ARG);
    assert(chc_parse_document(input, CHC_MAX_INPUT_BYTES + 1u, 0, NULL, 0, NULL, 0).status == CHC_ERR_INPUT_TOO_LARGE);
    char shared[32] = "hello";
    assert(chc_clean_text(shared, 5, shared + 1, 6).status == CHC_ERR_INVALID_ARG);
    assert(chc_format_summary(input, sizeof input - 1, 0, shared, 8, shared + 4, 8, NULL, 0).status == CHC_ERR_INVALID_ARG);
    assert(chc_parse_document(input, sizeof input - 1, 0, segs, 1, (CHcAttr *)segs, 1).status == CHC_ERR_INVALID_ARG);
}

static void adversarial(void)
{
    static char text[102400];
    for (size_t i = 0; i < sizeof text; i += 5) memcpy(text + i, "<hc/>", 5);
    CHcParseStats stats = chc_parse_document(text, sizeof text, 0, NULL, 0, NULL, 0);
    assert(stats.required_segment_count == 20480 && stats.hc_message_count == 20480);
    assert(stats.scanned_bytes == sizeof text);
    assert(stats.work_units <= 4 * sizeof text);
    printf("Repeated self-close: %u segments, %u scanned bytes, %u work units\n",
           stats.required_segment_count, stats.scanned_bytes, stats.work_units);
    char body[8];
    assert(chc_format_summary(text, sizeof text, 0, NULL, 0, body, sizeof body, NULL, 0).is_hc);
    for (size_t i = 0; i < sizeof text; i += 4) memcpy(text + i, "<hc ", 4);
    stats = chc_parse_document(text, sizeof text, 0, NULL, 0, NULL, 0);
    assert(stats.scanned_bytes == sizeof text);
    assert(stats.hc_message_count == 0 && stats.work_units <= 4 * sizeof text);
    printf("Repeated open: %u scanned bytes, %u work units\n", stats.scanned_bytes, stats.work_units);
    CHcSegment plain;
    for (size_t i = 0; i < sizeof text; i += 4) memcpy(text + i, "<hc>", 4);
    stats = chc_parse_document(text, sizeof text, 0, &plain, 1, NULL, 0);
    assert(stats.status == CHC_ERR_MALFORMED && stats.hc_message_count == 0);
    assert(stats.scanned_bytes == sizeof text && stats.work_units <= 4 * sizeof text);
    assert(plain.raw.off == 0 && plain.raw.len == sizeof text);
    printf("Nested prefix: %u scanned bytes, %u work units\n", stats.scanned_bytes, stats.work_units);
    text[0] = 27;
    text[1] = ']';
    stats = chc_parse_document(text, sizeof text, CHC_OPT_IGNORE_ANSI, &plain, 1, NULL, 0);
    assert(stats.status == CHC_NO_MATCH && stats.scanned_bytes == sizeof text);
    assert(stats.hc_message_count == 0 && stats.work_units <= 4 * sizeof text);
    assert(chc_clean_text(text, sizeof text, body, sizeof body).required_len == 0 && !body[0]);
    printf("Unterminated OSC: %u scanned bytes, %u work units\n", stats.scanned_bytes, stats.work_units);
}

static void recognition_limits(void)
{
    char input[2048], output[32];
    CHcSegment segs[2];
    CHcAttr attrs[CHC_MAX_ATTRS];
    size_t len = 0;
    for (unsigned i = 0; i < CHC_MAX_DEPTH; i++) {
        memcpy(input + len, "<hc>", 4);
        len += 4;
    }
    for (unsigned i = 0; i < CHC_MAX_DEPTH; i++) {
        memcpy(input + len, "</hc>", 5);
        len += 5;
    }
    CHcParseStats stats = chc_parse_document(input, len, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_OK && stats.hc_message_count == 1);
    assert(segs[0].flags & CHC_FLAG_NESTED_HC);
    memmove(input + 4, input, len);
    memcpy(input, "<hc>", 4);
    memcpy(input + len + 4, "</hc>", 5);
    stats = chc_parse_document(input, len + 9, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_ERR_MALFORMED && stats.hc_message_count == 0);
    len = 4 * CHC_MAX_DEPTH;
    for (size_t i = 0; i < len; i += 4) memcpy(input + i, "<hc>", 4);
    memcpy(input + len, "<hc/>", 5);
    len += 5;
    for (unsigned i = 0; i < CHC_MAX_DEPTH; i++) {
        memcpy(input + len, "</hc>", 5);
        len += 5;
    }
    stats = chc_parse_document(input, len, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_ERR_MALFORMED && stats.hc_message_count == 0);

    len = (size_t)snprintf(input, sizeof input, "<hc");
    for (unsigned i = 0; i < CHC_MAX_ATTRS; i++) len += (size_t)snprintf(input + len, sizeof input - len, " a%u='v'", i);
    memcpy(input + len, "/>", 2);
    stats = chc_parse_document(input, len + 2, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_OK && stats.required_attr_count == CHC_MAX_ATTRS);
    memcpy(input + len, " extra='v'/>", 12);
    stats = chc_parse_document(input, len + 12, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_ERR_MALFORMED && stats.hc_message_count == 0);

    memcpy(input, "<hc a='", 7);
    memset(input + 7, 'x', CHC_MAX_TAG_BYTES - 10);
    memcpy(input + CHC_MAX_TAG_BYTES - 3, "'/>", 3);
    stats = chc_parse_document(input, CHC_MAX_TAG_BYTES, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_OK);
    memmove(input + CHC_MAX_TAG_BYTES - 2, input + CHC_MAX_TAG_BYTES - 3, 3);
    input[CHC_MAX_TAG_BYTES - 3] = 'x';
    stats = chc_parse_document(input, CHC_MAX_TAG_BYTES + 1, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_ERR_MALFORMED && stats.hc_message_count == 0);

    const char incomplete[] = "<hc from='t7 rev";
    CHcSummaryResult summary = chc_format_summary(incomplete, sizeof incomplete - 1,
        CHC_OPT_ALLOW_TRUNCATED, output, sizeof output, NULL, 0, NULL, 0);
    assert(summary.is_hc && summary.flags == CHC_FLAG_TRUNCATED_TAG && !output[0]);
    stats = chc_parse_document(incomplete, sizeof incomplete - 1, 0, segs, 2, attrs, CHC_MAX_ATTRS);
    assert(stats.status == CHC_ERR_INCOMPLETE && segs[0].kind == CHC_SEG_PLAIN);
    assert(chc_parse_document(NULL, 0, 0, NULL, 0, NULL, 0).status == CHC_NO_MATCH);
    assert(chc_clean_text(NULL, 0, output, sizeof output).status == CHC_OK && !output[0]);

    const char entity_text[] = "&#xD800;&#1114112;&#999999999999999999999; &amp;lt;";
    char cleaned[128];
    CHcCleanResult clean = chc_clean_text(entity_text, sizeof entity_text - 1, cleaned, sizeof cleaned);
    assert(clean.status == CHC_OK);
    assert(!strcmp(cleaned, "&#xD800;&#1114112;&#999999999999999999999; &lt;"));
    const char ansi[] = "a\x1b]ignored\x1b\\b";
    assert(chc_clean_text(ansi, sizeof ansi - 1, cleaned, sizeof cleaned).written_len == 2);
    assert(!strcmp(cleaned, "ab"));
}

#define ALIGNMENT(type) offsetof(struct { char byte; type value; }, value)

static void abi_layout(void)
{
    assert(CHC_ABI_VERSION == 1 && sizeof(CHcStatus) == 4);
    assert(sizeof(CHcSlice) == 8 && ALIGNMENT(CHcSlice) == 4 && offsetof(CHcSlice, len) == 4);
    assert(sizeof(CHcAttr) == 16 && ALIGNMENT(CHcAttr) == 4 && offsetof(CHcAttr, value) == 8);
    assert(sizeof(CHcSegment) == 104 && ALIGNMENT(CHcSegment) == 4);
    assert(offsetof(CHcSegment, raw) == 8 && offsetof(CHcSegment, body) == 24);
    assert(offsetof(CHcSegment, sender_addr) == 80 && offsetof(CHcSegment, attr_off) == 96);
    assert(sizeof(CHcParseStats) == 32 && ALIGNMENT(CHcParseStats) == 4);
    assert(offsetof(CHcParseStats, work_units) == 28);
    assert(offsetof(CHcSummaryResult, required_sender_len) == (sizeof(size_t) == 8 ? 16 : 12));
    assert(sizeof(CHcSummaryResult) == offsetof(CHcSummaryResult, required_sender_len) + 6 * sizeof(size_t));
    assert(sizeof(CHcCleanResult) == offsetof(CHcCleanResult, required_len) + 2 * sizeof(size_t));
    printf("ABI sizes/alignment: slice %zu/%zu attr %zu/%zu segment %zu/%zu stats %zu/%zu summary %zu/%zu clean %zu/%zu\n",
           sizeof(CHcSlice), ALIGNMENT(CHcSlice), sizeof(CHcAttr), ALIGNMENT(CHcAttr),
           sizeof(CHcSegment), ALIGNMENT(CHcSegment), sizeof(CHcParseStats), ALIGNMENT(CHcParseStats),
           sizeof(CHcSummaryResult), ALIGNMENT(CHcSummaryResult), sizeof(CHcCleanResult), ALIGNMENT(CHcCleanResult));
}

int main(int argc, char **argv)
{
    assert(argc == 2);
    vectors(argv[1]);
    capacities();
    summary_capacities();
    bounds();
    adversarial();
    recognition_limits();
    abi_layout();
    puts("C bounds, capacities, and adversarial tests passed");
    return 0;
}
