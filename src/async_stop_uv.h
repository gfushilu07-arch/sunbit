/* Only the libuv loop thread reads or modifies this state. The OS handler is
   libuv's; the application sees events only in an ordinary loop callback. */
#include <signal.h>

struct gs_uv_stop {
    gs_uv_pending pending;
    uv_signal_t watchers[2];
#ifndef _WIN32
    /* Indexed by initialized watcher. A signum of zero means start failed. */
    struct sigaction prior[2];
    int armed[2];
#endif
    unsigned handles, sources;
    uint8_t seen, waiting, cancelled;
    uint64_t domain, job, serial;
};

static uv_once_t gs_uv_stop_once = UV_ONCE_INIT;
static uv_sem_t gs_uv_stop_owner;
static int gs_uv_stop_init_error;
static void gs_uv_stop_init_owner(void) { gs_uv_stop_init_error = uv_sem_init(&gs_uv_stop_owner, 1); }

static void gs_uv_stop_event(uv_signal_t *watcher, int signum) {
    (void)signum;
    ((gs_uv_stop *)watcher->data)->seen = 1;
}

static void gs_uv_stop_closed(uv_handle_t *h) {
    gs_uv_stop *stop = (gs_uv_stop *)h->data;
    if (!--stop->handles) free(stop);
}

static void gs_uv_stop_release(gs_uv_loop *host) {
    gs_uv_stop *stop = host->stop;
    if (!stop) return;
    host->stop = NULL;
    if (!stop->handles) free(stop);
    else for (unsigned i = 0; i < stop->handles; ++i) {
        uv_signal_stop(&stop->watchers[i]);
#ifndef _WIN32
        /* libuv resets the entire action to a plain SIG_DFL on last stop. */
        if (stop->armed[i]) sigaction(stop->armed[i], &stop->prior[i], NULL);
#endif
        uv_close((uv_handle_t *)&stop->watchers[i], gs_uv_stop_closed);
    }
    uv_sem_post(&gs_uv_stop_owner);
}

static void gs_uv_stop_cancel(void *request) { ((gs_uv_stop *)request)->cancelled = 1; }

static int gs_uv_stop_enable(void *loop) {
    gs_uv_loop *host = (gs_uv_loop *)loop;
    if (host->stop) return (int)host->stop->sources;
    uv_once(&gs_uv_stop_once, gs_uv_stop_init_owner);
    if (gs_uv_stop_init_error) return gs_uv_stop_init_error;
    if (uv_sem_trywait(&gs_uv_stop_owner)) return UV_EBUSY;
    int rc = 0;
    unsigned sources = 3;
#ifdef _WIN32
    const int signals[] = { SIGINT, SIGBREAK };
    DWORD pid;
    if (!GetConsoleProcessList(&pid, 1)) rc = UV_ENOTSUP;
#else
    const int signals[] = { SIGINT, SIGTERM };
    /* libuv restores SIG_DFL on last unsubscribe. Do not replace a host's
       existing handler or turn an inherited ignore into a default action. */
    struct sigaction dispositions[2];
    sigset_t mask;
    if (pthread_sigmask(SIG_SETMASK, NULL, &mask)) rc = UV_EINVAL;
    for (unsigned i = 0; !rc && i < 2; ++i) {
        if (sigaction(signals[i], NULL, &dispositions[i])) rc = uv_translate_sys_error(errno);
        else if (dispositions[i].sa_handler != SIG_DFL || sigismember(&mask, signals[i])) sources &= ~(1u << i);
    }
#endif
    if (!rc && !sources) rc = UV_EBUSY;
    if (!rc && !(host->stop = (gs_uv_stop *)calloc(1, sizeof(gs_uv_stop)))) rc = UV_ENOMEM;
    if (rc) { uv_sem_post(&gs_uv_stop_owner); return rc; }
    gs_uv_stop *stop = host->stop;
    stop->pending.cancel = gs_uv_stop_cancel;
    stop->sources = sources;
    for (unsigned i = 0; i < 2; ++i) {
        if (!(sources & (1u << i))) continue;
        unsigned slot = stop->handles;
        uv_signal_t *h = &stop->watchers[slot];
        rc = uv_signal_init(&host->loop, h);
        if (rc) break;
        ++stop->handles;
        h->data = stop;
        rc = uv_signal_start(h, gs_uv_stop_event, signals[i]);
        if (rc) break;
#ifndef _WIN32
        stop->armed[slot] = signals[i];
        stop->prior[slot] = dispositions[i];
#endif
    }
    if (rc) gs_uv_stop_release(host);
    return rc ? rc : (int)sources;
}

static int gs_uv_stop_wait(void *loop, uint64_t domain, uint64_t job, uint64_t serial, void **request) {
    gs_uv_stop *s = ((gs_uv_loop *)loop)->stop;
    if (!s) return UV_EINVAL;
    if (s->waiting) return UV_EBUSY;
    if (s->seen) return 0;
    s->domain = domain; s->job = job; s->serial = serial;
    s->waiting = 1;
    *request = s;
    return 0;
}

static int gs_uv_stop_ready(gs_uv_loop *host) {
    gs_uv_stop *s = host->stop;
    return s && s->waiting && (s->cancelled || s->seen);
}

static void gs_uv_stop_deliver(gs_uv_loop *host) {
    if (!gs_uv_stop_ready(host)) return;
    gs_uv_stop *s = host->stop;
    int rc = s->cancelled ? UV_ECANCELED : 0;
    s->waiting = s->cancelled = 0;
    host->complete(s->domain, s->job, s->serial, rc);
}
