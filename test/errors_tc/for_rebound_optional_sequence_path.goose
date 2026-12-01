// error: optional value must be narrowed when the for loop reads current
// One dispatch case clears the global from which a continue reloads the row.
struct Table { rows: i64[2][1] }
enum Action { Keep, Clear }
var table = Table { rows: [[2, 5]] };
var current: Table? = table;
fn step(a: Action.Keep) {}
fn step(a: Action.Clear) { current .= null; }
fn walk(a: Action) {
    if current {
        for n in &current.rows[0] {
            step(a);
            continue;
        }
    }
}
fn main() { walk(Action.Keep); }
