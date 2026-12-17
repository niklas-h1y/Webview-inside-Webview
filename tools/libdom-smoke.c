/* 32-bit LibDOM + Hubbub integration smoke test for WebViewOS. */
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include <dom/dom.h>
#include <dom/walk.h>
#include <dom/bindings/hubbub/parser.h>

typedef struct {
    unsigned int h1, h2, p, div, section, li, br, hr, strong, b;
} tag_counts;

static bool name_is(const dom_string *name, const char *literal)
{
    const uint8_t *data = (const uint8_t *)dom_string_data(name);
    size_t n = strlen(literal);
    if (dom_string_byte_length(name) != n) return false;
    for (size_t i = 0; i < n; ++i) {
        uint8_t ch = data[i];
        if (ch >= 'A' && ch <= 'Z') ch = (uint8_t)(ch + ('a' - 'A'));
        if (ch != (uint8_t)literal[i]) return false;
    }
    return true;
}

static enum dom_walk_cmd count_elements(enum dom_walk_stage stage,
        dom_node_type type, dom_node *node, void *pw)
{
    tag_counts *counts = (tag_counts *)pw;
    dom_string *name = NULL;

    if (stage != DOM_WALK_STAGE_ENTER || type != DOM_ELEMENT_NODE)
        return DOM_WALK_CMD_CONTINUE;
    if (dom_node_get_node_name(node, &name) != DOM_NO_ERR || name == NULL)
        return DOM_WALK_CMD_ABORT;

    if (name_is(name, "h1")) ++counts->h1;
    else if (name_is(name, "h2")) ++counts->h2;
    else if (name_is(name, "p")) ++counts->p;
    else if (name_is(name, "div")) ++counts->div;
    else if (name_is(name, "section")) ++counts->section;
    else if (name_is(name, "li")) ++counts->li;
    else if (name_is(name, "br")) ++counts->br;
    else if (name_is(name, "hr")) ++counts->hr;
    else if (name_is(name, "strong")) ++counts->strong;
    else if (name_is(name, "b")) ++counts->b;

    dom_string_unref(name);
    return DOM_WALK_CMD_CONTINUE;
}

int main(void)
{
    static const uint8_t html[] =
        "<!doctype html><h1>Title &amp; more</h1><h2>Second</h2>"
        "<p>Text &lt;tag&gt;</p><div>Block</div><section>Area</section>"
        "<ul><li>one</li><li>two</li></ul><br><hr>"
        "<strong>bold</strong><b>also bold</b>";
    dom_hubbub_parser_params params = {0};
    dom_hubbub_parser *parser = NULL;
    dom_document *document = NULL;
    dom_node *root = NULL;
    dom_string *text = NULL;
    tag_counts counts = {0};
    dom_hubbub_error parse_error;
    dom_exception dom_error;
    dom_exception walk_result;
    char text_copy[1024];
    size_t text_len;

    params.enc = "UTF-8";
    params.fix_enc = true;
    params.enable_script = false;

    parse_error = dom_hubbub_parser_create(&params, &parser, &document);
    if (parse_error != DOM_HUBBUB_OK || parser == NULL || document == NULL) {
        fprintf(stderr, "LibDOM/Hubbub parser creation failed: %d\n", parse_error);
        return 1;
    }

    parse_error = dom_hubbub_parser_parse_chunk(parser, html, sizeof(html) - 1);
    if (parse_error == DOM_HUBBUB_OK)
        parse_error = dom_hubbub_parser_completed(parser);
    dom_hubbub_parser_destroy(parser);
    if (parse_error != DOM_HUBBUB_OK) {
        fprintf(stderr, "LibDOM/Hubbub parse failed: %d\n", parse_error);
        dom_node_unref(document);
        return 1;
    }

    dom_error = dom_document_get_document_element(document, &root);
    if (dom_error != DOM_NO_ERR || root == NULL) {
        fprintf(stderr, "DOM document has no root element: %d\n", dom_error);
        dom_node_unref(document);
        return 1;
    }

    walk_result = libdom_treewalk(DOM_WALK_ENABLE_ALL, count_elements,
                                  root, &counts);
    if (walk_result != DOM_NO_ERR) {
        fprintf(stderr, "DOM tree walk failed: %d\n", walk_result);
        dom_node_unref(root);
        dom_node_unref(document);
        return 1;
    }

    dom_error = dom_node_get_text_content(root, &text);
    if (dom_error != DOM_NO_ERR || text == NULL) {
        fprintf(stderr, "Could not read DOM text content: %d\n", dom_error);
        dom_node_unref(root);
        dom_node_unref(document);
        return 1;
    }
    text_len = dom_string_byte_length(text);
    if (text_len >= sizeof(text_copy)) text_len = sizeof(text_copy) - 1;
    memcpy(text_copy, dom_string_data(text), text_len);
    text_copy[text_len] = 0;

    if (counts.h1 != 1 || counts.h2 != 1 || counts.p != 1 ||
        counts.div != 1 || counts.section != 1 || counts.li != 2 ||
        counts.br != 1 || counts.hr != 1 || counts.strong != 1 ||
        counts.b != 1 || strstr(text_copy, "Title & more") == NULL ||
        strstr(text_copy, "Text <tag>") == NULL) {
        fprintf(stderr, "Unexpected DOM tree or text. h1=%u h2=%u p=%u "
                "div=%u section=%u li=%u br=%u hr=%u strong=%u b=%u text=%s\n",
                counts.h1, counts.h2, counts.p, counts.div, counts.section,
                counts.li, counts.br, counts.hr, counts.strong, counts.b,
                text_copy);
        dom_string_unref(text);
        dom_node_unref(root);
        dom_node_unref(document);
        return 1;
    }

    dom_string_unref(text);
    dom_node_unref(root);
    dom_node_unref(document);
    puts("PASS: LibDOM built an HTML DOM tree with all test elements and decoded entities.");
    return 0;
}
