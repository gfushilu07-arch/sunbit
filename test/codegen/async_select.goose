import task;
import time;

async fn slow() -> i64 {
    await time::sleep_ms(7);
    return 42;
}
async fn choose() -> i64 {
    async scope g {
        let h = g.spawn(slow());
        let early = await task::select(task::finished(h), time::ready_at(time::after_ms(5)));
        print(early, " at ", time::now_ns());
        let later = await task::select(task::finished(h), time::ready_at(time::after_ms(20)));
        print(later, " at ", time::now_ns());
        return await task::join(take h);
    }
}
async fn rotate() {
    let now = time::after_ms(0);
    for i in 7 {
        let chosen = await task::select(time::ready_at(now), time::ready_at(now), time::ready_at(now));
        print(chosen);
    }
}

async fn cancel_wait() {
    async scope g until time::after_ms(1) {
        let winner = await task::select(time::ready_at(time::after_ms(10)), time::ready_at(time::after_ms(20)));
        print("unexpected ", winner);
    }
}

fn main() {
    print(task::run_virtual(choose()));
    print(task::run_virtual(rotate()));
    print(task::run_virtual(cancel_wait()));
}
