import task;

async fn value(n: i64) -> i64 {
    await task::checkpoint();
    return n;
}
fn main() {
    let work = value(2);
    print(task::run(take work));
}

// lsp: hover 8:16 "async fn value(n: i64) -> i64"
// lsp: definition 8:16 -> 3:10
// lsp: signature 8:22 "async fn value(n: i64) -> i64" 0

async fn grouped() -> i64 {
    async scope jobs {
        let h = jobs.spawn(value(2));
        return await task::join(take h);
    }
}

// lsp: definition 18:18 -> 17:17
// lsp: hover 18:18 "jobs: task::Group"
// lsp: rename 17:17 team -> 2

async coro fn pieces(n: i64) yields i64 -> i64 { yield n; return n; }
fn producer() { task::discard(pieces(3)); }

// lsp: hover 28:32 "async coro fn pieces(n: i64) yields i64 -> i64"
// lsp: definition 28:32 -> 27:15
