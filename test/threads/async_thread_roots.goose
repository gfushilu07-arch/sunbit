import task;

struct Entered { id: i64 }
struct Proceed { id: i64 }

async fn other() -> i64 {
    qput(Entered { id: 1 });
    let p = qget<Proceed>();
    await task::checkpoint();
    return p.id;
}

thread_fn worker() { print(task::run(other())); }

async fn root() -> i64 {
    let id = thread_spawn(worker);
    let ready = qget<Entered>();
    assert(ready.id == 1);
    qput(Proceed { id: 41 });
    thread_wait(id);
    await task::checkpoint();
    return 42;
}

fn main() { print(task::run(root())); }
