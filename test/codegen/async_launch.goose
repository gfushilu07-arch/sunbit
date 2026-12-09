import std;
import task;
import time;

var completed: i64 = 0;
var cleaned: i64 = 0;

async fn work() { completed += 1; }

async fn recycle() {
    async scope g {
        for i in 128 {
            g.launch(work());
            await task::checkpoint();
        }
    }
}

async fn waiting() {
    defer { cleaned += 1; }
    await time::sleep_ms(1000);
}

async fn nested() {
    async scope inner {
        inner.launch(waiting());
        await time::sleep_ms(1000);
    }
}

async fn leave_early() {
    async scope g {
        g.launch(nested());
        await time::sleep_ms(1);
        return;
    }
}

async fn fail_later() { await time::sleep_ms(1); task::fail(37); }
async fn failure() {
    async scope g {
        g.launch(waiting());
        g.launch(fail_later());
    }
}

fn main() {
    print(task::run_virtual(recycle(), 1));
    print(completed);
    print(task::run_virtual(leave_early()));
    print(cleaned);
    print(task::run_virtual(failure()));
    print(cleaned);
    let result, failures = task::run_report(failure());
    print(result, " / ", failures.len);
    for f in failures {
        print(f.sequence, " ", f.code, " ", ends_with(f.created.file, "async_launch.goose"),
              " ", ends_with(f.failed.file, "async_launch.goose"));
    }
}
