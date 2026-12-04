import task;
var a: i64[2] = [10, 20];
async fn change() -> i64 { await task::checkpoint(); a[0] = 99; return 0; }
async fn change_pair() -> i64[2] { await task::checkpoint(); a[0] = 99; return [1, 2]; }
fn view(x: const i64[:], n: i64) -> i64 { return x[n]; }
fn value(x: i64[2], n: i64) -> i64 { return x[n]; }
fn ref(x: i64&, n: i64) -> i64 { x += 1; return x; }
async fn read() -> i64 {
    print(view(a, await change()));
    a[0] = 10;
    print(value(a, await change()));
    a[0] = 10;
    print(a[await change()]);
    a[0] = 10;
    print(&a[0], ":", await change());
    a[0] = 10;
    print(a + await change_pair());
    return ref(a[0], await change());
}
fn main() { print(task::run(read())); }
