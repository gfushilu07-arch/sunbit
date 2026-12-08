/* Trace async endpoints and the bundle fixture's two distinct input files. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <io.h>
#include <wchar.h>
#endif
static FILE *file_handles[4];
static void file_event(char event, int slot) {
    FILE *events = fopen("handles.trace", "ab");
    if (!events || fprintf(events, "%c%c\n", event, "rwab"[slot]) != 3 || fclose(events)) abort();
}
static FILE *trace_opened(FILE *file, int slot) {
    if (file && slot >= 0) {
        if (file_handles[slot]) abort();
        file_handles[slot] = file;
        file_event('+', slot);
    }
    return file;
}
#ifdef _WIN32
static FILE *trace_wopen(const wchar_t *path, const wchar_t *mode) {
    int slot = wcscmp(mode, L"rb") ? -1 : !wcscmp(path, L"bundle-input") ? 2 : !wcscmp(path, L"bundle-second") ? 3 : -1;
    return trace_opened(_wfopen(path, mode), slot);
}
#define _wfopen trace_wopen
#else
static FILE *trace_open(const char *path, const char *mode) {
    int slot = strcmp(mode, "rb") ? -1 : !strcmp(path, "bundle-input") ? 2 : !strcmp(path, "bundle-second") ? 3 : -1;
    return trace_opened(fopen(path, mode), slot);
}
#define fopen trace_open
#endif
static FILE *trace_adopt(int fd, const char *mode) {
    int writing = mode[0] == 'w';
#ifdef _WIN32
    FILE *file = _fdopen(fd, mode);
#else
    FILE *file = fdopen(fd, mode);
#endif
    return trace_opened(file, writing);
}
static int trace_close(FILE *file) {
    for (int i = 0; i < 4; ++i) if (file_handles[i] == file) {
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
