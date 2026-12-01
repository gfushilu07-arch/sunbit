// runtime-debug: a known negative length terminates before the field default or a normal return.
fn initialize() -> i64 { print("default"); return 7; }
struct Item { n: i64 = initialize() }
fn allocate() -> i64 {
    reusable[] var pool: Item[>..] = [];
    pool.alloc_slice(-1);
}
fn main() { print(allocate()); }
