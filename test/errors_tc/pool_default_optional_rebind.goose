// error: operator + cannot be applied to i64? and i64
// A dynamic allocation may run the field default and clear the narrowed global.
var cell = 17;
var saved: i64? = cell;
fn clear() -> i64 { saved .= null; return 1; }
struct Item { n: i64 = clear() }

fn read(n: i64) -> i64 {
    reusable[] var pool: Item[>..] = [];
    if saved {
        pool.alloc_slice(n);
        return saved + 1;
    }
    return 0;
}

fn main() { print(read(1)); }
