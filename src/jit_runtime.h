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
   abort then prints the Goose frames with; NULL otherwise. If a threaded
   guest terminates the CLI directly, it writes exit_diags after its output.
   The caller owns that string through the run, and reports diagnostics itself
   when the run returns. */
int goose_jit_run(int (*entry)(int, char **), void (*cleanup)(void),
                  int argc, char **argv, const char *resource_dir, void *walk,
                  int threaded, const char *exit_diags);
int sunbit_write_file_atomic(const char *path, const char *data, size_t size);

#ifdef __cplusplus
}
#endif
