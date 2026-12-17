/* WebViewOS freestanding i386 browser foundation.
 *
 * The first entry point is called by the NASM kernel using cdecl:
 *   c_kernel_entry(0) -> ABI signature
 *   c_kernel_entry(1, emit_byte) -> parse and render the bundled HTML smoke test
 *
 * This deliberately small tokenizer is a bring-up component, not a claim of
 * HTML5 conformance. The next step is replacing it with Hubbub/LibDOM.
 */
#include "include/webviewos.h"

static u32 heap_cursor = 0x00200000u;

void c_heap_reset(void) { heap_cursor = 0x00200000u; }

void *c_memset(void *destination, int value, u32 length)
{
    u8 *out = (u8 *)destination;
    for (u32 i = 0; i < length; ++i) out[i] = (u8)value;
    return destination;
}

void *c_memcpy(void *destination, const void *source, u32 length)
{
    u8 *out = (u8 *)destination;
    const u8 *in = (const u8 *)source;
    for (u32 i = 0; i < length; ++i) out[i] = in[i];
    return destination;
}

u32 c_strlen(const char *text)
{
    u32 length = 0;
    while (text[length]) ++length;
    return length;
}

/* Temporary 1 MiB arena; frame allocation begins at 0x300000. */
void *c_malloc(u32 size)
{
    u32 start = (heap_cursor + 7u) & ~7u;
    u32 end = start + size;
    if (end < start || end > 0x00300000u) return (void *)0;
    heap_cursor = end;
    return (void *)start;
}

static void emit(emit_fn out, u8 ch)
{
    if (out != (emit_fn)0) out(ch);
}

static void emit_text(emit_fn out, const char *text)
{
    while (*text) emit(out, (u8)*text++);
}

static int name_is(const char *start, unsigned int length, const char *name)
{
    unsigned int i = 0;
    while (name[i] && i < length) {
        char a = start[i];
        char b = name[i];
        if (a >= 'A' && a <= 'Z') a = (char)(a + ('a' - 'A'));
        if (a != b) return 0;
        ++i;
    }
    return i == length && name[i] == 0;
}

static void newline(emit_fn out)
{
    emit(out, '\n');
}

static void style(emit_fn out, u8 marker, u8 value)
{
    emit(out, marker);
    emit(out, value);
}

/* Parse a bounded, simple HTML subset and stream visible text to the guest. */
static void parse_demo_html(const char *html, emit_fn out)
{
    while (*html) {
        if (*html == '<') {
            const char *tag;
            unsigned int length = 0;
            int closing = 0;
            ++html;
            if (*html == '/') { closing = 1; ++html; }
            tag = html;
            while (html[length] && html[length] != '>' &&
                   html[length] != ' ' && html[length] != '/') ++length;
            html += length;
            while (*html && *html != '>') ++html;
            if (*html == '>') ++html;

            if (name_is(tag, length, "h1")) {
                if (closing) {
                    style(out, 0x1e, 1);
                    style(out, 0x1c, 7);
                    newline(out);
                } else {
                    style(out, 0x1e, 2);
                    style(out, 0x1c, 4);
                }
            } else if (name_is(tag, length, "h2")) {
                if (closing) { style(out, 0x1c, 7); newline(out); }
                else style(out, 0x1c, 2);
            } else if (name_is(tag, length, "p") ||
                       name_is(tag, length, "div") ||
                       name_is(tag, length, "section")) {
                if (closing) newline(out);
            } else if (name_is(tag, length, "li")) {
                if (!closing) emit_text(out, "* ");
                else newline(out);
            } else if (name_is(tag, length, "br") ||
                       name_is(tag, length, "hr")) {
                newline(out);
            } else if (name_is(tag, length, "strong") ||
                       name_is(tag, length, "b")) {
                style(out, 0x1c, closing ? 7 : 3);
            }
            continue;
        }
        if (*html == '&') {
            if (html[1] == 'a' && html[2] == 'm' &&
                html[3] == 'p' && html[4] == ';') {
                emit(out, '&'); html += 5; continue;
            }
            if (html[1] == 'l' && html[2] == 't' && html[3] == ';') {
                emit(out, '<'); html += 4; continue;
            }
            if (html[1] == 'g' && html[2] == 't' && html[3] == ';') {
                emit(out, '>'); html += 4; continue;
            }
        }
        emit(out, (u8)*html++);
    }
}

u32 c_kernel_entry(u32 operation, emit_fn out)
{
    static const char demo[] =
        "<h1>HTML Test: H1</h1>"
        "<h2>H2 heading</h2>"
        "<p>Paragraph test: normal text in a paragraph.</p>"
        "<div>DIV test: a block container.</div>"
        "<section>SECTION test: another block container.</section>"
        "<h2>List items</h2>"
        "<ul><li>First list item</li><li>Second list item</li></ul>"
        "<p>Line break test: first line<br>second line after BR.</p>"
        "<p>Horizontal rule test follows:</p><hr>"
        "<p>Emphasis test: <strong>STRONG text</strong> and "
        "<b>BOLD text</b>.</p>"
        "<p>Entity test: &amp; &lt; &gt;</p>";

    if (operation == 0) {
        c_heap_reset();
        return 0x43505242u;
    }
    if (operation == 1) {
        u32 length = c_strlen(demo);
        char *page = (char *)c_malloc(length + 1u);
        if (page == (char *)0) return 0;
        c_memcpy(page, demo, length + 1u);
        parse_demo_html(page, out);
        c_heap_reset();
        return 0x48544d4cu;
    }
    return 0;
}
