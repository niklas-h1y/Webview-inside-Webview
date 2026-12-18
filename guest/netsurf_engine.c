/* HTML5 parsing and DOM-backed text presentation for the guest renderer.
 * Hubbub builds the document tree; LibDOM provides tree traversal.
 */
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include <dom/dom.h>
#include <dom/walk.h>
#include <dom/bindings/hubbub/parser.h>

#include "include/webviewos.h"

typedef struct {
    emit_fn out;
    unsigned int emitted;
    unsigned int visible_chars;
    unsigned char last;
    unsigned char pending_space;
    unsigned char skip_head;
} render_state;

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

    if (type == DOM_TEXT_NODE && stage == DOM_WALK_STAGE_ENTER) {
        render_text_node(state, node);
        return DOM_WALK_CMD_CONTINUE;
    }
    if (type != DOM_ELEMENT_NODE) return DOM_WALK_CMD_CONTINUE;
    if (dom_node_get_node_name(node, &name) != DOM_NO_ERR || name == NULL)
        return DOM_WALK_CMD_ABORT;

    if (stage == DOM_WALK_STAGE_ENTER) {
        if (dom_name_is(name, "head") || dom_name_is(name, "script") ||
            dom_name_is(name, "style") || dom_name_is(name, "noscript")) {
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
