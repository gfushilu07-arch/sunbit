import task;
var trace: i64 = 0;
async fn num(n: i64) -> i64 { await task::checkpoint(); trace = 10 * trace + n; return n; }
async fn choose() -> i64 {
    var i: i64 = 0;
    while await num(i) < 2 { i += 1; }
    for k in (await num(1))..(await num(3)) {
        i += k;
    }
    let x = await num(await num(2)) + await num(4);
    let y = match await num(2) + 3 { 5 => { defer print("branch closed"); await num(3) }, _ => return 75 };
    return x + i + y;
}
async fn rec(n: i64) -> i64 {
    if n == 0 { return 0; }
    return n + await rec(n - 1);
}
async fn blocks() -> i64 {
    var count = 0;
    let result = loop {
        defer print("iteration cleanup");
        count += 1;
        let x = block {
            defer print("block cleanup");
            if count == 1 { await task::checkpoint(); continue; }
            break 5 + await num(1);
        };
        break await num(x);
    };
    return result;
}
fn main() {
    print(task::run(choose()));
    print(trace);
    print(task::run(rec(15)));
    print(task::run(blocks()));
}
