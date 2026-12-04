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
struct Container { items: i64[2] }
var box = Container { items: [11, 22] };
var grid: i64[2][2] = [[13, 14], [17, 18]];
fn row() -> i64 { print("row"); return 1; }
async fn mutate() -> i64 { await task::checkpoint(); box.items[0] = 90; grid[1][0] = 91; return 0; }
async fn paths() {
    print(view(box.items, await mutate()));
    grid[1][0] = 17;
    print(view(grid[row()], await mutate()));
}
fn main() { print(task::run(read())); print(task::run(paths())); }
