import task;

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

fn main() {}
