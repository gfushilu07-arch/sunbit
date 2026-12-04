import task;
import time;

enum Packet { Data { value: i64 }, Empty }
async fn packet(n: i64) -> Packet {
    await task::checkpoint();
    return Packet.Data { value: n };
}
async fn read() -> i64 {
    let answer = match await packet(41) {
        Data p => { defer print("local ", p.value); p.value + 1 },
        Empty => 0,
    };
    await task::checkpoint();
    return answer;
}
async fn delayed() {
    match await packet(7) {
        Data p => {
            defer print("cleanup ", p.value);
            await time::sleep_ms(20);
            print("finished");
        },
        Empty => {},
    }
}
async fn cancel() { async scope g until time::after_ms(1) { await delayed(); } }
fn main() { print(task::run(read())); print(task::run_virtual(cancel())); }
