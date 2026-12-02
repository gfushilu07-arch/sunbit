coro fn size(text: const u8[:]) yields i64 { yield text.len; }

// error: coroutine slice argument text must refer to read-only static data
fn local() {
    var good = size("literal");
    print(coro::resume(good));
    var bytes: u8[3] = "bad";
    var bad = size(bytes[..]);
    print(coro::resume(bad));
}

// error: cannot suspend while view is in scope
coro fn mixed(flag: bool) yields i64 {
    var bytes: u8[3] = "bad";
    let view: const u8[:] = if flag { "ok" } else { bytes[..] };
    yield view.len;
}

fn main() {}
