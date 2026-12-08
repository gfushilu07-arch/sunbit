import file;
import os;
import stream;
import task;
import time;

async coro fn producer(r: linear file::Reader) yields i64 {
    defer file::close(take r);
    defer print("stream released at ", time::now_ns());
    await time::sleep_ms(10);
    yield 1;
}

async fn timed(r: linear file::Reader) {
    async scope g {
        let s = g.stream(producer(take r));
        async scope child until time::after_ms(5) {
            let value = await stream::next(s);
            print("unexpected item ", value);
        }
    }
}

async fn immediate(r: linear file::Reader) {
    defer file::close(take r);
    async scope g until time::after_ms(-1) { print("unexpected entry"); }
}

async fn once(id: i64, delay: i64) {
    defer print("released ", id);
    await time::sleep_ms(delay);
    print("woke ", id);
}

async fn recycled() -> i64 {
    async scope first {
        let h = first.spawn(once(1, 100));
        await task::checkpoint();
        task::request_cancel(h);
    }
    async scope next {
        next.spawn(once(2, 200));
    }
    return time::now_ns();
}

async fn later() {
    async scope outer until time::after_ms(500) {
        async scope inner until time::after_ms(1) {
            await time::sleep_ms(900);
        }
    }
}

fn main() {
    var path: u8[>..] = "gs_async_deadline_reader_";
    format_uint(path, random_seed());
    print(write_file(path, "A"));
    for i in 2 {
        match file::open_reader(path) {
            Opened r => {
                if i == 0 { print(task::run_virtual(timed(take r))); }
                else { print(task::run_virtual(immediate(take r))); }
            },
            OpenError e => print(e),
        }
    }
    print(delete_file(path));
    print(task::run_virtual(recycled(), 1));
    print(task::run_virtual(later()));
}
