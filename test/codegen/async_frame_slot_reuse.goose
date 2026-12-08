import task;
import time;

enum Packet { Data { words: i64[64] }, Empty }
async fn packet(n: i64, delay: i64) -> Packet {
    defer print("child close ", n);
    await time::sleep_ms(delay);
    var words: i64[64] = [0; 64];
    words[63] = n;
    return Packet.Data { words: words };
}

async fn nested(delay: i64) -> i64 {
    match await packet(11, 1) {
        Data first => {
            defer print("outer close ", first.words[63]);
            match await packet(22, delay) {
                Data second => {
                    defer print("inner close ", second.words[63]);
                    await task::checkpoint();
                    return first.words[63] + second.words[63];
                },
                Empty => { return -1; },
            }
        },
        Empty => { return -1; },
    }
}
fn word(p: Packet) -> i64 { return match p { Data d => d.words[63], Empty => -1 }; }
fn both(left: Packet, right: Packet) -> i64 { return word(left) * 100 + word(right); }
async fn operands() -> i64 { return both(await packet(3, 1), await packet(4, 1)); }
async fn cancel() { async scope g until time::after_ms(5) { await nested(20); } }
fn main() {
    print(task::run_virtual(nested(1)));
    print(task::run_virtual(cancel()));
    print(task::run_virtual(operands()));
}
