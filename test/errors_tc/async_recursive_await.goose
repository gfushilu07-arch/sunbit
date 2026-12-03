import task;

// error: a recursively driven coroutine needs an explicit completion type
async fn inferred(n: i64) {
    if n == 0 { return 1; }
    return await inferred(n - 1);
}

fn main() { print(task::run(inferred(3))); }
