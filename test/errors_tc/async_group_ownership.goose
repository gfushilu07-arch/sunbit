import task;
import file;

async fn item() -> i64 { await task::checkpoint(); return 42; }

// error: task groups and join handles are created by async scope and spawn
fn forged_join() { let h = task::Join<i64> { ticket: 1 }; }

// error: task groups and join handles are created by async scope and spawn
fn forged_group() { let g = task::Group { ticket: 1 }; }

// error: only an async scope can open or close its task group
fn open() { let g = task::open_group(); }

// error: the task executor driver is private
fn internals() { task::service<i64>(1, 0); }

// error: a task group can only be used as its operation's receiver
async fn inspect() { async scope g { print(g.ticket); } }

// error: task::join must be awaited within its task group
async fn delay_join() {
    async scope g { let h = g.spawn(item()); let op = task::join(take h); task::discard(take op); }
}

// error: resource h was already moved
async fn twice() {
    async scope g { let h = g.spawn(item()); await task::join(take h); await task::join(take h); }
}

// error: a task group must remain in its enclosing async scope
fn carry(g: task::Group) {}

// error: task wait tickets are created by the executor
async fn wait_ticket() { await task::Wait.Ticket { id: 12 }; }

// error: resource r has no cleanup if spawn fails
async fn close_after_admission(r: linear file::Reader) {
    async scope g {
        g.spawn(item());
        file::close(take r);
    }
}

// error: resource after_break leaves its scope without being consumed
async fn close_after_break(after_break: linear file::Reader) {
    loop {
        async scope g { g.cancel(); break; }
    }
    file::close(take after_break);
}

// error: resource after_continue leaves its scope without being consumed
async fn close_after_continue(after_continue: linear file::Reader) {
    for i in 2 { async scope g { g.cancel(); continue; } }
    file::close(take after_continue);
}

fn finish(r: linear file::Reader, n: i64) { file::close(take r); }
// error: evaluate this possibly nonlocal call before transferring the resource
async fn in_transit(r: linear file::Reader) {
    async scope g { finish(take r, { g.spawn(item()); 42 }); }
}

fn invoke<F>() { F(); }
// error: spawn must report admission failure in its enclosing async fn
async fn callback() { async scope g { invoke() { g.spawn(item()); } } }

fn main() {}
