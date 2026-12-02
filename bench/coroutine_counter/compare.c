/* Include the emitted translation unit so only this experiment observes the
   compiler-private frame size. Neither the reference nor the caller uses
   that layout to run the Sunbit coroutine. */
#include "generated.c"
#include <time.h>

typedef struct { int64_t pc, limit, i; } Counter;
typedef struct { uint8_t done; int64_t value; } Step;

static Step reference_resume(Counter *c) {
    switch (c->pc) {
    case 0: c->i = 0; break;
    case 1: ++c->i; break;
    default: abort();
    }
    if (c->i == c->limit) {
        c->pc = -2;
        return (Step){1, c->i};
    }
    c->pc = 1;
    return (Step){0, c->i};
}

static int64_t reference(int64_t n) {
    Counter c = {0, n, 0};
    int64_t sum = 0;
    for (;;) {
        Step s = reference_resume(&c);
        sum += s.value;
        if (s.done) return sum;
    }
}

int main(int argc, char **argv) {
    int64_t n = argc == 2 ? atoll(argv[1]) : 10000000;
    if (n < 1 || n > 100000000) return 2;
    goose_init(argc, argv);
    printf("frame bytes: sunbit %zu, C %zu\n", sizeof(_coroutine1_g), sizeof(Counter));
    printf("Sunbit data stack regions: %lld\n", (long long)gs_mainregions);
    int64_t expected = n * (n + 1) / 2;
    int64_t (*volatile kernels[2])(int64_t) = {checksum, reference};
    for (int sample = 0; sample < 8; ++sample) {
        for (int j = 0; j < 2; ++j) {
            int k = (sample + j) % 2;
            clock_t start = clock();
            int64_t sum = kernels[k](n);
            double elapsed = (double)(clock() - start) / CLOCKS_PER_SEC;
            if (sum != expected) return 1;
            printf("%s %lld %.3f ns/resume\n", k ? "C" : "sunbit",
                   (long long)sum, elapsed * 1e9 / (double)(n + 1));
        }
    }
    goose_exit();
    return 0;
}
