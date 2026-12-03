import task;

async fn item() -> i64 { await task::checkpoint(); return 1; }
coro fn manual() yields i64 { yield 1; }

// error: expected a cold operation produced by async fn
fn wrong_run() { print(task::run(manual())); }

// error: expected a cold operation produced by async fn
fn wrong_discard() { task::discard(42); }

// error: the task executor driver is private
fn poll() { var op = item(); print(task::poll(op)); task::discard(take op); }

// error: the task executor driver is private
fn dispose() { let op = item(); task::dispose(take op); }

// error: resource op was already moved
fn twice() { let op = item(); print(task::run(take op)); task::discard(take op); }

// error: an owned result must be consumed
fn forget() { item(); }

// error: await expects a cold async operation or a task wait
async fn bad_wait() { await 9; }

// error: task::fail must exit its enclosing async fn directly
fn fail_sync() { task::fail(1); }

// error: task::fail must exit its enclosing async fn directly
async fn fail_cleanup() { defer task::fail(1); await task::checkpoint(); }

// error: the task executor driver is private
extern fn unlock() = "gs_task_leave";

// error: expected a cold operation produced by async fn
fn wrong_report() { let out, records = task::run_report(manual()); }

// error: the task executor driver is private
fn forge_report() { task::observe_error(41); }

fn main() {}
