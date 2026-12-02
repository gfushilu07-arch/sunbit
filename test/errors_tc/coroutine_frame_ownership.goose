coro fn values() yields i64 { defer print("cleanup"); yield 1; }

// error: an owned result must be consumed
fn discard() { values(); }

// error: resource c was already moved
fn after_close() { var c = values(); coro::close(take c); print(coro::resume(c)); }

// error: cannot overwrite a live resource
fn replace() { var c = values(); c = values(); coro::close(take c); }

// error: paths disagree about ownership of c
fn partial(flag: bool) { var c = values(); if flag { coro::close(take c); } }

fn borrowed<T>(c: T&) { print(coro::resume(c)); }
// error: an owning coroutine frame can only be borrowed by its driver
fn alias() { var c = values(); borrowed(c); coro::close(take c); }

fn wrong<T>(c: T) { coro::close(take c); }
// error: deferred ownership transfer requires the standard resource close operation
fn wrong_close() { var c = values(); defer wrong(take c); }

coro fn exchange() yields i64 receives i64 {
    defer print("closed");
    let reply = yield 1;
    print(reply);
}
fn consume<T>(c: T) -> i64 { coro::close(take c); return 1; }
// error: cannot move a frame while the same call drives it
fn overlap() {
    var c = exchange();
    print(coro::start(c));
    print(coro::resume(c, consume(take c)));
}

fn main() {}
