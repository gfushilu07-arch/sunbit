import file;
import task;

struct Readers { first: linear file::Reader, second: linear file::Reader }

async fn still_packed(first: linear file::Reader, second: linear file::Reader) {
    let pair = Readers { first: take first, second: take second };
    // error: unpack resource bundle pair and register each close before suspension
    await task::checkpoint();
}

async fn unprotected(first: linear file::Reader, second: linear file::Reader) {
    let pair = Readers { first: take first, second: take second };
    let l, r = take pair;
    defer file::close(take l);
    // error: reader r has no registered close at suspension
    await task::checkpoint();
    file::close(take r);
}
