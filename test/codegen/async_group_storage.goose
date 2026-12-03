import task;

// Cross the native-value threshold for both the suspended frame and result.
struct Large { values: i64[600] = [0; 600] }

async fn make(n: i64) -> Large {
    var v = Large { .. };
    v.values[0] = n;
    v.values[599] = n + 1;
    defer print("drop ", n);
    for i in 4 { await task::checkpoint(); }
    return v;
}

async fn branch(n: i64) -> i64 {
    defer print("branch ", n);
    async scope g {
        let h = g.spawn(make(n));
        let result = await task::join(take h);
        return result.values[0] + result.values[599];
    }
}

async fn tree(stop: bool) -> i64 {
    async scope g {
        let child = g.spawn(branch(20));
        let other = g.spawn(make(1));
        await task::checkpoint();
        await task::checkpoint();
        if stop { return 9; }
        let a = await task::join(take child);
        let b = await task::join(take other);
        return a + b.values[0];
    }
}

async fn reuse() -> i64 {
    async scope g {
        var sum: i64 = 0;
        for i in 3 {
            let h = g.spawn(make(i));
            let result = await task::join(take h);
            sum += result.values[599];
        }
        return sum;
    }
}

fn main() {
    print(task::run(tree(false)));
    print(task::run(tree(true)));
    print(task::run(reuse(), 1));
}
