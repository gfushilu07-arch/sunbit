/* Activation storage for recursive await. All activations of a job share
   its scheduler ticket, scope and wait registration. The loop drives one
   activation at a time, regardless of the depth of the source call chain. */
typedef struct gs_task_call {
    struct gs_task_call *caller;
    gs_task_callback callback;
    uint64_t id;
    size_t capacity, size;
    uint8_t live;
    unsigned char data[];
} gs_task_call;

typedef struct gs_task_calls {
    gs_task_call *top, *driving, *result;
} gs_task_calls;

static void gs_task_free_calls(gs_task_calls *calls) {
    if (!calls) return;
    while (calls->top) {
        gs_task_call *f = calls->top;
        calls->top = f->caller;
        free(f);
        --gs_tasks.frames;
    }
    free(calls->result);
    free(calls);
}

GS_API void gs_task_set_frame_limit(uint32_t limit) { gs_tasks.frame_limit = limit; }

GS_API uint64_t gs_task_call_reserve(size_t frame, size_t result) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (!s) abort();
    size_t size = frame > result ? frame : result;
    if (s->dropping || gs_tasks.frames == gs_tasks.frame_limit || size > SIZE_MAX - sizeof(gs_task_call) ||
        gs_tasks.last_call == UINT64_MAX) {
        gs_task_set_error(s, s->dropping ? GS_TASK_CLOSED : GS_TASK_CAPACITY);
        return 0;
    }
    if (!s->calls) s->calls = (gs_task_calls *)calloc(1, sizeof *s->calls);
    gs_task_call *f = s->calls ? (gs_task_call *)malloc(sizeof *f + size) : NULL;
    if (!f) { gs_task_set_error(s, GS_TASK_CAPACITY); return 0; }
    memset(f, 0, sizeof *f);
    f->id = ++gs_tasks.last_call;
    f->capacity = size;
    f->caller = s->calls->top;
    s->calls->top = f;
    ++gs_tasks.frames;
    return f->id;
}

static gs_task_call *gs_task_call_at(uint64_t id) {
    gs_task_calls *calls = gs_task_lookup(gs_tasks.current)->calls;
    if (calls && calls->top && calls->top->id == id) return calls->top;
    if (calls && calls->driving && calls->driving->id == id) return calls->driving;
    abort();
}

GS_API void gs_task_call_bind(uint64_t id, gs_task_callback callback) {
    gs_task_call *f = gs_task_call_at(id);
    if (f->callback || !callback) abort();
    f->callback = callback;
}
GS_API void gs_task_call_store(uint64_t id, const void *p, size_t size) {
    gs_task_call *f = gs_task_call_at(id);
    if (f->live || size > f->capacity) abort();
    memcpy(f->data, p, size);
    f->size = size;
    f->live = 1;
}
GS_API void gs_task_call_load(uint64_t id, void *p, size_t size) {
    gs_task_call *f = gs_task_call_at(id);
    if (!f->live || f->size != size) abort();
    memcpy(p, f->data, size);
    f->live = 0;
}

GS_API uint8_t gs_task_has_call(void) {
    gs_task_calls *calls = gs_task_lookup(gs_tasks.current)->calls;
    return calls && calls->top;
}

GS_API void gs_task_call_pop(uint64_t id, uint8_t completed) {
    gs_task_calls *calls = gs_task_lookup(gs_tasks.current)->calls;
    gs_task_call *f = gs_task_call_at(id);
    if (f != calls->top || f != calls->driving) abort();
    calls->top = f->caller;
    calls->driving = NULL;
    --gs_tasks.frames;
    if (completed) {
        if (!f->live || calls->result) abort();
        calls->result = f;
        f->caller = NULL;
    } else free(f);
}

GS_API void gs_task_call_result(void *p, size_t size) {
    gs_task_calls *calls = gs_task_lookup(gs_tasks.current)->calls;
    gs_task_call *f = calls ? calls->result : NULL;
    if (!f || (p && f->size != size)) abort();
    if (p) memcpy(p, f->data, size);
    free(f);
    calls->result = NULL;
}

GS_API void gs_task_call_fail(int64_t code) {
    gs_task_set_error(gs_task_lookup(gs_tasks.current), code);
}

GS_API void gs_task_close_calls(int64_t sp, const gs_loc *at) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    gs_task_calls *calls = s ? s->calls : NULL;
    if (!calls) return;
    while (calls->top) {
        gs_task_call *f = calls->driving = calls->top;
        f->callback(f->id, 2, sp, at);
    }
    free(calls->result);
    calls->result = NULL;
}

static uint8_t gs_task_drive_call(gs_task_slot *s, int64_t sp, const gs_loc *at) {
    gs_task_calls *calls = s->calls;
    if (!calls->top) return 0;
    if (s->dropping) {
        uint8_t root = s->id == gs_tasks.root;
        gs_task_close_calls(sp, at);
        if (root) gs_task_requeue();
        return root;
    }
    gs_task_call *f = calls->driving = calls->top;
    f->callback(f->id, 1, sp, at);
    calls->driving = NULL;
    return 1;
}
