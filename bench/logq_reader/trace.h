// Included by the C compiler before the generated standalone runtime.
// Each process scans one file. Count real CRT opens/closes independently
// of either reader. The report itself uses the original stdio functions.
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <wchar.h>
#endif

static int attempts, opened, closed;
static FILE *tracked;

static void report_counts(void) {
    const char *path = getenv("BIT_READER_TRACE");
    if (!path) return;
    FILE *report = fopen(path, "w");
    if (!report) abort();
    fprintf(report, "%d %d %d\n", attempts, opened, closed);
    if (fclose(report) != 0) abort();
}

static FILE *track_open(FILE *f) {
    ++attempts;
    if (f) {
        if (tracked) abort();
        tracked = f;
        ++opened;
    }
    // Sunbit's exit can bypass atexit. Persist even a failed open.
    report_counts();
    return f;
}

static int trace_close(FILE *f) {
    if (f != tracked) return fclose(f);
    tracked = NULL;
    int rc = fclose(f);
    if (rc == 0) ++closed;
    report_counts();
    return rc;
}

#ifdef _WIN32
#define _wfopen(path, mode) track_open(_wfopen(path, mode))
#else
#define fopen(path, mode) track_open(fopen(path, mode))
#endif
#define fclose(f) trace_close(f)
