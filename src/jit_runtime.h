#pragma once
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    const char *name;
    const void *address;
} GooseJitSymbol;

const GooseJitSymbol *goose_jit_symbols(void);
/* `walk` is TinyCC's _tcc_backtrace under goose run -g, which an
   abort then prints the Goose frames with; NULL otherwise. */
int goose_jit_run(int (*entry)(int, char **), void (*cleanup)(void),
                  int argc, char **argv, const char *resource_dir, void *walk);
int sunbit_write_file_atomic(const char *path, const char *data, size_t size);

#ifdef __cplusplus
}
#endif
