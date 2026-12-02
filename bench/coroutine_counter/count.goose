coro fn count_to(n: i64) yields i64 -> i64 {
    var i = 0;
    while i < n { yield i; i += 1; }
    return i;
}

export fn checksum(n: i64) -> i64 {
    var c = count_to(n);
    var sum = 0;
    loop {
        match coro::resume(c) {
            Yield y => { sum += y.value; },
            Done d => { return sum + d.value; },
        }
    }
}

fn main() {}
