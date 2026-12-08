// Send two fragments, half-close, and read the response over a loopback TCP connection.
import net;
import task;

async fn respond(peer: linear net::Socket) -> i64 {
    defer net::close(take peer);
    var count: i64 = 0;
    loop {
        match await net::read_some(peer, 2) {
            Data part => {
                for i in part.len {
                    if part.bytes[i] != 97 + count { task::fail(-10); }
                    count += 1;
                }
            },
            Eof => { break; },
            ReadError e => { task::fail(e.code); },
        }
    }
    match await net::write_some(peer, "!") {
        Written n => { if n.count != 1 { task::fail(-11); } },
        WriteError e => { task::fail(e.code); },
    }
    let shutdown = await net::shutdown_write(peer);
    if shutdown < 0 { task::fail(shutdown); }
    return count;
}

async fn serve(listener: linear net::Listener) -> i64 {
    defer net::close(take listener);
    match await net::accept(listener) {
        Opened peer => { return await respond(take peer); },
        OpenError code => { task::fail(code); },
    }
    return 0;
}

async fn exchange(peer: linear net::Socket) -> i64 {
    defer net::close(take peer);
    let payload = "abcdef";
    var at: i64 = 0;
    while at < payload.len {
        let end = if at < 3 { 3 } else { 6 };
        match await net::write_some(peer, payload[at..end]) {
            Written n => { if n.count <= 0 { task::fail(-12); } at += n.count; },
            WriteError e => { task::fail(e.code); },
        }
    }
    let shutdown = await net::shutdown_write(peer);
    if shutdown < 0 { task::fail(shutdown); }
    var got: i64 = 0;
    loop {
        match await net::read_some(peer) {
            Data part => {
                if got != 0 || part.len != 1 || part.bytes[0] != 33 { task::fail(-13); }
                got += 1;
            },
            Eof => { return got; },
            ReadError e => { task::fail(e.code); },
        }
    }
}

async fn client(addr: net::Address) -> i64 {
    match await net::connect(addr) {
        Opened peer => { return await exchange(take peer); },
        OpenError code => { task::fail(code); },
    }
    return 0;
}

async fn loopback() -> i64 {
    match await net::listen(net::loopback(0)) {
        Opened listener => {
            let addr = net::local_addr(listener);
            async scope g {
                let server = g.spawn(serve(take listener));
                let reply = await client(addr);
                let n = await task::join(take server);
                print("received ", n, " bytes; reply ", reply);
                return n;
            }
        },
        OpenError code => { task::fail(code); },
    }
    return 0;
}

fn main() {
    match task::run(loopback(), 1, 0, 2) {
        Completed n => { if n.value != 6 { exit(1); } },
        Failed e => { print("TCP error ", e.code); exit(1); },
        Cancelled => { exit(1); },
    }
}
