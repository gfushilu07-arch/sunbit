/* POSIX embedding: two loops may coexist, but signals belong to one subscriber. */
#define _POSIX_C_SOURCE 200809L
#ifdef NDEBUG
#undef NDEBUG
#endif
#include <assert.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include "../../../src/runtime/runtime_io_abi.h"

extern uint64_t gs_uv_stop_token(void);
static volatile sig_atomic_t caught;
static void host_handler(int signum) { (void)signum; caught = 1; }
static void unexpected(uint64_t domain, uint64_t job, uint64_t serial, int64_t n) {
    (void)domain; (void)job; (void)serial; (void)n;
    abort();
}

int main(void) {
    const gs_stop_driver *stop = (const gs_stop_driver *)(uintptr_t)gs_uv_stop_token();
    void *a = stop->io->open_loop(unexpected), *b = stop->io->open_loop(unexpected);
    struct sigaction saved = {0}, other = {0};
    sigset_t signals;
    sigemptyset(&signals);
    sigaddset(&signals, SIGINT);
    sigaddset(&signals, SIGTERM);
    assert(sigprocmask(SIG_UNBLOCK, &signals, NULL) == 0);
    sigemptyset(&saved.sa_mask);
    saved.sa_handler = host_handler;
    assert(a && b && sigaction(SIGINT, &saved, NULL) == 0 && sigaction(SIGTERM, &saved, NULL) == 0);
    assert(stop->enable(a) < 0);  /* Neither host handler may be stolen. */
    saved.sa_handler = SIG_DFL;
    sigaddset(&saved.sa_mask, SIGUSR1);
    saved.sa_flags = SA_RESTART;
    assert(sigaction(SIGTERM, &saved, NULL) == 0);
    assert(sigprocmask(SIG_BLOCK, &signals, NULL) == 0 && stop->enable(a) < 0);
    assert(sigprocmask(SIG_UNBLOCK, &signals, NULL) == 0);
    assert(stop->enable(a) == 2 && stop->enable(b) < 0 && stop->enable(a) == 2);
    assert(raise(SIGINT) == 0 && caught);
    stop->io->close_loop(a);
    assert(sigaction(SIGINT, NULL, &other) == 0 && other.sa_handler == host_handler);
    assert(sigaction(SIGTERM, NULL, &other) == 0 && other.sa_handler == SIG_DFL);
    assert((other.sa_flags & SA_RESTART) && sigismember(&other.sa_mask, SIGUSR1) == 1);
    sigemptyset(&saved.sa_mask);
    sigaddset(&saved.sa_mask, SIGUSR2);
    saved.sa_flags = 0;
    assert(sigaction(SIGINT, &saved, NULL) == 0);
    assert(stop->enable(b) == 3);
    stop->io->close_loop(b);
    assert(sigaction(SIGINT, NULL, &other) == 0 && other.sa_handler == SIG_DFL);
    assert(!(other.sa_flags & SA_RESTART) && sigismember(&other.sa_mask, SIGUSR2) == 1);
    assert(sigaction(SIGTERM, NULL, &other) == 0 && other.sa_handler == SIG_DFL);
    assert((other.sa_flags & SA_RESTART) && sigismember(&other.sa_mask, SIGUSR1) == 1);
    puts("stop subscription released and host handler preserved");
    return 0;
}
