// One input per logq process. Only the benchmark adapter sees this channel.
static FILE *bench_input;

uint8_t bench_reader_open(sl_u8 path) {
    if (bench_input) abort();
    bench_input = gs_os_open_read(path);
    return bench_input != NULL;
}

int64_t bench_reader_chunk(int64_t max, gs_rref out) {
    return gs_os_read_stream(bench_input, max, out);
}

void bench_reader_close(void) {
    fclose(bench_input);
    bench_input = NULL;
}
