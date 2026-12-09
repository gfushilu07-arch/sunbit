/* Linux test-only observer for the process running TinyCC guest code. */
#include <stdlib.h>
#include <unistd.h>

extern void __asan_init(void) __attribute__((weak));
static void on_exit_observed(void) {
    const char msg[] = "sunbit-test: host atexit\n";
    if (write(STDERR_FILENO, msg, sizeof(msg) - 1) != sizeof(msg) - 1)
        _Exit(90);
}

__attribute__((constructor)) static void observe_host(void) {
    /* Helpers such as the sanitizer's symbolizer run as separate programs. */
    unsetenv("LD_PRELOAD");
    if (!__asan_init) {
        const char msg[] = "sunbit-test: compiler requires SUNBIT_SANITIZE_HOST=ON\n";
        (void)write(STDERR_FILENO, msg, sizeof(msg) - 1);
        _Exit(90);
    }
    if (atexit(on_exit_observed) != 0)
        _Exit(90);
}
