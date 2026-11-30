// error: an array literal of variable-size elements is a Tag[]
// error: never as a temporary for a slice or reference to view
// The argument must be a legal slice before the recursive body is checked.
// A variable-size literal has no backing array at this parameter (§4.2).
struct Tag { name: u8[] }
recursive fn walk(s: const Tag[:], n: i64) -> i64 {
    if n == 0 { return 0; }
    var total = 0;
    for t in s { total += t.name.len; }
    return total + walk([Tag { name: str(n) }], n - 1);
}
fn main() { print(walk([Tag { name: "x" }], 3)); }
