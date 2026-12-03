import task;

struct Entered { id: i64 }
struct Proceed { id: i64 }

async fn add_one(n: i64) -> i64 { await task::checkpoint(); return n + 1; }

async fn other() -> i64 {
    async scope g {
        let h = g.spawn(add_one(40));
        qput(Entered { id: 1 });
        let p = qget<Proceed>();
        let value = await task::join(take h);
        assert(value == p.id);
        return value;
    }
}

thread_fn worker() { print(task::run(other())); }

async fn root() -> i64 {
    async scope g {
        let h = g.spawn(add_one(41));
        let id = thread_spawn(worker);
        let ready = qget<Entered>();
        assert(ready.id == 1);
        qput(Proceed { id: 41 });
        thread_wait(id);
        return await task::join(take h);
    }
}

fn main() { print(task::run(root())); }
