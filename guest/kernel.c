/* WebViewOS freestanding i386 kernel entry and C runtime bridge. */
#include "include/webviewos.h"

extern u8 __bss_start[];
extern u8 __bss_end[];
extern void wos_heap_init(void *start, u32 length);
extern void *malloc(u32 size);
extern int netsurf_render_html(const char *html, u32 length, emit_fn out);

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

/* The initial identity map reserves 1 MiB at 0x200000 for the engine heap. */
void c_heap_reset(void)
{
    wos_heap_init((void *)0x00200000u, 0x00100000u);
}

void *c_malloc(u32 size)
{
    return malloc(size);
}

u32 c_kernel_entry(u32 operation, emit_fn out, const char *html, u32 length)
{
    static const char demo[] =
        "<!doctype html><html><head><title>Hidden page title</title>"
        "<style>body { color: red }</style></head><body>"
        "<h1>HTML5 Test: H1</h1>"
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
        "<p>Entity test: &amp; &lt; &gt;</p>"
        "<a href='/test'>HTML link text</a>"
        "<img src='logo.png' alt='logo'>"
        "</body></html>";

    /* Raw binary images omit NOBITS. Clear the linked C/NetSurf BSS before
     * each entry so library globals start in a defined state. */
    for (u8 *p = __bss_start; p < __bss_end; ++p) *p = 0;

    if (operation == 0) {
        c_heap_reset();
        return 0x43505242u;
    }
    if (operation == 1 || operation == 2) {
        int result;
        const char *source = operation == 1 ? demo : html;
        u32 source_length = operation == 1 ? (u32)(sizeof(demo) - 1u) : length;
        if (source == (const char *)0 || source_length == 0) return 0x45520001u;
        c_heap_reset();
        result = netsurf_render_html(source, source_length, out);
        c_heap_reset();
        if (result != 0) return 0x45520000u | ((u32)result & 0x000fffffu);
        return 0x48544d4cu;
    }
    return 0;
}
