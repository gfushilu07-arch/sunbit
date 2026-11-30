// The first argument initializes x before the second argument chooses which value to borrow (§4.4).
fn read_after_init(expected: i64, value: i64&) { assert(value == expected); }
fn test_branch_argument(flag: bool, expected: i64) {
    let x: i64;
    let y = 17;
    read_after_init(block { x = 42; expected }, if flag { x } else { y });
}
fn chosen(values: i64[>..]&) -> i64[>..]& { values }
fn main() {
    var values: i64[>..] = [];
    let initialized: i64;
    chosen(block { initialized = 41; values }).push(initialized);
    assert(values[0] == 41);
    test_branch_argument(true, 42);
    test_branch_argument(false, 17);
}
