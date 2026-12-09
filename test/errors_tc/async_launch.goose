import file;
import task;

async fn answer() -> i64 { return 42; }

// error: launch requires an async operation without a return value
async fn ignored_result() { async scope g { g.launch(answer()); } }

// error: launch requires a cold async operation
async fn ordinary() { async scope g { g.launch(42); } }

// error: the task executor driver is private
fn private_driver() { task::release_on_finish(1); }

async fn nothing() {}

// error: resource r has no cleanup if launch fails
async fn unguarded(r: linear file::Reader) {
    async scope g {
        g.launch(nothing());
        file::close(take r);
    }
}
