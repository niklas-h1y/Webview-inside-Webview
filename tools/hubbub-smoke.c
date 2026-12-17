/* Small integration test for the upstream Hubbub HTML tokenizer.
 * This is compiled as a 32-bit executable by build-netsurf-libs.sh.
 */
#include <hubbub/parser.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    unsigned int h1, h2, p, div, section, li, br, hr, strong, b;
    char text[1024];
    unsigned int text_len;
} test_state;

static int string_is(const hubbub_string *value, const char *literal)
{
    size_t n = strlen(literal);
    return value->len == n && memcmp(value->ptr, literal, n) == 0;
}

static void count_tag(test_state *state, const hubbub_string *name)
{
    if (string_is(name, "h1")) ++state->h1;
    else if (string_is(name, "h2")) ++state->h2;
    else if (string_is(name, "p")) ++state->p;
    else if (string_is(name, "div")) ++state->div;
    else if (string_is(name, "section")) ++state->section;
    else if (string_is(name, "li")) ++state->li;
    else if (string_is(name, "br")) ++state->br;
    else if (string_is(name, "hr")) ++state->hr;
    else if (string_is(name, "strong")) ++state->strong;
    else if (string_is(name, "b")) ++state->b;
}

static hubbub_error on_token(const hubbub_token *token, void *pw)
{
    test_state *state = (test_state *)pw;
    if (token->type == HUBBUB_TOKEN_START_TAG) {
        count_tag(state, &token->data.tag.name);
    } else if (token->type == HUBBUB_TOKEN_CHARACTER) {
        size_t available = sizeof(state->text) - state->text_len - 1;
        size_t copy = token->data.character.len;
        if (copy > available) copy = available;
        memcpy(state->text + state->text_len, token->data.character.ptr, copy);
        state->text_len += (unsigned int)copy;
        state->text[state->text_len] = 0;
    }
    return HUBBUB_OK;
}

int main(void)
{
    static const uint8_t html[] =
        "<!doctype html><h1>Title &amp; more</h1><h2>Second</h2>"
        "<p>Text &lt;tag&gt;</p><div>Block</div><section>Area</section>"
        "<ul><li>one</li><li>two</li></ul><br><hr>"
        "<strong>bold</strong><b>also bold</b>";
    test_state state = {0};
    hubbub_parser *parser = NULL;
    hubbub_parser_optparams options;
    hubbub_error error;

    error = hubbub_parser_create("UTF-8", false, &parser);
    if (error != HUBBUB_OK) {
        fprintf(stderr, "hubbub_parser_create failed: %d\n", error);
        return 1;
    }

    options.token_handler.handler = on_token;
    options.token_handler.pw = &state;
    error = hubbub_parser_setopt(parser, HUBBUB_PARSER_TOKEN_HANDLER, &options);
    if (error == HUBBUB_OK)
        error = hubbub_parser_parse_chunk(parser, html, sizeof(html) - 1);
    if (error == HUBBUB_OK)
        error = hubbub_parser_completed(parser);
    (void)hubbub_parser_destroy(parser);

    if (error != HUBBUB_OK) {
        fprintf(stderr, "Hubbub parse failed: %d\n", error);
        return 1;
    }

    if (state.h1 != 1 || state.h2 != 1 || state.p != 1 ||
        state.div != 1 || state.section != 1 || state.li != 2 ||
        state.br != 1 || state.hr != 1 || state.strong != 1 || state.b != 1) {
        fprintf(stderr, "Unexpected tag counts: h1=%u h2=%u p=%u div=%u "
                "section=%u li=%u br=%u hr=%u strong=%u b=%u\n",
                state.h1, state.h2, state.p, state.div, state.section,
                state.li, state.br, state.hr, state.strong, state.b);
        return 1;
    }

    if (strstr(state.text, "Title & more") == NULL ||
        strstr(state.text, "Text <tag>") == NULL) {
        fprintf(stderr, "Character references were not decoded: %s\n", state.text);
        return 1;
    }

    puts("PASS: Hubbub parsed all test tags and decoded HTML character references.");
    return 0;
}
