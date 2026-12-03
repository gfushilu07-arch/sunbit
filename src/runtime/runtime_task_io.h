/* A request's buffer lives outside the movable task slot table. It remains
   available to the driver until acknowledgement, even on cancellation. */
typedef struct gs_io_operation {
    uint64_t serial;
    void *request;
    int64_t result;
    FILE *opened;
    uint8_t opening, cancelling;
    unsigned char bytes[4096];
} gs_io_operation;

static void gs_io_complete(uint64_t domain, uint64_t job, uint64_t serial, int64_t result) {
    gs_task_slot *s = gs_task_lookup(job);
    if (gs_tasks.domain != domain || !s || !s->io || s->io->serial != serial || !s->io->request) return;
    s->io->request = NULL;
    s->io->result = result;
    if (s->io->opening && result >= 0) {
        /* Keep the newly opened reader with the request across the caller's
           cancellation checkpoint. An unclaimed success is closed on drop. */
#ifdef _WIN32
        s->io->opened = _fdopen((int)result, "rb");
#else
        s->io->opened = fdopen((int)result, "rb");
#endif
        s->io->result = s->io->opened ? 0 : -errno;
        if (!s->io->opened) {
#ifdef _WIN32
            _close((int)result);
#else
            close((int)result);
#endif
        }
    }
    --gs_tasks.io_pending;
    if (s->state == GS_TASK_WAITING) gs_task_enqueue(s);
}

static int gs_io_interrupt(gs_task_slot *s) {
    if (!s->io->request) return 0;
    if (!s->io->cancelling) {
        s->io->cancelling = 1;
        gs_tasks.io_driver->cancel(s->io->request);
    }
    return 1;
}

static void gs_io_drain(gs_task_slot *s) {
    if (s->io && gs_io_interrupt(s)) {
        while (s->io->request) gs_tasks.io_driver->poll(gs_tasks.io_loop, -1);
    }
    if (s->io && s->io->opened) {
        fclose(s->io->opened);
        s->io->opened = NULL;
    }
}

static void gs_io_dispose(gs_task_slot *s) {
    gs_io_drain(s);
    free(s->io);
    s->io = NULL;
}

static gs_io_operation *gs_io_reserve(uint64_t driver) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || s->io) abort();
    if (gs_tasks.io_pending >= gs_tasks.io_limit || gs_tasks.io_serial == UINT64_MAX) {
        gs_task_set_error(s, GS_TASK_CAPACITY);
        return NULL;
    }
    if (!gs_tasks.io_loop) {
        gs_tasks.io_driver = (const gs_io_driver *)(uintptr_t)driver;
        gs_tasks.io_loop = gs_tasks.io_driver->open_loop(gs_io_complete);
        if (!gs_tasks.io_loop) { gs_task_set_error(s, GS_TASK_CAPACITY); return NULL; }
    }
    s->io = (gs_io_operation *)calloc(1, sizeof *s->io);
    if (!s->io) { gs_task_set_error(s, GS_TASK_CAPACITY); return NULL; }
    s->io->serial = ++gs_tasks.io_serial;
    return s->io;
}

GS_API void gs_io_open_begin(uint64_t driver, sl_u8 path, int64_t size) {
    gs_io_operation *r = gs_io_reserve(driver);
    if (!r) return;
    r->opening = 1;
    if (size < 0 || size >= GS_OS_PATH_MAX || size > path.len) { r->result = -EINVAL; return; }
    path.len = size;
    gs_os_char native[GS_OS_PATH_MAX];
    if (gs_os_native(path, native) < 0) { r->result = -EINVAL; return; }
    memcpy(r->bytes, path.data, (size_t)size);
    r->bytes[size] = 0;
    r->result = gs_tasks.io_driver->open_reader(gs_tasks.io_loop, gs_tasks.domain, gs_tasks.current,
                                                r->serial, (const char *)r->bytes, &r->request);
    if (r->request) ++gs_tasks.io_pending;
}

GS_API void gs_io_read_begin(uint64_t driver, uint64_t token, int64_t offset, int64_t size) {
    if (!token) abort();
    gs_io_operation *r = gs_io_reserve(driver);
    if (!r) return;
    if (offset < 0 || size <= 0 || size > (int64_t)sizeof r->bytes) { r->result = -EINVAL; return; }
    FILE *file = (FILE *)(uintptr_t)token;
#ifdef _WIN32
    int fd = _fileno(file);
#else
    int fd = fileno(file);
#endif
    if (fd < 0) { r->result = -errno; return; }
    r->result = gs_tasks.io_driver->read_at(gs_tasks.io_loop, gs_tasks.domain, gs_tasks.current, r->serial,
                                            fd, offset, r->bytes, (unsigned)size, &r->request);
    if (r->request) ++gs_tasks.io_pending;
}

GS_API void gs_io_park(uint64_t job) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || s->id != job || (!s->io && !s->failed)) abort();
    if (!s->io || !s->io->request) { gs_task_requeue(); return; }
    s->state = GS_TASK_WAITING;
    gs_tasks.current = 0;
    if (s->failed || s->cancelled) gs_io_interrupt(s);
}

GS_API int64_t gs_io_open_error(void) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || !s->io || !s->io->opening || s->io->request) abort();
    return -s->io->result;
}

GS_API uint64_t gs_io_open_take(void) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || !s->io || !s->io->opening || s->io->request) abort();
    uint64_t token = (uint64_t)(uintptr_t)s->io->opened;
    s->io->opened = NULL;
    gs_io_dispose(s);
    return token;
}

GS_API int64_t gs_io_read_take(void *bytes) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || !s->io || s->io->opening || s->io->request) abort();
    int64_t n = s->io->result;
    if (n > (int64_t)sizeof s->io->bytes) abort();
    if (n > 0) memcpy(bytes, s->io->bytes, (size_t)n);
    gs_io_dispose(s);
    return n;
}

GS_API void gs_task_set_io_limit(uint32_t limit) { gs_tasks.io_limit = limit; }
