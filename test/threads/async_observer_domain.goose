import task;

struct Observation { key: task::Ready }

async fn value() -> i64 { return 42; }

async fn receiving() -> i64 {
    async scope group {
        group.spawn(value());
        let message = qget<Observation>();
        return await task::select(message.key);
    }
}

thread_fn worker() { print(task::run(receiving())); }

async fn sending() -> i64 {
    async scope group {
        let h = group.spawn(value());
        let id = thread_spawn(worker);
        qput(Observation { key: task::finished(h) });
        thread_wait(id);
        return await task::join(take h);
    }
}

fn main() { print(task::run(sending())); }
