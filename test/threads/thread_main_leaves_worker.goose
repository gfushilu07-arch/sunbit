// Process teardown must not join a worker waiting for a message that never arrives.
thread_fn wait_forever() {
    qput(qget<i64>() == 1);
    qget<i64>();
}
fn main() {
    thread_spawn(wait_forever);
    qput(1);
    print(qget<bool>());
}
