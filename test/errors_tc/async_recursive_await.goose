import task;

// error: recursive await requires an indirect task frame
async fn recurse(n: i64) -> i64 {
    if n == 0 { return n; }
    return await recurse(n - 1);
}

fn main() { print(task::run(recurse(3))); }

// error: recursive task storage requires an indirect task frame
async fn store() { let op = store(); task::discard(take op); }
