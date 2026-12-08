import task;
import time;

struct Label { value: i64 }
var calls: i64 = 0;
fn format(out: u8[>..]&, label: Label) {
    calls += 1;
    print("render ", calls, " at ", out.len);
    out.format(label.value);
}
fn suffix() -> i64 { print("suffix"); return 7; }
fn sync_child() -> i64 {
    defer print("child cleanup");
    print("child sees ", calls);
    return 9;
}
async fn child() -> i64 {
    defer print("child cleanup");
    print("child sees ", calls);
    await time::sleep_ms(10);
    return 9;
}

async fn split() {
    defer print("parent cleanup");
    // The decimal representation of any i64 fits in twenty bytes.
    let prefix: u8[..20] = str(Label { value: 4 });
    let n = await child();
    print(prefix, n, suffix());
}
var buffer: u8[>..] = "base:";
async fn append_split() {
    buffer.format(Label { value: 4 });
    let n = await child();
    buffer.format(n, suffix());
}
async fn cancel(append: bool) {
    async scope g until time::after_ms(1) {
        if append { await append_split(); } else { await split(); }
    }
}
async fn last() { print(await child(), Label { value: 4 }); }
fn main() {
    print(Label { value: 4 }, sync_child(), suffix());
    calls = 0;
    print(task::run_virtual(split()));
    calls = 0;
    print(task::run_virtual(cancel(false)));
    print("calls ", calls);
    calls = 0;
    print(task::run_virtual(last()));
    calls = 0;
    print(task::run_virtual(cancel(true)));
    print("buffer ", buffer, " calls ", calls);
}
