import net;
import task;

async fn queue_peer(addr: net::Address) -> bool {
    match await net::connect(addr) {
        Opened peer => {
            defer net::close(take peer);
            match await net::write_some(peer, "") {
                Written n => { if n.count != 0 { return false; } },
                WriteError => { return false; },
            }
            var big: u8[4097] = [0; 4097];
            match await net::write_some(peer, big) {
                WriteError err => {
                    match err.progress {
                        Known n => { return n.count == 0 && err.code < 0; },
                        Unknown => { return false; },
                    }
                },
                Written => { return false; },
            }
        },
        OpenError code => { return false; },
    }
}

async fn burst() -> i64 {
    match await net::listen(net::loopback(0), 16) {
        Opened listener => {
            defer net::close(take listener);
            let addr = net::local_addr(listener);
            for i in 8 {
                let ok = await queue_peer(addr);
                if !ok { return -1; }
            }
            var eof: i64 = 0;
            for i in 8 {
                match await net::accept(listener) {
                    Opened peer => {
                        defer net::close(take peer);
                        match await net::read_some(peer) {
                            Eof => { eof += 1; },
                            _ => { return -2; },
                        }
                    },
                    OpenError code => { return -3; },
                }
            }
            return eof;
        },
        OpenError code => { return code; },
    }
}
fn main() { print(task::run(burst())); }
