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
int goose_jit_run(int (*entry)(int, char **), void (*cleanup)(void),
                  int argc, char **argv, const char *resource_dir);
int sunbit_write_file_atomic(const char *path, const char *data, size_t size);

#ifdef __cplusplus
}
#endif
