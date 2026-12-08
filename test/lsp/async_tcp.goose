import net;
import task;
async fn listen() {
    match await net::listen(net::loopback(0)) {
        Opened listener => { net::close(take listener); },
        OpenError code => { task::fail(code); },
    }
}
fn main() { print(task::run(listen())); }

// lsp: hover 5:46 "listener: linear net::Listener"
// lsp: definition 5:46 -> 5:16
