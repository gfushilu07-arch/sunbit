// error: cannot assign to let x
// One returning case already initialized x. A second assignment after
// the call would initialize a let twice (§4.4, §8.2).
enum Choice { Skip, Set }
fn run(c: Choice) {
    let x: i64;
    fn choose(c: Choice.Skip) {}
    fn choose(c: Choice.Set) { x = 17; }
    choose(c);
    x = 23;
}
fn main() { run(Choice.Skip {}); }
