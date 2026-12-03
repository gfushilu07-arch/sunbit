import std;
import task;
import channel;
import time;

async fn leaf() -> i64 {
    await task::checkpoint();
    task::fail(41);
    return 0;
}

async fn middle() -> i64 { return await leaf(); }
async fn top() -> i64 { return await middle(); }

async fn watch(ticket: task::Ready) {
    let index = await task::select(ticket);
    print("unexpected observation ", index);
}

async fn expire(reverse: bool) {
    async scope g {
        {
            let a, ra = channel::bounded<i64>(1);
            defer channel::close(take a);
            defer channel::close(take ra);
            let b, rb = channel::bounded<i64>(1);
            defer channel::close(take b);
            defer channel::close(take rb);
            let wa = channel::readable(ra);
            let wb = channel::readable(rb);
            // Both retire in one turn. Swap their observers so the
            // completion order reverses while creation order stays fixed.
            let first = if reverse { wb } else { wa };
            let second = if reverse { wa } else { wb };
            g.spawn(watch(first));
            g.spawn(watch(second));
            await time::sleep_ms(1);
        }
    }
}

async fn limited() {
    async scope g { g.spawn(leaf()); }
}

async fn timed() {
    async scope g until time::after_ms(1) { await time::sleep_ms(9); }
}

fn show<T>(outcome: T, failures: const task::Failure[>..]&) {
    print(outcome, " / ", failures.len);
    for f in failures {
        print(f.sequence, " ", f.code, " ", ends_with(f.created.file, "async_failure_report.goose"),
              " ", f.created.line, " wait ", f.suspended.line, " ", ends_with(f.failed.file, "async_failure_report.goose"), " ", f.failed.line);
    }
}

fn main() {
    let result, failures = task::run_report(top());
    for i in 2 {
        let both, records = task::run_report(expire(i != 0));
        show(both, records);
    }
    show(result, failures);
    let rejected, one = task::run_report(limited(), 0);
    show(rejected, one);
    let cancelled, none = task::run_report(timed(), 8, true);
    show(cancelled, none);
    let reused, later = task::run_report(recycle());
    show(reused, later);
}

async fn answer() -> i64 { return 42; }

async fn recycle() {
    async scope g {
        let h = g.spawn(answer());
        let n = await task::join(take h);
        print("joined ", n);
        g.spawn(leaf());
    }
}
