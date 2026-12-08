import task;
import channel;
import file;
async fn endpoints() {
    let tx, rx = channel::bounded<i64>(1);
    channel::close(take tx);
    channel::close(take rx);
}
fn main() { print(task::run(endpoints())); }

// lsp: hover 6:25 "tx: linear channel::Sender<i64>"
// lsp: definition 6:25 -> 5:9

// lsp: hover 7:25 "rx: linear channel::Receiver<i64>"
// lsp: definition 7:25 -> 5:13

async fn owned(rx: linear channel::Receiver<linear file::Reader>) {
    defer channel::close(take rx);
    let result = await channel::recv(rx);
    match take result {
        Item input => { file::close(take input); },
        Closed => {},
    }
}

// lsp: hover 21:42 "input: linear file::Reader"
// lsp: definition 21:42 -> 21:14
