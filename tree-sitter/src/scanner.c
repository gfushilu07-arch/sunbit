// External scanner for the Goose grammar: block comments, which nest. An
// unterminated one runs to the end of the file, as it reads while being typed.

#include "tree_sitter/parser.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wctype.h>

enum TokenType {
    BLOCK_COMMENT, CORO_OPEN, FN_OPEN, FN_CLOSE, YIELD,
};

// Zero outside a coroutine, one in its body, larger in nested ordinary
// functions. Block braces are distinguished by grammar context, so strings,
// comments, and unrelated lexical blocks never affect this depth.
void* tree_sitter_goose_external_scanner_create(void) { return calloc(1, sizeof(uint32_t)); }

void tree_sitter_goose_external_scanner_destroy(void* payload) { free(payload); }

unsigned tree_sitter_goose_external_scanner_serialize(void* payload, char* buffer) {
    memcpy(buffer, payload, sizeof(uint32_t));
    return sizeof(uint32_t);
}

void tree_sitter_goose_external_scanner_deserialize(void* payload, const char* buffer, unsigned length) {
    if (length == sizeof(uint32_t)) memcpy(payload, buffer, length);
    else *(uint32_t*)payload = 0;
}

bool tree_sitter_goose_external_scanner_scan(void* payload, TSLexer* lexer, const bool* valid_symbols) {
    uint32_t* function_depth = (uint32_t*)payload;
    while (iswspace(lexer->lookahead) || lexer->lookahead == 0xFEFF)
        lexer->advance(lexer, true);

    // An error-recovery state admits every external token. There is no
    // function context to commit in that state.
    if (!(valid_symbols[CORO_OPEN] && valid_symbols[FN_OPEN])) {
        if (lexer->lookahead == '{' && (valid_symbols[CORO_OPEN] || valid_symbols[FN_OPEN])) {
            if (valid_symbols[CORO_OPEN]) *function_depth = 1;
            else if (*function_depth) ++*function_depth;
            lexer->result_symbol = valid_symbols[CORO_OPEN] ? CORO_OPEN : FN_OPEN;
            lexer->advance(lexer, false);
            return true;
        }
        if (lexer->lookahead == '}' && valid_symbols[FN_CLOSE]) {
            if (*function_depth) --*function_depth;
            lexer->result_symbol = FN_CLOSE;
            lexer->advance(lexer, false);
            return true;
        }
        if (*function_depth == 1 && valid_symbols[YIELD] && lexer->lookahead == 'y') {
            for (const char* c = "yield"; *c; ++c) {
                if (lexer->lookahead != *c) return false;
                lexer->advance(lexer, false);
            }
            if (iswalnum(lexer->lookahead) || lexer->lookahead == '_') return false;
            lexer->result_symbol = YIELD;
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
