// The next iteration reloads a live sequence. Breaking or returning exits
// without reloading it. A count, an index and a constructed slice run once.
fn first() -> i64 {
    var row = [7, 8];
    var seq: i64[2]? = row;
    if seq {
        for n in seq { seq .= null; return n; }
    }
    return 0;
}

fn exiting_index() -> i64 {
    var rows = [[3, 4]];
    var seq: i64[2][1]? = rows;
    fn stop() -> i64 { seq .= null; return 7 from exiting_index; }
    if seq { for n in seq[stop()] { return n; } }
    return 0;
}

fn first_after_index() -> i64 {
    var rows = [[7, 9]];
    var seq: i64[2][1]? = rows;
    fn index() -> i64 { seq .= null; return 0; }
    if seq { for n in seq[index()] { return n; } }
    return 0;
}

fn guarded(stop: bool) -> i64 {
    var row = [1, 2];
    var replacement = [4, 9];
    var next: i64[2]? = replacement;
    if stop { next .= null; }
    var seq: i64[2]? = row;
    var total = 0;
    if seq {
        for n in seq {
            total += n;
            seq .= next;
            if !seq { break; }
            continue;
        }
    }
    return total;
}

fn main() {
    var other = [4, 9];
    assert(first() == 7 && exiting_index() == 7 && first_after_index() == 7);
    assert(guarded(true) == 1 && guarded(false) == 10);

    var seq: i64[2]? = other;
    var total = 0;
    if seq {
        for n in seq[..] { total += n; seq .= null; }
    }
    assert(total == 13 && seq == null);

    var zero = 0;
    var index: i64? = zero;
    var rows = [[4, 9]];
    if index {
        for n in rows[index] { total += n; index .= null; }
    }
    var limit = 3;
    var count: i64? = limit;
    if count {
        for i in count { total += i; count .= null; }
    }
    assert(total == 29 && index == null && count == null);
}
