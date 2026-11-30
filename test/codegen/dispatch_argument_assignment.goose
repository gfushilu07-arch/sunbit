// Exactly one case runs and initializes y; the argument that initializes x runs once (§8.2).
enum Choice { A, B }
fn test_assignment(c: Choice, want: i64) {
    let x: i64;
    let y: i64;
    fn handle(c: Choice.A, n: i64) { y = n + 1; }
    fn handle(c: Choice.B, n: i64) { y = n + 2; }
    handle(block { x = 41; c }, x);
    assert(x == 41 && y == want);
}

fn identity(n: i64) -> i64 { n }
fn ordered(c: Choice) -> i64 {
    let first: i64;
    let last: i64;
    var evaluations = 0;
    fn step(n: i64, c: Choice.A, m: i64) -> i64 { n + m }
    fn step(n: i64, c: Choice.B, m: i64) -> i64 { n + m + 1 }
    let result = identity(step(block { evaluations++; first = 1; first },
                               c, block { evaluations++; last = first + 2; last }));
    assert(evaluations == 2 && first == 1 && last == 3);
    return result;
}

enum Path { First, Stop, Last }
fn returning_cases(p: Path) -> i64 {
    let x: i64;
    fn choose(p: Path.First) { x = 11; }
    fn choose(p: Path.Stop) { abort("stopped"); }
    fn choose(p: Path.Last) { x = 19; }
    p.choose();
    return x;
}

fn with_result<F>(c: Choice) -> i64 {
    let x: i64;
    F(block { x = ordered(c); x })
}

fn main() {
    test_assignment(Choice.A {}, 42);
    test_assignment(Choice.B {}, 43);
    assert(ordered(Choice.A {}) == 4 && ordered(Choice.B {}) == 5);
    assert(returning_cases(Path.First {}) == 11 && returning_cases(Path.Last {}) == 19);
    assert(with_result(Choice.B {}) { n => n + 1 } == 6);
}
