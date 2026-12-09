import task;
import time;

async fn pause(ms: i64) { await time::sleep_ms(ms); }
async fn answer() -> i64 { return 42; }
async fn observe(t: task::Ready) -> i64 { return await task::select(t); }

async fn bounds() {
    async scope g {
        let slot = g.below(2);
        print(await task::select(slot), " at ", time::now_ns());
        g.launch(pause(10));
        g.launch(pause(2));
        let winner = await task::select(slot, time::ready_at(time::after_ms(5)));
        print(winner, " at ", time::now_ns());
        let h = g.spawn(answer());
        await task::select(g.below(2));
        print(await task::join(take h));
    }
}

async fn foreign() {
    async scope g {
        let child = g.spawn(observe(g.below(1)));
        print(await task::join(take child));
    }
}

async fn previous() -> task::Ready {
    async scope g { return g.below(1); }
}
async fn stale() {
    let old = await previous();
    await task::select(old);
}
async fn zero() {
    async scope g { await task::select(g.below(0)); }
}

fn main() {
    print(task::run_virtual(bounds()));
    print(task::run_virtual(foreign()));
    print(task::run_virtual(stale()));
    print(task::run_virtual(zero()));
}
