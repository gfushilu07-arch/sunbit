import task;

async fn child() { print("child entered"); }
async fn parent() {
    await task::checkpoint();
    print("parent");
    print(task::run(child()));
}

fn main() { print(task::run(parent())); }
