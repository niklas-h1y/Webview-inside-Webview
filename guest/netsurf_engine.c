/* HTML5 parsing and DOM-backed text presentation for the guest renderer.
 * Hubbub builds the document tree; LibDOM provides tree traversal.
 */
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include <dom/dom.h>
#include <dom/core/element.h>
#include <dom/walk.h>
#include <dom/bindings/hubbub/parser.h>

#include "include/webviewos.h"
#include <libcss/libcss.h>

/* Parse a complete stylesheet with LibCSS. Style selection and layout are
 * intentionally separate follow-up work; this is the standards parser entry. */
static css_error netsurf_css_resolve_url(void *pw, const char *base,
        lwc_string *relative, lwc_string **absolute)
{
    (void)pw;
    (void)base;
    if (relative == NULL || absolute == NULL) return CSS_BADPARM;
    /* lwc_string_ref() expands to assert() in debug builds, but the
     * freestanding guest intentionally has no hosted __assert_fail. */
    relative->refcnt++;
    *absolute = relative;
    return CSS_OK;
}

int netsurf_parse_css(const char *source, size_t length, int inline_style)
{
    css_stylesheet_params params = {0};
    css_stylesheet *sheet = NULL;
    css_error error;

    if (source == NULL || length == 0) return 0;
    params.params_version = CSS_STYLESHEET_PARAMS_VERSION_1;
    params.level = CSS_LEVEL_21;
    params.charset = "UTF-8";
    params.url = "http://webviewos.local/document.css";
    params.title = "WebViewOS document stylesheet";
    params.allow_quirks = false;
    params.inline_style = inline_style != 0;
    params.resolve = netsurf_css_resolve_url;
    params.resolve_pw = NULL;
    params.import = NULL;
    params.import_pw = NULL;
    params.color = NULL;
    params.color_pw = NULL;
    params.font = NULL;
    params.font_pw = NULL;

    error = css_stylesheet_create(&params, &sheet);
    if (error != CSS_OK || sheet == NULL)
        return 0x10000 | ((unsigned int)error & 0xffffu);

    error = css_stylesheet_append_data(sheet, (const uint8_t *)source, length);
    if (error == CSS_OK || error == CSS_NEEDDATA)
        error = css_stylesheet_data_done(sheet);
    (void)css_stylesheet_destroy(sheet);
    if (error != CSS_OK)
        return 0x20000 | ((unsigned int)error & 0xffffu);
    return 0;
}


typedef struct {
    emit_fn out;
    unsigned int emitted;
    unsigned int visible_chars;
    unsigned char last;
    unsigned char pending_space;
    unsigned char skip_head;
    unsigned int css_stylesheets;
    unsigned int css_errors;
} render_state;

#define STYLE_COLOR 1u
#define STYLE_BACKGROUND 2u
#define STYLE_SIZE 4u

typedef struct {
    int color;
    int background;
    int size;
} inline_style;

static void output(render_state *state, unsigned char ch)
{
    if (state->out != (emit_fn)0) state->out(ch);
    state->last = ch;
    state->emitted = 1;
    if (ch >= 32 && ch <= 126) ++state->visible_chars;
}

static void output_text(render_state *state, const char *text)
{
    while (*text) output(state, (unsigned char)*text++);
}

static void line_break(render_state *state)
{
    state->pending_space = 0;
    if (state->emitted && state->last != '\n') output(state, '\n');
}

static void block_start(render_state *state)
{
    state->pending_space = 0;
    if (state->emitted && state->last != '\n') output(state, '\n');
}

static int dom_name_is(const dom_string *name, const char *literal)
{
    const uint8_t *data = (const uint8_t *)dom_string_data(name);
    size_t length = strlen(literal);
    if (dom_string_byte_length(name) != length) return 0;
    for (size_t i = 0; i < length; ++i) {
        uint8_t ch = data[i];
        if (ch >= 'A' && ch <= 'Z') ch = (uint8_t)(ch + ('a' - 'A'));
        if (ch != (uint8_t)literal[i]) return 0;
    }
    return 1;
}


static int css_palette(const uint8_t *value, size_t length)
{
    char text[24];
    size_t n = length < sizeof(text) - 1u ? length : sizeof(text) - 1u;
    for (size_t i = 0; i < n; ++i) {
        uint8_t ch = value[i];
        if (ch >= 'A' && ch <= 'Z') ch = (uint8_t)(ch + ('a' - 'A'));
        text[i] = (char)ch;
    }
    text[n] = 0;
    if (!strcmp(text, "black")) return 0;
    if (!strcmp(text, "red")) return 1;
    if (!strcmp(text, "green") || !strcmp(text, "lime")) return 2;
    if (!strcmp(text, "yellow") || !strcmp(text, "orange")) return 3;
    if (!strcmp(text, "blue") || !strcmp(text, "navy")) return 4;
    if (!strcmp(text, "magenta") || !strcmp(text, "purple")) return 5;
    if (!strcmp(text, "cyan") || !strcmp(text, "teal")) return 6;
    if (!strcmp(text, "white") || !strcmp(text, "gray") || !strcmp(text, "grey")) return 7;
    if (n == 4 && text[0] == '#') {
        char expanded[7] = {'#',text[1],text[1],text[2],text[2],text[3],text[3]};
        unsigned int rgb[3] = {0,0,0};
        for (unsigned int k = 0; k < 3; ++k) {
            char a = expanded[1 + k * 2], b = expanded[2 + k * 2];
            unsigned int x = a >= '0' && a <= '9' ? (unsigned int)(a-'0') :
                a >= 'a' && a <= 'f' ? (unsigned int)(a-'a'+10) : 99u;
            unsigned int y = b >= '0' && b <= '9' ? (unsigned int)(b-'0') :
                b >= 'a' && b <= 'f' ? (unsigned int)(b-'a'+10) : 99u;
            if (x > 15 || y > 15) return -1;
            rgb[k] = x * 16u + y;
        }
        if (rgb[0] > 190 && rgb[1] > 190 && rgb[2] > 190) return 7;
        if (rgb[0] > rgb[1] * 1.35 && rgb[0] > rgb[2] * 1.35) return 1;
        if (rgb[1] > rgb[0] * 1.25 && rgb[1] > rgb[2] * 1.25) return 2;
        if (rgb[2] > rgb[0] * 1.25 && rgb[2] > rgb[1] * 1.25) return 4;
        if (rgb[0] > 100 && rgb[2] > 100) return 5;
        if (rgb[1] > 100 && rgb[2] > 100) return 6;
        return 0;
    }
    if (n == 7 && text[0] == '#') {
        unsigned int rgb[3] = {0,0,0};
        for (unsigned int k = 0; k < 3; ++k) {
            char a=text[1+k*2], b=text[2+k*2];
            unsigned int x=a>='0'&&a<='9'?(unsigned int)(a-'0'):a>='a'&&a<='f'?(unsigned int)(a-'a'+10):99u;
            unsigned int y=b>='0'&&b<='9'?(unsigned int)(b-'0'):b>='a'&&b<='f'?(unsigned int)(b-'a'+10):99u;
            if(x>15||y>15)return -1;
            rgb[k]=x*16u+y;
        }
        if(rgb[0]>190&&rgb[1]>190&&rgb[2]>190)return 7;
        if(rgb[0]>rgb[1]*1.35&&rgb[0]>rgb[2]*1.35)return 1;
        if(rgb[1]>rgb[0]*1.25&&rgb[1]>rgb[2]*1.25)return 2;
        if(rgb[2]>rgb[0]*1.25&&rgb[2]>rgb[1]*1.25)return 4;
        if(rgb[0]>100&&rgb[2]>100)return 5;
        if(rgb[1]>100&&rgb[2]>100)return 6;
        return 0;
    }
    return -1;
}

static void parse_inline_style(const uint8_t *data, size_t length, inline_style *style)
{
    size_t pos = 0;
    style->color = style->background = style->size = -1;
    while (pos < length) {
        size_t end = pos, colon, value_start, value_end;
        while (end < length && data[end] != ';') ++end;
        colon = pos;
        while (colon < end && data[colon] != ':') ++colon;
        if (colon < end) {
            size_t key_start=pos, key_end=colon;
            while(key_start<key_end&&(data[key_start]==' '||data[key_start]=='\t'))++key_start;
            while(key_end>key_start&&(data[key_end-1]==' '||data[key_end-1]=='\t'))--key_end;
            value_start=colon+1; value_end=end;
            while(value_start<value_end&&(data[value_start]==' '||data[value_start]=='\t'))++value_start;
            while(value_end>value_start&&(data[value_end-1]==' '||data[value_end-1]=='\t'))--value_end;
            if(key_end-key_start==5&&!memcmp(data+key_start,"color",5))
                style->color=css_palette(data+value_start,value_end-value_start);
            else if((key_end-key_start==15&&!memcmp(data+key_start,"background-color",15)) ||
                    (key_end-key_start==10&&!memcmp(data+key_start,"background",10)))
                style->background=css_palette(data+value_start,value_end-value_start);
            else if(key_end-key_start==9&&!memcmp(data+key_start,"font-size",9)) {
                size_t v=value_end-value_start;
                if ((v>=5&&(!memcmp(data+value_start,"large",5)||!memcmp(data+value_start,"LARGE",5))) ||
                    (v>=2&&data[value_start]>='2'&&data[value_start]<='9')) style->size=2;
                else if(v) style->size=1;
            }
        }
        pos=end+1;
    }
}

static void get_inline_style(dom_node *node, inline_style *style, render_state *state)
{
    static const uint8_t attribute[] = "style";
    dom_string *name = NULL, *value = NULL;
    style->color = style->background = style->size = -1;
    if (dom_string_create_interned(attribute, sizeof(attribute)-1u, &name) != DOM_NO_ERR)
        return;
    if (dom_element_get_attribute((dom_element *)node, name, &value) == DOM_NO_ERR && value != NULL) {
        const char *source = (const char *)dom_string_data(value);
        size_t length = dom_string_byte_length(value);
        parse_inline_style((const uint8_t *)source, length, style);
        if (netsurf_parse_css(source, length, 1) == 0) ++state->css_stylesheets;
        else ++state->css_errors;
        dom_string_unref(value);
    }
    dom_string_unref(name);
}

static void emit_inline_style(render_state *state, const inline_style *style)
{
    if (style->color >= 0) { output(state, 0x1c); output(state, (unsigned char)style->color); }
    if (style->background >= 0) { output(state, 0x1d); output(state, (unsigned char)style->background); }
    if (style->size >= 0) { output(state, 0x1e); output(state, (unsigned char)style->size); }
}

static void reset_inline_style(render_state *state, const inline_style *style)
{
    if (style->color >= 0) { output(state, 0x1c); output(state, 7); }
    if (style->background >= 0) { output(state, 0x1d); output(state, 0); }
    if (style->size >= 0) { output(state, 0x1e); output(state, 1); }
}

static void render_text_node(render_state *state, dom_node *node)
{
    dom_string *value = NULL;
    const uint8_t *data;
    size_t length;
    if (dom_node_get_node_value(node, &value) != DOM_NO_ERR || value == NULL)
        return;
    data = (const uint8_t *)dom_string_data(value);
    length = dom_string_byte_length(value);
    for (size_t i = 0; i < length; ++i) {
        uint8_t ch = data[i];
        if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' || ch == '\f') {
            state->pending_space = 1;
            continue;
        }
        if (ch >= 0x80) {
            /* The framebuffer font is ASCII for now; emit one fallback per UTF-8 codepoint. */
            if ((ch & 0xC0) == 0x80) continue;
            ch = '?';
        }
        if (state->pending_space && state->emitted && state->last != '\n' &&
            state->last != ' ')
            output(state, ' ');
        state->pending_space = 0;
        output(state, ch);
    }
    dom_string_unref(value);
}

static enum dom_walk_cmd render_dom_node(enum dom_walk_stage stage,
        dom_node_type type, dom_node *node, void *pw)
{
    render_state *state = (render_state *)pw;
    dom_string *name = NULL;
    inline_style style;

    if (type == DOM_TEXT_NODE && stage == DOM_WALK_STAGE_ENTER) {
        render_text_node(state, node);
        return DOM_WALK_CMD_CONTINUE;
    }
    if (type != DOM_ELEMENT_NODE) return DOM_WALK_CMD_CONTINUE;
    if (dom_node_get_node_name(node, &name) != DOM_NO_ERR || name == NULL)
        return DOM_WALK_CMD_ABORT;

    get_inline_style(node, &style, state);
    if (stage == DOM_WALK_STAGE_ENTER) {
        emit_inline_style(state, &style);
        if (dom_name_is(name, "style")) {
            dom_string *css_text = NULL;
            if (dom_node_get_text_content(node, &css_text) == DOM_NO_ERR &&
                css_text != NULL) {
                const char *source = (const char *)dom_string_data(css_text);
                size_t length = dom_string_byte_length(css_text);
                if (netsurf_parse_css(source, length, 0) == 0)
                    ++state->css_stylesheets;
                else
                    ++state->css_errors;
                dom_string_unref(css_text);
            }
            dom_string_unref(name);
            return DOM_WALK_CMD_SKIP;
        }
        if (dom_name_is(name, "head") || dom_name_is(name, "script") ||
            dom_name_is(name, "noscript")) {
            dom_string_unref(name);
            return DOM_WALK_CMD_SKIP;
        }
        if (dom_name_is(name, "h1")) {
            block_start(state);
            output(state, 0x1e); output(state, 2);
            output(state, 0x1c); output(state, 4);
        } else if (dom_name_is(name, "h2")) {
            block_start(state);
            output(state, 0x1c); output(state, 2);
        } else if (dom_name_is(name, "h3") || dom_name_is(name, "h4") ||
                   dom_name_is(name, "h5") || dom_name_is(name, "h6")) {
            block_start(state);
            output(state, 0x1c); output(state, 4);
        } else if (dom_name_is(name, "p") || dom_name_is(name, "div") ||
                   dom_name_is(name, "section") || dom_name_is(name, "article") ||
                   dom_name_is(name, "header") || dom_name_is(name, "footer") ||
                   dom_name_is(name, "main") || dom_name_is(name, "nav") ||
                   dom_name_is(name, "blockquote") || dom_name_is(name, "pre") ||
                   dom_name_is(name, "ul") || dom_name_is(name, "ol")) {
            block_start(state);
        } else if (dom_name_is(name, "li")) {
            block_start(state);
            output_text(state, "* ");
        } else if (dom_name_is(name, "br")) {
            line_break(state);
        } else if (dom_name_is(name, "hr")) {
            line_break(state);
            output_text(state, "--------------------------------");
            line_break(state);
        } else if (dom_name_is(name, "strong") || dom_name_is(name, "b")) {
            output(state, 0x1c); output(state, 3);
        } else if (dom_name_is(name, "a")) {
            output(state, 0x1c); output(state, 4);
        } else if (dom_name_is(name, "img")) {
            output_text(state, "[image]");
        } else if (dom_name_is(name, "tr")) {
            block_start(state);
        } else if (dom_name_is(name, "td") || dom_name_is(name, "th")) {
            output_text(state, " | ");
        }
    } else {
        reset_inline_style(state, &style);
        if (dom_name_is(name, "h1")) {
            output(state, 0x1e); output(state, 1);
            output(state, 0x1c); output(state, 7);
            line_break(state);
        } else if (dom_name_is(name, "h2") || dom_name_is(name, "h3") ||
                   dom_name_is(name, "h4") || dom_name_is(name, "h5") ||
                   dom_name_is(name, "h6") || dom_name_is(name, "strong") ||
                   dom_name_is(name, "b") || dom_name_is(name, "a")) {
            output(state, 0x1c); output(state, 7);
            if (dom_name_is(name, "h2") || dom_name_is(name, "h3") ||
                dom_name_is(name, "h4") || dom_name_is(name, "h5") ||
                dom_name_is(name, "h6")) line_break(state);
        } else if (dom_name_is(name, "p") || dom_name_is(name, "div") ||
                   dom_name_is(name, "section") || dom_name_is(name, "article") ||
                   dom_name_is(name, "header") || dom_name_is(name, "footer") ||
                   dom_name_is(name, "main") || dom_name_is(name, "nav") ||
                   dom_name_is(name, "blockquote") || dom_name_is(name, "pre") ||
                   dom_name_is(name, "li") || dom_name_is(name, "ul") ||
                   dom_name_is(name, "ol") || dom_name_is(name, "tr")) {
            line_break(state);
        }
    }
    dom_string_unref(name);
    return DOM_WALK_CMD_CONTINUE;
}

int netsurf_render_html(const char *html, size_t length, emit_fn out)
{
    dom_hubbub_parser_params params = {0};
    dom_hubbub_parser *parser = NULL;
    dom_document *document = NULL;
    dom_hubbub_error error;
    dom_exception dom_error;
    render_state state = {0};

    state.out = out;
    /* Let Hubbub perform HTML encoding detection. Passing a forced charset
     * currently reaches its BADENCODING path in the freestanding guest. */
    params.enc = NULL;
    params.fix_enc = false;
    params.enable_script = false;

    error = dom_hubbub_parser_create(&params, &parser, &document);
    if (error != DOM_HUBBUB_OK || parser == NULL || document == NULL)
        return 0x10000 | ((unsigned int)error & 0xffffu);

    error = dom_hubbub_parser_parse_chunk(parser,
            (const uint8_t *)html, length);
    if (error == DOM_HUBBUB_OK)
        error = dom_hubbub_parser_completed(parser);
    if (error != DOM_HUBBUB_OK) {
        dom_hubbub_parser_destroy(parser);
        dom_node_unref(document);
        return 0x20000 | ((unsigned int)error & 0xffffu);
    }

    /* Keep the parser alive while using its document. Some parser builds
     * retain document-owned state until parser destruction. */
    /* Walk from the document node itself. This avoids a separate
     * documentElement lookup and naturally visits the html element and
     * its descendants through the DOM child list. */
    dom_error = libdom_treewalk(DOM_WALK_ENABLE_ALL, render_dom_node,
                                (dom_node *)document, &state);
    dom_hubbub_parser_destroy(parser);
    dom_node_unref(document);
    if (dom_error != DOM_NO_ERR) return 0x40000 | ((unsigned int)dom_error & 0xffffu);
    if (state.visible_chars == 0) return 0x50000;
    line_break(&state);
    return 0;
}
