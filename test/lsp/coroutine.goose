coro fn exchange(n: i64) yields i64 receives i64 -> i64 {
    let reply = yield n;
    return reply;
}

fn main() {
    var frame = exchange(2);
    print(coro::start(frame));
}

// lsp: hover 7:18 "coro fn exchange(n: i64) yields i64 receives i64 -> i64"
// lsp: definition 7:18 -> 1:9
// lsp: signature 7:26 "coro fn exchange(n: i64) yields i64 receives i64 -> i64" 0
