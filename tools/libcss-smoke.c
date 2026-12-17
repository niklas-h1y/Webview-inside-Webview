/* 32-bit LibCSS stylesheet parsing smoke test for WebViewOS. */
#include <libcss/libcss.h>
#include <libwapcaplet/libwapcaplet.h>
#include <stdio.h>
#include <stdlib.h>

static css_error resolve_url(void *pw, const char *base,
                             lwc_string *relative, lwc_string **absolute)
{
    (void)pw;
    (void)base;
    *absolute = lwc_string_ref(relative);
    return CSS_OK;
}

static int fail(const char *where, css_error error)
{
    fprintf(stderr, "%s failed: %d (%s)\n", where, error,
            css_error_to_string(error));
    return 1;
}

int main(void)
{
    static const char css[] =
        "h1 { color: #0000ff; font-size: 2em; margin: 0.67em 0; }"
        "p { color: #333333; background-color: #eeeeee; }"
        ".card { padding: 8px; border: 1px solid #cccccc; }";
    css_stylesheet_params params = {0};
    css_stylesheet *sheet = NULL;
    css_error error;
    size_t parsed_size = 0;

    params.params_version = CSS_STYLESHEET_PARAMS_VERSION_1;
    params.level = CSS_LEVEL_21;
    params.charset = "UTF-8";
    params.url = "http://webviewos.local/test.css";
    params.title = "WebViewOS CSS test";
    params.allow_quirks = false;
    params.inline_style = false;
    params.resolve = resolve_url;

    error = css_stylesheet_create(&params, &sheet);
    if (error != CSS_OK) return fail("css_stylesheet_create", error);

    error = css_stylesheet_append_data(sheet, (const uint8_t *)css,
                                       sizeof(css) - 1);
    if (error != CSS_OK && error != CSS_NEEDDATA) {
        (void)css_stylesheet_destroy(sheet);
        return fail("css_stylesheet_append_data", error);
    }

    error = css_stylesheet_data_done(sheet);
    if (error != CSS_OK) {
        (void)css_stylesheet_destroy(sheet);
        return fail("css_stylesheet_data_done", error);
    }

    error = css_stylesheet_size(sheet, &parsed_size);
    if (error != CSS_OK || parsed_size == 0) {
        (void)css_stylesheet_destroy(sheet);
        return fail("css_stylesheet_size", error);
    }

    error = css_stylesheet_destroy(sheet);
    if (error != CSS_OK) return fail("css_stylesheet_destroy", error);

    printf("PASS: LibCSS parsed the test stylesheet (%zu bytes of source).\n",
           sizeof(css) - 1);
    return 0;
}
