fn finish() -> i64 { return 42 from make; }
struct Item { n: i64 = finish() }

fn make(mode: i64, n: i64) -> i64 {
    reusable[] var pool: Item[>..] = [Item { n: 12 }];
    if mode == 0 { pool.alloc_slice(n); return 7; }
    if mode == 1 { pool.realloc_slice(pool[..1], n); return 8; }
    if mode == 4 {
        let count = 1;
        let alias .= count;
        alias = 0;
        pool.alloc_slice(count);
        return 9;
    }
    if mode == 5 { pool.realloc_slice(pool.alloc_slice(0), 1); }
    else if mode == 6 { pool.realloc_slice(default<Item[:]>(), 1); }
    else if mode == 7 { pool.realloc_slice(pool[^1..], 2); }
    else if mode == 8 { pool.realloc_slice(pool[^1..^1], 1); }
    else if mode == 2 { pool.realloc_slice(pool[..1], 2); }
    else {
        const ONE: u8 = 1;
        const TWO = ONE + 1;
        pool.alloc_slice(TWO - 1);
    }
}

var calls = 0;
var answer = 17;
var saved: i64? = answer;
fn next() -> i64 { calls += 1; saved .= null; return calls; }
struct Counted { n: i64 = next() }

fn main() {
    assert(make(0, 0) == 7 && make(0, 1) == 42);
    assert(make(1, 0) == 8 && make(1, 1) == 8 && make(1, 2) == 42);
    assert(make(2, 0) == 42 && make(3, 0) == 42);
    assert(make(4, 0) == 9 && make(5, 0) == 42 && make(6, 0) == 42);
    assert(make(7, 0) == 42 && make(8, 0) == 42);

    reusable[] var pool: Counted[>..] = [Counted { n: 17 }];
    if saved {
        const MAX: u8 = 255;
        pool.alloc_slice(MAX + 1);
        pool.realloc_slice(pool[..1], 1);
        pool.realloc_slice(pool[^1..^0], 1);
        assert(saved + 1 == 18 && calls == 0);
    }
    var lengths = 0;
    fn length(n: i64) -> i64 { lengths += 1; return n; }
    let a = pool.realloc_slice(pool[..1], length(3));
    assert(lengths == 1 && calls == 2 && saved == null);
    assert(a[0].n == 17 && a[1].n == 1 && a[2].n == 2);
    let b = pool.realloc_slice(a, length(1));
    assert(lengths == 2 && calls == 2 && b[0].n == 17);
    let c = pool.alloc_slice(length(2));
    assert(lengths == 3 && calls == 4 && c[0].n == 3 && c[1].n == 4);
}
