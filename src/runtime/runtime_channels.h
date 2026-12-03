/* Bounded fixed-message channels. A direction has one slot per independently
   closable endpoint. An endpoint's parent names the shared ring by generation.
   Only its executor may inspect or modify the ring. */
enum gs_channel_result { GS_CHANNEL_BLOCKED, GS_CHANNEL_DELIVERED, GS_CHANNEL_CLOSED };

typedef struct {
    size_t capacity, width, head, count;
    void (*drop)(const void *);
    uint32_t senders, receivers;
    uint32_t head_wait[2], tail_wait[2];  /* receive, send */
    unsigned char data[];
} gs_channel_ring;

static gs_task_slot *gs_channel_endpoint(uint64_t domain, uint64_t id, uint8_t kind) {
    gs_task_slot *e = gs_task_lookup(id);
    if (!gs_tasks.root || domain != gs_tasks.domain || !e || e->kind != kind) return NULL;
    return e;
}

static gs_channel_ring *gs_channel_ring_of(const gs_task_slot *endpoint) {
    gs_task_slot *channel = gs_task_lookup(endpoint->parent);
    return (gs_channel_ring *)channel->box;
}

static uint64_t gs_channel_add_endpoint(uint64_t channel, uint8_t kind) {
    gs_task_slot *e = gs_task_allocate(kind);
    if (!e) return 0;
    e->parent = channel;
    gs_channel_ring *q = gs_channel_ring_of(e);
    if (kind == GS_TASK_SENDER) ++q->senders;
    else ++q->receivers;
    return e->id;
}

static uint64_t gs_channel_fail(int64_t code) {
    gs_task_slot *s = gs_task_lookup(gs_tasks.current);
    if (s) gs_task_set_error(s, code);
    return 0;
}

static uint64_t gs_channel_make(int64_t capacity, int64_t bytes, uint64_t *receiver,
                                void (*drop)(const void *)) {
    size_t width = (size_t)bytes;
    *receiver = 0;
    if (!gs_tasks.current || gs_task_lookup(gs_tasks.current)->dropping) return gs_channel_fail(GS_TASK_CLOSED);
    if (capacity <= 0 || bytes <= 0 || (uint64_t)bytes > SIZE_MAX ||
        (uint64_t)capacity > (SIZE_MAX - sizeof(gs_channel_ring)) / width) return gs_channel_fail(GS_TASK_CAPACITY);
    gs_channel_ring *q = (gs_channel_ring *)malloc(sizeof *q + (size_t)capacity * width);
    if (!q) return gs_channel_fail(GS_TASK_CAPACITY);
    memset(q, 0, sizeof *q);
    q->capacity = (size_t)capacity;
    q->width = width;
    q->drop = drop;
    gs_task_slot *s = gs_task_allocate(GS_TASK_CHANNEL);
    if (!s) { free(q); return gs_channel_fail(GS_TASK_CAPACITY); }
    s->box = q;
    uint64_t channel = s->id, sender = gs_channel_add_endpoint(channel, GS_TASK_SENDER);
    if (sender) *receiver = gs_channel_add_endpoint(channel, GS_TASK_RECEIVER);
    if (!*receiver) {
        if (sender) gs_task_release(gs_task_lookup(sender));
        gs_task_release(gs_task_lookup(channel));
        return gs_channel_fail(GS_TASK_CAPACITY);
    }
    return sender;
}

GS_API uint64_t gs_channel_open(int64_t capacity, int64_t bytes, uint64_t *receiver) {
    return gs_channel_make(capacity, bytes, receiver, NULL);
}

static void gs_channel_drop_reader(const void *message) {
    uint64_t token;
    memcpy(&token, message, sizeof token);
    gs_file_reader_close(token);
}

GS_API uint64_t gs_channel_open_readers(int64_t capacity, uint64_t *receiver) {
    return gs_channel_make(capacity, sizeof(uint64_t), receiver, gs_channel_drop_reader);
}

static void gs_channel_discard_ring(gs_task_slot *s) {
    gs_channel_ring *q = (gs_channel_ring *)s->box;
    if (q->drop) {
        while (q->count) {
            q->drop(q->data + q->head * q->width);
            if (++q->head == q->capacity) q->head = 0;
            --q->count;
        }
    } else q->count = 0;
}

GS_API uint64_t gs_channel_clone(uint64_t domain, uint64_t id, uint8_t sending) {
    uint8_t kind = sending ? GS_TASK_SENDER : GS_TASK_RECEIVER;
    gs_task_slot *e = gs_channel_endpoint(domain, id, kind);
    if (!e || !gs_tasks.current || gs_task_lookup(gs_tasks.current)->dropping) return gs_channel_fail(GS_TASK_CLOSED);
    uint64_t copy = gs_channel_add_endpoint(e->parent, kind);
    return copy ? copy : gs_channel_fail(GS_TASK_CAPACITY);
}

static void gs_channel_complete(gs_task_slot *job, uint8_t result);
static void gs_channel_progress(uint64_t channel, uint64_t retired);

GS_API void gs_channel_close(uint64_t domain, uint64_t id, uint8_t sending) {
    gs_task_slot *e = gs_channel_endpoint(domain, id, sending ? GS_TASK_SENDER : GS_TASK_RECEIVER);
    if (!e) return;
    uint64_t channel = e->parent;
    gs_channel_ring *q = gs_channel_ring_of(e);
    if (sending) --q->senders;
    else if (!--q->receivers) gs_channel_discard_ring(gs_task_lookup(channel));
    gs_task_release(e);
    /* Complete requests specific to this clone, including one behind a
       blocked request on another clone. */
    uint32_t index = q->head_wait[sending != 0];
    while (index) {
        gs_task_slot *job = &gs_tasks.slots[index - 1];
        index = job->transfer.next;
        if (job->transfer.endpoint == id) gs_channel_complete(job, GS_CHANNEL_CLOSED);
    }
    gs_channel_progress(channel, id);
    if (!q->senders && !q->receivers) gs_task_release(gs_task_lookup(channel));
}

static int gs_channel_try_send(uint64_t domain, uint64_t id, const void *value, size_t size) {
    gs_task_slot *e = gs_channel_endpoint(domain, id, GS_TASK_SENDER);
    if (!e) return GS_CHANNEL_CLOSED;
    gs_channel_ring *q = gs_channel_ring_of(e);
    if (!q->receivers) return GS_CHANNEL_CLOSED;
    if (size != q->width) abort();
    if (q->count == q->capacity) return GS_CHANNEL_BLOCKED;
    size_t tail = q->head >= q->capacity - q->count
                      ? q->head - (q->capacity - q->count) : q->head + q->count;
    memcpy(q->data + tail * size, value, size);
    ++q->count;
    return GS_CHANNEL_DELIVERED;
}

static int gs_channel_try_recv(uint64_t domain, uint64_t id, void *dest, size_t size) {
    gs_task_slot *e = gs_channel_endpoint(domain, id, GS_TASK_RECEIVER);
    if (!e) return GS_CHANNEL_CLOSED;
    gs_channel_ring *q = gs_channel_ring_of(e);
    if (size != q->width) abort();
    if (!q->count) return q->senders ? GS_CHANNEL_BLOCKED : GS_CHANNEL_CLOSED;
    memcpy(dest, q->data + q->head * size, size);
    if (++q->head == q->capacity) q->head = 0;
    --q->count;
    return GS_CHANNEL_DELIVERED;
}

static int gs_channel_readable(uint64_t receiver) {
    gs_task_slot *e = gs_channel_endpoint(gs_tasks.domain, receiver, GS_TASK_RECEIVER);
    if (!e) return -1;
    gs_channel_ring *q = gs_channel_ring_of(e);
    return q->count != 0 || !q->senders;
}

static void gs_channel_unlink(gs_task_slot *job) {
    gs_channel_request *r = &job->transfer;
    if (!r->linked) return;
    gs_channel_ring *q = (gs_channel_ring *)gs_task_lookup(r->channel)->box;
    if (r->prev) gs_tasks.slots[r->prev - 1].transfer.next = r->next;
    else q->head_wait[r->sending] = r->next;
    if (r->next) gs_tasks.slots[r->next - 1].transfer.prev = r->prev;
    else q->tail_wait[r->sending] = r->prev;
    r->linked = 0;
    r->prev = r->next = 0;
}

static void gs_channel_dispose_payload(gs_channel_request *r) {
    if (r->drop) r->drop(r->payload);
    free(r->payload);
    memset(r, 0, sizeof *r);
}

static void gs_channel_drop_request(gs_task_slot *job) {
    gs_channel_unlink(job);
    gs_channel_dispose_payload(&job->transfer);
}

static void gs_channel_complete(gs_task_slot *job, uint8_t result) {
    gs_channel_request *r = &job->transfer;
    gs_channel_unlink(job);
    r->result = result;
    if (result == GS_CHANNEL_DELIVERED) {
        gs_channel_ring *q = (gs_channel_ring *)gs_task_lookup(r->channel)->box;
        r->drop = r->sending ? NULL : q->drop;
    }
    if ((r->sending || result == GS_CHANNEL_CLOSED) && !r->drop) {
        free(r->payload);
        r->payload = NULL;
    }
    gs_task_enqueue(job);
}

/* Commit only at FIFO heads. Registering a coming operation does not allow
   it to overtake an older waiter, even when the ring already has room. */
static void gs_channel_progress(uint64_t channel, uint64_t retired) {
    gs_channel_ring *q = (gs_channel_ring *)gs_task_lookup(channel)->box;
    int changed;
    do {
        changed = 0;
        for (int sending = 0; sending <= 1; ++sending) {
            uint32_t index = q->head_wait[sending];
            if (!index) continue;
            gs_task_slot *job = &gs_tasks.slots[index - 1];
            gs_channel_request *r = &job->transfer;
            int result = sending ? gs_channel_try_send(gs_tasks.domain, r->endpoint, r->payload, q->width)
                                 : gs_channel_try_recv(gs_tasks.domain, r->endpoint, r->payload, q->width);
            if (result == GS_CHANNEL_BLOCKED) continue;
            gs_channel_complete(job, (uint8_t)result);
            changed = 1;
        }
    } while (changed);
    if (!gs_tasks.channel_observers) return;
    for (uint32_t i = 0; i < gs_tasks.used; ++i) {
        gs_task_slot *s = &gs_tasks.slots[i];
        if (s->state != GS_TASK_WAITING || !s->selection.readable) continue;
        for (uint32_t j = 0; j < s->selection.count; ++j) {
            gs_task_choice *choice = &s->selection.choices[j];
            if (choice->kind != GS_READY_READABLE) continue;
            gs_task_slot *e = gs_task_lookup(choice->ticket);
            if (choice->ticket == retired || (e && e->parent == channel)) {
                gs_task_probe_choices(s, gs_task_now());
                break;
            }
        }
    }
}

static void gs_channel_stage(uint64_t domain, uint64_t id, const void *value, size_t bytes,
                             uint8_t sending, void (*drop)(const void *)) {
    gs_task_slot *job = gs_task_lookup(gs_tasks.current);
    if (!job || job->transfer.endpoint) abort();
    gs_task_slot *e = gs_channel_endpoint(domain, id, sending ? GS_TASK_SENDER : GS_TASK_RECEIVER);
    gs_channel_ring *q = e ? gs_channel_ring_of(e) : NULL;
    if (q && (q->width != bytes || (sending && q->drop != drop))) abort();
    void *storage = q ? malloc(bytes) : NULL;
    if (!storage) {
        if (drop) drop(value);
        gs_channel_fail(q ? GS_TASK_CAPACITY : GS_TASK_CLOSED);
        return;
    }
    if (sending) memcpy(storage, value, bytes);
    job->transfer.endpoint = id;
    job->transfer.channel = e->parent;
    job->transfer.sending = sending;
    job->transfer.bytes = bytes;
    job->transfer.payload = storage;
    job->transfer.drop = drop;
}

GS_API void gs_channel_stage_send(uint64_t domain, uint64_t id, const void *value, size_t bytes) {
    gs_channel_stage(domain, id, value, bytes, 1, NULL);
}
GS_API void gs_channel_stage_reader(uint64_t domain, uint64_t id, uint64_t token) {
    gs_channel_stage(domain, id, &token, sizeof token, 1, gs_channel_drop_reader);
}
GS_API void gs_channel_stage_recv(uint64_t domain, uint64_t id, int64_t bytes) {
    gs_channel_stage(domain, id, NULL, (size_t)bytes, 0, NULL);
}

GS_API void gs_channel_park(uint64_t current) {
    gs_task_slot *job = gs_task_lookup(gs_tasks.current);
    if (!job || job->id != current || !job->transfer.endpoint) abort();
    gs_channel_request *r = &job->transfer;
    gs_channel_ring *q = (gs_channel_ring *)gs_task_lookup(r->channel)->box;
    uint32_t index = (uint32_t)current, prev = q->tail_wait[r->sending];
    if (prev) gs_tasks.slots[prev - 1].transfer.next = index;
    else q->head_wait[r->sending] = index;
    q->tail_wait[r->sending] = index;
    r->linked = 1;
    r->prev = prev;
    job->state = GS_TASK_WAITING;
    gs_tasks.current = 0;
    gs_channel_progress(r->channel, 0);
}

GS_API uint8_t gs_channel_delivered(void) {
    gs_task_slot *job = gs_task_lookup(gs_tasks.current);
    if (!job || !job->transfer.result) abort();
    uint8_t ok = job->transfer.result == GS_CHANNEL_DELIVERED;
    if ((!ok || job->transfer.sending) && !job->transfer.drop) gs_channel_drop_request(job);
    return ok;
}

GS_API void gs_channel_take(void *value, size_t bytes) {
    gs_task_slot *job = gs_task_lookup(gs_tasks.current);
    gs_channel_request *r = job ? &job->transfer : NULL;
    if (!r || !r->payload || r->bytes != bytes ||
        (r->sending ? r->result != GS_CHANNEL_CLOSED || !r->drop : r->result != GS_CHANNEL_DELIVERED)) abort();
    memcpy(value, r->payload, bytes);
    r->drop = NULL;
    gs_channel_drop_request(job);
}
