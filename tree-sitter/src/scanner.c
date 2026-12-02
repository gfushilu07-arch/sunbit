// External scanner for the Goose grammar: block comments, which nest. An
// unterminated one runs to the end of the file, as it reads while being typed.

#include "tree_sitter/parser.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wctype.h>

enum TokenType {
    BLOCK_COMMENT, CORO_OPEN, FN_OPEN, FN_CLOSE, YIELD, ASYNC_OPEN, AWAIT,
};

// Positive depth in a manual coroutine, negative in an async function. Only
// the outermost body recognizes its suspension keyword. Block braces are
// distinguished by grammar context, so strings,
// comments, and unrelated lexical blocks never affect this depth.
void* tree_sitter_goose_external_scanner_create(void) { return calloc(1, sizeof(int32_t)); }

void tree_sitter_goose_external_scanner_destroy(void* payload) { free(payload); }

unsigned tree_sitter_goose_external_scanner_serialize(void* payload, char* buffer) {
    memcpy(buffer, payload, sizeof(int32_t));
    return sizeof(int32_t);
}

void tree_sitter_goose_external_scanner_deserialize(void* payload, const char* buffer, unsigned length) {
    if (length == sizeof(int32_t)) memcpy(payload, buffer, length);
    else *(int32_t*)payload = 0;
}

bool tree_sitter_goose_external_scanner_scan(void* payload, TSLexer* lexer, const bool* valid_symbols) {
    int32_t* function_depth = (int32_t*)payload;
    while (iswspace(lexer->lookahead) || lexer->lookahead == 0xFEFF)
        lexer->advance(lexer, true);

    // An error-recovery state admits every external token. There is no
    // function context to commit in that state.
    if (!(valid_symbols[CORO_OPEN] && valid_symbols[FN_OPEN])) {
        if (lexer->lookahead == '{' && (valid_symbols[CORO_OPEN] || valid_symbols[ASYNC_OPEN] || valid_symbols[FN_OPEN])) {
            if (valid_symbols[CORO_OPEN]) { *function_depth = 1; lexer->result_symbol = CORO_OPEN; }
            else if (valid_symbols[ASYNC_OPEN]) { *function_depth = -1; lexer->result_symbol = ASYNC_OPEN; }
            else {
                *function_depth += (*function_depth > 0) - (*function_depth < 0);
                lexer->result_symbol = FN_OPEN;
            }
            lexer->advance(lexer, false);
            return true;
        }
        if (lexer->lookahead == '}' && valid_symbols[FN_CLOSE]) {
            *function_depth -= (*function_depth > 0) - (*function_depth < 0);
            lexer->result_symbol = FN_CLOSE;
            lexer->advance(lexer, false);
            return true;
        }
        bool yield = *function_depth == 1 && valid_symbols[YIELD] && lexer->lookahead == 'y';
        bool await = *function_depth == -1 && valid_symbols[AWAIT] && lexer->lookahead == 'a';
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
