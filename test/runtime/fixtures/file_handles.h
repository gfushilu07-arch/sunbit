/* Count only FILEs adopted from asynchronous opens. Trace records survive a
   failing application's exit and distinguish the read and write endpoints. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <io.h>
#endif
static FILE *file_handles[2];
static void file_event(char event, int writing) {
    FILE *events = fopen("handles.trace", "ab");
    if (!events || fprintf(events, "%c%c\n", event, writing ? 'w' : 'r') != 3 || fclose(events)) abort();
}
static FILE *trace_adopt(int fd, const char *mode) {
    int writing = mode[0] == 'w';
#ifdef _WIN32
    FILE *file = _fdopen(fd, mode);
#else
    FILE *file = fdopen(fd, mode);
#endif
    if (file) {
        if (file_handles[writing]) abort();
        file_handles[writing] = file;
        file_event('+', writing);
    }
    return file;
}
static int trace_close(FILE *file) {
    for (int i = 0; i < 2; ++i) if (file_handles[i] == file) {
        file_event('-', i);
        file_handles[i] = NULL;
        if (i == 1 && getenv("SUNBIT_TEST_WRITER_CLOSE_ERROR")) {
            if (fclose(file) != 0) abort();
            errno = EIO;
            return EOF;
        }
    }
    return fclose(file);
}
#ifdef _WIN32
#define _fdopen trace_adopt
#else
#define fdopen trace_adopt
#endif
#define fclose trace_close
#define gs_uv_backend_token gs_test_file_backend
