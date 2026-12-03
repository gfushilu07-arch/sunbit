import task;
import time;

async fn job() -> i64 { return 8; }

async fn stale() {
    async scope group {
        let h = group.spawn(job());
        let earlier = task::finished(h);
        let result = await task::join(take h);
        print("claimed ", result);
        group.spawn(job());
        let choice = await task::select(time::ready_at(time::after_ms(0)), earlier);
        print("unexpected ", choice);
    }
}

async fn single() -> i64 {
    let one = await task::select(time::ready_at(time::after_ms(1)));
    let choices = [time::ready_at(time::after_ms(3)), time::ready_at(time::after_ms(2))];
    let two = await task::select(choices);
    print("selected at ", time::now_ns());
    return one + two;
}

async fn make_ticket() -> task::Ready { return time::ready_at(time::after_ms(0)); }
async fn late(t: task::Ready) -> i64 { return await task::select(t); }

fn main() {
    print(task::select(20, 22));
    print(task::run_virtual(stale(), 1));
    print(task::run_virtual(single()));
    match task::run_virtual(make_ticket()) {
        Completed ticket => print(task::run_virtual(late(ticket.value))),
        _ => print("unexpected ticket failure"),
    }
}

// An extension overload can coexist with the standard variadic spelling.
fn task::select(first: i64, second: i64) -> i64 { return first + second; }
