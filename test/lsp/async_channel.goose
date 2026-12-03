import task;
import channel;
import file;
async fn endpoints() {
    let tx, rx = channel::bounded<i64>(1);
    channel::close(take tx);
    channel::close(take rx);
}
fn main() { print(task::run(endpoints())); }

// lsp: hover 6:25 "tx: own channel::Sender<i64>"
// lsp: definition 6:25 -> 5:9

// lsp: hover 7:25 "rx: own channel::Receiver<i64>"
// lsp: definition 7:25 -> 5:13

async fn owned(rx: own channel::Receiver<own file::Reader>) {
    defer channel::close(take rx);
    let result = await channel::recv(rx);
    match take result {
        Item input => { file::close(take input); },
        Closed => {},
    }
}

// lsp: hover 21:42 "input: own file::Reader"
// lsp: definition 21:42 -> 21:14
