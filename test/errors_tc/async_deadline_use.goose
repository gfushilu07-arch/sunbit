import file;
import task;
import time;

// error: the deadline after until must have type task::Instant
async fn integer_deadline() { async scope g until 5 { print(2); } }

// error: reader r has no registered close at suspension
async fn unguarded(r: linear file::Reader) {
    async scope g until time::after_ms(0) { file::close(take r); }
}

// error: task wait tickets are created by the executor
async fn forged() { await task::Wait.Timer { at: 0 }; }

// error: the task executor driver is private
fn direct() { task::virtual_clock(); }

// error: expected a cold operation produced by async fn
fn fake() { task::run_virtual(123); }
