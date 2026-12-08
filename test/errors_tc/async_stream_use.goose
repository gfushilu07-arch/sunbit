import task;
import stream;
import file;

async coro fn values() yields i64 -> i64 { yield 1; return 2; }
async fn plain() -> i64 { return 1; }

// error: a stream handle is created by g.stream
fn forge() { let s = task::Stream<i64, i64> { ticket: 1 }; }

// error: register an async producer with g.stream before reading it
fn root() { task::run(values()); }

// error: register an async producer with g.stream before reading it
async fn direct() { await values(); }

// error: spawn requires a cold async operation
async fn schedule() { async scope g { g.spawn(values()); } }

// error: stream requires a cold async producer
async fn ordinary() { async scope g { g.stream(plain()); } }

// error: stream::next and stream::close must be awaited by the consumer
async fn late() {
    async scope g { let s = g.stream(values()); let n = stream::next(s); task::discard(take n); }
}

// error: a stream handle cannot escape its task group
async fn escape() { async scope g { let s = g.stream(values()); return take s; } }

// error: resource s was already moved
async fn twice() {
    async scope g { let s = g.stream(values()); await stream::close(take s); await stream::next(s); }
}

// error: resource r has no cleanup if stream fails
async fn admission(r: linear file::Reader) {
    async scope g { g.stream(values()); file::close(take r); }
}

// error: task wait tickets are created by the executor
async fn raw() { await task::Wait.StreamItem { id: 12 }; }
