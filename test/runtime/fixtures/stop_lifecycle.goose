// A parent process exchanges lines with this program and delivers real OS notifications.
import io;
import os;
import task;

fn barrier() {
    var text: u8[>..] = [];
    assert(read_line(text));
}
fn mark(text: const u8[:]) { print(text); assert(flush_stdout_checked()); }

var entered = false;
async fn first_wait() -> i64 {
    entered = true;
    return await io::wait_stop();
}

async fn watch() -> i64 {
    let missing = await io::wait_stop();
    assert(missing < 0);
    let mask = io::enable_stop();
    assert(mask > 0 && io::enable_stop() == mask);
    // The first unfinished wait owns the slot, cancelling it makes the slot reusable.
    async scope group {
        let pending = group.spawn(first_wait());
        while !entered { await task::checkpoint(); }
        let busy = await io::wait_stop();
        assert(busy < 0);
        task::request_cancel(pending);
    }
    print("ARMED ", mask); assert(flush_stdout_checked());
    let first = await io::wait_stop();
    assert(first == 0);
    mark("FIRST"); barrier();
    let again = await io::wait_stop();
    assert(again == 0);
    mark("LATCHED"); barrier();
    return 1;
}

async fn unarmed() -> bool {
    let status = await io::wait_stop();
    return status < 0;
}

async fn virtual_stop() -> bool { return io::enable_stop() < 0; }

fn main() {
    assert(io::enable_stop() < 0);
    match task::run_virtual(virtual_stop()) { Completed r => { assert(r.value); }, _ => { exit(1); }, }
    match task::run(watch()) { Completed r => { assert(r.value == 1); }, _ => { exit(1); }, }
    match task::run(unarmed()) { Completed r => { assert(r.value); }, _ => { exit(1); }, }
    mark("RELEASED"); barrier();
}
