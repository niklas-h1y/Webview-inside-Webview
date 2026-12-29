#include <stdio.h>
#include <string.h>
#include "../guest/include/webviewos.h"

int netsurf_render_html(const char *html, unsigned int length, emit_fn out);
int netsurf_parse_css(const char *source, unsigned int length, int inline_style);

static unsigned char test_heap[1024 * 1024] __attribute__((aligned(8)));
extern void wos_heap_init(void *start, unsigned int length);

static char rendered[4096];
static unsigned int rendered_length;

static void collect_byte(u8 byte)
{
    if (rendered_length + 1u < sizeof(rendered)) {
        rendered[rendered_length++] = (char)byte;
        rendered[rendered_length] = 0;
    }
}

int main(void)
{
    static const char html[] =
        "<!doctype html><html><head><title>hidden title</title>"
        "<style>body { color: red }</style></head><body>"
        "<h1>Title &amp; more</h1><h2>Second</h2>"
        "<p>Text &lt;tag&gt;</p><ul><li>one</li><li>two</li></ul>"
        "<br><hr><strong>bold</strong><a href='/x'>link</a>"
        "<img src='logo.png' alt='logo'></body></html>";
    int result;
    static const char css[] = "body { color: #123456; } .card { margin: 4px; padding: 8px; }";
    static const char inline_css[] = "color: red; font-size: 18px;";

    /* LibCSS and LibDOM use the freestanding allocator. Initialise it
     * before creating any engine objects in this host-side smoke test. */
    wos_heap_init(test_heap, sizeof(test_heap));

    {
        int embedded_result = netsurf_parse_css(css, sizeof(css) - 1, 0);
        int inline_result = netsurf_parse_css(inline_css, sizeof(inline_css) - 1, 1);
        if (embedded_result != 0 || inline_result != 0) {
            fprintf(stderr,
                    "LibCSS failed: embedded=%d inline=%d.\\n",
                    embedded_result, inline_result);
            return 5;
        }
    }

    /* Exercise NetSurf with the exact allocator/string/search runtime used
     * by the freestanding guest, rather than the host libc. */
    result = netsurf_render_html(html, sizeof(html) - 1, collect_byte);

    if (result != 0) {
        fprintf(stderr, "netsurf_render_html failed: %d\n", result);
        return 1;
    }
    if (strstr(rendered, "Title & more") == NULL ||
        strstr(rendered, "Text <tag>") == NULL ||
        strstr(rendered, "* one") == NULL ||
        strstr(rendered, "* two") == NULL ||
        strstr(rendered, "[image]") == NULL) {
        fprintf(stderr, "DOM renderer output missing expected content: %s\n", rendered);
        return 2;
    }
    if (strstr(rendered, "hidden title") != NULL) {
        fprintf(stderr, "Head contents leaked into rendered page: %s\n", rendered);
        return 3;
    }
    if (memchr(rendered, 0x1e, rendered_length) == NULL ||
        memchr(rendered, 0x1c, rendered_length) == NULL) {
        fprintf(stderr, "Expected heading/style markers were not emitted.\n");
        return 4;
    }
    puts("PASS: guest renderer uses Hubbub HTML5 parsing and LibDOM tree traversal.");
    return 0;
}
