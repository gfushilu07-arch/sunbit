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
