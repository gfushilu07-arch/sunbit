/* Copy the same 4096-byte blocks as filescan, with one request in flight. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#define close_fd _close
#else
#include <unistd.h>
#define close_fd close
#endif
#include "../../src/runtime/runtime_io_abi.h"

extern uint64_t gs_uv_backend_token(void);
static int ready;
static int64_t completed;
static void finish(uint64_t domain, uint64_t job, uint64_t serial, int64_t result) {
    (void)domain; (void)job; (void)serial;
    completed = result;
    ready = 1;
}

static int64_t wait_for(const gs_io_driver *driver, void *loop, void *request, int status) {
    if (!request) return status;
    while (!ready) driver->poll(loop, -1);
    ready = 0;
    return completed;
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
#ifdef _WIN32
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    const gs_io_driver *driver = (const gs_io_driver *)(uintptr_t)gs_uv_backend_token();
    void *loop = driver->open_loop(finish);
    if (!loop) return 1;
    void *request = NULL;
    uint64_t serial = 1;
    int status = driver->open_reader(loop, 1, 1, serial, argv[1], &request);
    int fd = (int)wait_for(driver, loop, request, status);
    int rc = 1;
    if (fd >= 0) {
        unsigned char bytes[4096];
        int64_t offset = 0;
        for (;;) {
            request = NULL;
            status = driver->read_at(loop, 1, 1, ++serial, fd, offset, bytes, sizeof bytes, &request);
            int64_t n = wait_for(driver, loop, request, status);
            if (n == 0) { rc = fflush(stdout) != 0; break; }
            if (n < 0 || fwrite(bytes, 1, (size_t)n, stdout) != (size_t)n) break;
            offset += n;
        }
        close_fd(fd);
    }
    driver->close_loop(loop);
    return rc;
}
