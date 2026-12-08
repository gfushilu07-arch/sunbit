import net;
import task;

async fn writer(peer: linear net::Socket) {
    defer net::close(take peer);
    defer print("closed");
    match await net::write_some(peer, "abcd") {
        Written n => { print("written ", n.count); },
        WriteError e => { print("failure ", e.code, " ", e.progress); },
    }
    await task::checkpoint();
    print("unexpected continuation");
}

async fn attempt(early: bool) -> i64 {
    match await net::connect(net::loopback(0)) {
        Opened peer => {
            async scope g {
                let child = g.spawn(writer(take peer));
                await task::checkpoint();
                if early { return 7; }
                task::request_cancel(child);
                await task::join(take child);
            }
        },
        OpenError e => { task::fail(e); },
    }
    return 0;
}

fn main() {
    print(task::run(attempt(false)));
    print(task::run(attempt(true)));
}
