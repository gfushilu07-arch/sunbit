// error: walk calls into its recursive cycle while the non-fixed-size temporary [Tag { name: str(n) }]
// error: is live (§7.8)
// The by-value parameter gives the literal a construction context. Its
// storage lasts to the end of the statement, across the recursive call.
struct Tag { name: u8[] }
fn count(ts: Tag[]) -> i64 { ts.len }
recursive fn walk(k: i64, n: i64) -> i64 {
    if n == 0 { return k; }
    return k + walk(count([Tag { name: str(n) }]), n - 1);
}
fn main() { print(walk(0, 3)); }
