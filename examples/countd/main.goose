// Count a binary stream ending in a client half-close. The reply is a big-endian u32.
import io;
import net;
import os;
import task;
import time;

const max_in_flight: i64 = 4;
const limit:     i64 = 65536;
const too_large: u32 = 4294967295;

// Only the single service executor accesses these counters.
var accepted:   i64 = 0;
var successful: i64 = 0;
var log_accept = false;

async fn count(peer: linear net::Socket) -> bool {
    defer net::close(take peer);
    var total: i64 = 0;
    loop {
        match await net::read_some(peer) {
            Data part => {
                // Drain through EOF so the peer can finish sending and reliably read the rejection.
                if total <= limit { total += part.len; }
            },
            Eof => { break; },
            ReadError e => { return false; },
        }
    }
    let value = if total > limit { too_large } else { total as u32 };
    let reply: u8[4] = [(value >> 24) as! u8, (value >> 16) as! u8, (value >> 8) as! u8, value as! u8];
    var sent: i64 = 0;
    while sent < reply.len {
        match await net::write_some(peer, reply[sent..]) {
            Written n => { if n.count <= 0 { return false; } sent += n.count; },
            WriteError e => { return false; },
        }
    }
    let closed = await net::shutdown_write(peer);
    return closed >= 0 && total <= limit;
}

async fn bounded(peer: linear net::Socket, deadline: task::Instant) -> bool {
    async scope group {
        let job = group.spawn(count(take peer));
        let ready = await task::select(task::finished(job), time::ready_at(deadline));
        if ready == 0 { return await task::join(take job); }
        task::request_cancel(job);
    }
    return false;
}

async fn handle(peer: linear net::Socket, deadline: task::Instant) {
    let ok = await bounded(take peer, deadline);
    if ok { successful += 1; }
}

async fn serve(max_requests: i64) -> i64 {
    match await net::listen(net::loopback(0)) {
        Opened listener => {
            defer net::close(take listener);
            let address = net::local_addr(listener);
            if address.family != 4 || address.port == 0 { return -1; }
            print("READY ", address.port);
            if !flush_stdout_checked() { return -1; }
            async scope clients {
                while max_requests == 0 || accepted < max_requests {
                    await task::select(clients.below(max_in_flight));
                    match await net::accept(listener) {
                        Opened peer => {
                            let deadline = time::after_ms(3000);
                            accepted += 1;
                            if log_accept { write_stderr(str("ACCEPT ", accepted, "\n")); }
                            clients.launch(handle(take peer, deadline));
                        },
                        OpenError code => { return code; },
                    }
                }
            }
            return 0;
        },
        OpenError code => { return code; },
    }
}

async fn supervised(requests: i64) -> i64 {
    // Finite batch mode also runs without a console or process signal ownership.
    if requests != 0 { return await serve(requests); }
    let armed = io::enable_stop();
    if armed < 0 { write_stderr(str("countd: cannot enable stop notifications ", armed, "\n")); return armed; }
    async scope group {
        let stop = group.spawn(io::wait_stop());
        let service = group.spawn(serve(0));
        let winner = await task::select(task::finished(stop), task::finished(service));
        if winner == 0 {
            task::request_cancel(service);
            return await task::join(take stop);
        } else {
            task::request_cancel(stop);
            return await task::join(take service);
        }
    }
}

fn main() {
    let argv = args();
    var requests: i64 = 0;
    for i in argv.len {
        if i == 0 { continue; }
        if argv[i] == "--log-accept" && !log_accept { log_accept = true; continue; }
        let n, valid = parse_uint(argv[i]);
        if !valid || n == 0 || n > 2147483647 || requests != 0 {
            write_stderr("usage: countd [--log-accept] [positive-request-count]\n"); exit(2);
        }
        requests = n as i64;
    }
    match task::run(supervised(requests)) {
        Completed result => {
            if result.value < 0 { write_stderr(str("countd: service error ", result.value, "\n")); exit(1); }
            print("STOP ", accepted, " ", accepted - successful);
            if !flush_stdout_checked() { exit(1); }
        },
        Failed e => { write_stderr(str("countd: task failed ", e.code, "\n")); exit(1); },
        Cancelled => { write_stderr("countd: cancelled\n"); exit(1); },
    }
}
