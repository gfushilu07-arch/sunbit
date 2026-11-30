// error: expected a value of type i64, got Pair
// Each forwarded result must fit its destination even when no path returns.
struct Pair { x: i64, y: i64 }
fn stopped() -> i64, Pair { abort("stop"); }
fn forward() -> i64, i64 { return stopped(); }
fn main() { forward(); }
