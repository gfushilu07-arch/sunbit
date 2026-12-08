// Pause the first worker during a nonlocal return. A second worker uses the
// same target before the first is allowed to finish unwinding.
struct Ready { n: i64 }
struct Resume { n: i64 }
struct Done { n: i64 }
fn leave(n: i64) { return [n, n + 1], n * 2 from result; }
fn middle(n: i64) {
    defer {
        if n == 7 {
            qput(Ready { n: n });
            qget<Resume>();
        }
    }
    leave(n);
}
fn result(n: i64) -> i64[>..], i64 {
    middle(n);
    return [], 0;
}
thread_fn worker(n: i64) {
    let values, twice = result(n);
    assert(values.len == 2 && values[0] == n && values[1] == n + 1 && twice == n * 2);
    qput(Done { n: twice });
}
fn main() {
    let first = thread_spawn(worker, 7);
    assert(qget<Ready>().n == 7);
    let second = thread_spawn(worker, 11);
    thread_wait(second);
    print(qget<Done>().n);
    qput(Resume { n: 0 });
    thread_wait(first);
    print(qget<Done>().n);
}
