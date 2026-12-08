// External scanner for the Goose grammar: block comments, which nest. An
// unterminated one runs to the end of the file, as it reads while being typed.

#include "tree_sitter/parser.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wctype.h>

enum TokenType {
    BLOCK_COMMENT, CORO_OPEN, FN_OPEN, FN_CLOSE, YIELD, ASYNC_OPEN, AWAIT, STREAM_OPEN, RETURN_FROM, FROM_NAME,
};

// Suspension keywords belong to the outer function body. A nested ordinary
// function masks both keywords until its own closing brace.
typedef struct { uint32_t depth; uint8_t mode; } FunctionContext;
enum { MANUAL = 1, ASYNC = 2 };

void* tree_sitter_goose_external_scanner_create(void) { return calloc(1, sizeof(FunctionContext)); }

void tree_sitter_goose_external_scanner_destroy(void* payload) { free(payload); }

unsigned tree_sitter_goose_external_scanner_serialize(void* payload, char* buffer) {
    memcpy(buffer, payload, sizeof(FunctionContext));
    return sizeof(FunctionContext);
}

void tree_sitter_goose_external_scanner_deserialize(void* payload, const char* buffer, unsigned length) {
    if (length == sizeof(FunctionContext)) memcpy(payload, buffer, length);
    else memset(payload, 0, sizeof(FunctionContext));
}

static bool is_ident_start(int32_t c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static bool is_ident_char(int32_t c) { return is_ident_start(c) || (c >= '0' && c <= '9'); }

// Whether a name follows: an identifier or `::`. `as` is a keyword, which
// `return from as i64` casts a variable `from` with.
static bool name_follows(TSLexer* lexer) {
    while (iswspace(lexer->lookahead))
        lexer->advance(lexer, false);
    if (lexer->lookahead == ':') {
        lexer->advance(lexer, false);
        return lexer->lookahead == ':';
    }
    if (!is_ident_start(lexer->lookahead))
        return false;
    unsigned len = 0;
    bool as = true;
    for (; is_ident_char(lexer->lookahead); len++) {
        as = as && len < 2 && lexer->lookahead == "as"[len];
        lexer->advance(lexer, false);
    }
    return !(as && len == 2);
}

static bool scan_from(TSLexer* lexer, const bool* valid_symbols) {
    for (const char* p = "from"; *p; p++) {
        if (lexer->lookahead != *p)
            return false;
        lexer->advance(lexer, false);
    }
    if (is_ident_char(lexer->lookahead))
        return false;
    lexer->mark_end(lexer);
    lexer->result_symbol = name_follows(lexer) ? RETURN_FROM : FROM_NAME;
    return valid_symbols[lexer->result_symbol];
}

bool tree_sitter_goose_external_scanner_scan(void* payload, TSLexer* lexer, const bool* valid_symbols) {
    FunctionContext* context = (FunctionContext*)payload;
    while (iswspace(lexer->lookahead) || lexer->lookahead == 0xFEFF)
        lexer->advance(lexer, true);

    // An error-recovery state admits every external token. There is no
    // function context to commit in that state.
    if (!(valid_symbols[CORO_OPEN] && valid_symbols[FN_OPEN])) {
        if (lexer->lookahead == '{' && (valid_symbols[CORO_OPEN] || valid_symbols[ASYNC_OPEN] || valid_symbols[STREAM_OPEN] || valid_symbols[FN_OPEN])) {
            if (valid_symbols[FN_OPEN]) {
                if (context->depth) ++context->depth;
                lexer->result_symbol = FN_OPEN;
            } else {
                context->depth = 1;
                context->mode = valid_symbols[STREAM_OPEN] ? MANUAL | ASYNC : valid_symbols[ASYNC_OPEN] ? ASYNC : MANUAL;
                lexer->result_symbol = valid_symbols[STREAM_OPEN] ? STREAM_OPEN : valid_symbols[ASYNC_OPEN] ? ASYNC_OPEN : CORO_OPEN;
            }
            lexer->advance(lexer, false);
            return true;
        }
        if (lexer->lookahead == '}' && valid_symbols[FN_CLOSE]) {
            if (context->depth && !--context->depth) context->mode = 0;
            lexer->result_symbol = FN_CLOSE;
            lexer->advance(lexer, false);
            return true;
        }
        bool yield = context->depth == 1 && (context->mode & MANUAL) && valid_symbols[YIELD] && lexer->lookahead == 'y';
        bool await = context->depth == 1 && (context->mode & ASYNC) && valid_symbols[AWAIT] && lexer->lookahead == 'a';
        if (yield || await) {
            for (const char* c = yield ? "yield" : "await"; *c; ++c) {
                if (lexer->lookahead != *c) return false;
                lexer->advance(lexer, false);
            }
            if (iswalnum(lexer->lookahead) || lexer->lookahead == '_') return false;
            lexer->result_symbol = yield ? YIELD : AWAIT;
            return true;
        }
    }
    if (lexer->lookahead == 'f' && valid_symbols[RETURN_FROM])
        return scan_from(lexer, valid_symbols);
    if (!valid_symbols[BLOCK_COMMENT]) return false;
    if (lexer->lookahead != '/')
        return false;
    lexer->advance(lexer, false);
    if (lexer->lookahead != '*')
        return false;
    lexer->advance(lexer, false);

    unsigned depth = 1;
    while (depth > 0 && !lexer->eof(lexer)) {
        if (lexer->lookahead == '*') {
            lexer->advance(lexer, false);
            if (lexer->lookahead == '/') {
                lexer->advance(lexer, false);
                --depth;
            }
        } else if (lexer->lookahead == '/') {
            lexer->advance(lexer, false);
            if (lexer->lookahead == '*') {
                lexer->advance(lexer, false);
                ++depth;
            }
        } else {
            lexer->advance(lexer, false);
        }
    }

    lexer->mark_end(lexer);
    lexer->result_symbol = BLOCK_COMMENT;
    return true;
}
