import task;
import time;

async fn pause(id: i64, delay: i64) -> i64 {
    defer print("drop ", id);
    print("start ", id);
    await time::sleep_ms(delay);
    print("wake ", id, " at ", time::now_ns());
    return id;
}

async fn ordering() -> i64 {
    async scope g {
        let a = g.spawn(pause(1, 10));
        let b = g.spawn(pause(2, 5));
        let c = g.spawn(pause(3, 5));
        let x = await task::join(take a);
        let y = await task::join(take b);
        let z = await task::join(take c);
        return x + y + z;
    }
}

fn limit(ms: i64) -> task::Instant { print("limit ", ms); return time::after_ms(ms); }

async fn expires(mode: i64) -> i64 {
    defer print("parent exited ", time::now_ns());
    async scope outer until limit(mode) {
        print("entered");
        async scope inner until time::after_ms(20) {
            inner.spawn(pause(9, 5));
        }
        print("after inner");
    }
    return 9;
}

async fn real_wait() -> i64 {
    let start = time::now_ns();
    await time::sleep_ms(2);
    if time::now_ns() - start >= 2000000 { return 1; }
    return 0;
}

async fn deadline_after_pause() -> task::Instant {
    await time::sleep_ms(2);
    return time::after_ms(3);
}

async fn computed() {
    async scope g until await deadline_after_pause() {
        print("computed at ", time::now_ns());
        await time::sleep_ms(3);
    }
}

async fn busy() {
    async scope g until time::after_ms(2) {
        loop { await task::checkpoint(); }
    }
}

async fn saturated() -> i64 {
    await time::sleep_ms(9223372036854775807);
    return time::now_ns();
}

fn main() {
    print(task::run_virtual(ordering()));
    print(task::run_virtual(expires(0)));
    print(task::run_virtual(expires(5)));
    print(task::run_virtual(expires(15)));
    print(task::run(real_wait()));
    print(task::run_virtual(computed()));
    print(task::run(busy()));
    print(task::run_virtual(saturated()));
}
