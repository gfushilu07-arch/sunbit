import task;

async fn leaf(n: i64) -> i64 {
    print("leaf ", n);
    defer print("leaf done");
    await task::checkpoint();
    await task::checkpoint();
    return n + 1;
}
async fn empty() { await task::checkpoint(); print("empty"); }
async fn middle(n: i64) -> i64 {
    defer print("middle done");
    return await leaf(n);
}
async fn top(n: i64) -> i64 {
    defer print("top done");
    await empty();
    let a = await middle(n);
    let b = leaf(a);
    return await take b;
}
fn main() { print(task::run(top(40))); }
