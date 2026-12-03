/* A request's buffer lives outside the movable task slot table. It remains
   available to the driver until acknowledgement, even on cancellation. */
typedef struct gs_io_read {
    uint64_t serial;
    void *request;
    int64_t result;
    uint8_t cancelling;
    unsigned char bytes[4096];
} gs_io_read;

static void gs_io_complete(uint64_t domain, uint64_t job, uint64_t serial, int64_t result) {
    gs_task_slot *s = gs_task_lookup(job);
    if (gs_tasks.domain != domain || !s || !s->io || s->io->serial != serial || !s->io->request) return;
    s->io->request = NULL;
    s->io->result = result;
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
}

static void gs_io_dispose(gs_task_slot *s) {
    gs_io_drain(s);
    free(s->io);
    s->io = NULL;
}

GS_API void gs_io_read_begin(uint64_t driver, uint64_t token, int64_t offset, int64_t size) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || s->io || !token) abort();
    if (gs_tasks.io_pending >= gs_tasks.io_limit || gs_tasks.io_serial == UINT64_MAX) {
        gs_task_set_error(s, GS_TASK_CAPACITY);
        return;
    }
    gs_io_read *r = s->io = (gs_io_read *)calloc(1, sizeof *r);
    if (!r) { gs_task_set_error(s, GS_TASK_CAPACITY); return; }
    if (offset < 0 || size <= 0 || size > (int64_t)sizeof r->bytes) { r->result = -EINVAL; return; }
    if (!gs_tasks.io_loop) {
        gs_tasks.io_driver = (const gs_io_driver *)(uintptr_t)driver;
        gs_tasks.io_loop = gs_tasks.io_driver->open_loop(gs_io_complete);
        if (!gs_tasks.io_loop) { gs_task_set_error(s, GS_TASK_CAPACITY); return; }
    }
    FILE *file = (FILE *)(uintptr_t)token;
#ifdef _WIN32
    int fd = _fileno(file);
#else
    int fd = fileno(file);
#endif
    if (fd < 0) { r->result = -errno; return; }
    r->serial = ++gs_tasks.io_serial;
    r->result = gs_tasks.io_driver->read_at(gs_tasks.io_loop, gs_tasks.domain, s->id, r->serial,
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

GS_API int64_t gs_io_read_take(void *bytes) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s || !s->io || s->io->request) abort();
    int64_t n = s->io->result;
    if (n > (int64_t)sizeof s->io->bytes) abort();
    if (n > 0) memcpy(bytes, s->io->bytes, (size_t)n);
    gs_io_dispose(s);
    return n;
}

GS_API void gs_task_set_io_limit(uint32_t limit) { gs_tasks.io_limit = limit; }
