import net;
import task;
import time;

async fn waiting(listener: linear net::Listener) -> i64 {
    defer net::close(take listener);
    async scope g until time::after_ms(3) {
        match await net::accept(listener) {
            Opened peer => { net::close(take peer); return 1; },
            OpenError code => { return code; },
        }
    }
    return 2;
}

async fn deadline() -> i64 {
    match await net::listen(net::loopback(0)) {
        Opened listener => { return await waiting(take listener); },
        OpenError code => { task::fail(code); },
    }
    return 0;
}

async fn invalid() -> bool {
    match await net::listen(net::loopback(0), 0) {
        Opened listener => { net::close(take listener); return false; },
        OpenError code => { return code < 0; },
    }
}

fn main() {
    print(task::run_virtual(deadline()));
    print(task::run(deadline()));
    print(task::run(invalid()));
}
