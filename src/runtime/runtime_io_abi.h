/* The native driver owns requests until their completion callback. The task
   runtime owns buffers and identifies a wait by root, job and request number.
   Poll and all callbacks run on the creating thread. */
typedef void (*gs_io_completion)(uint64_t domain, uint64_t job, uint64_t serial, int64_t result);
typedef struct {
    void *(*open_loop)(gs_io_completion complete);
    void (*close_loop)(void *loop);
    void (*poll)(void *loop, int64_t timeout_ms);
    int (*read_at)(void *loop, uint64_t domain, uint64_t job, uint64_t serial,
                   int fd, int64_t offset, unsigned char *buffer, unsigned size, void **request);
    void (*cancel)(void *request);
    int (*open_reader)(void *loop, uint64_t domain, uint64_t job, uint64_t serial,
                       const char *path, void **request);
} gs_io_driver;
