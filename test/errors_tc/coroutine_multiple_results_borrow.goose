import task;
fn parts(input: const u8[:]) -> i64, const u8[:] { return input.len, input; }
// error: cannot suspend while view is in scope
async fn wrong() -> i64 {
    let bytes: u8[2] = [3, 4];
    let size, view = parts(bytes);
    await task::checkpoint();
    return size + view[0];
}
fn main() { print(task::run(wrong())); }
