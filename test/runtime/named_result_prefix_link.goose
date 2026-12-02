// The original array header is part of the variable array only. Same-layout
// returns keep that target. An element run cannot carry it (§4.3).
struct Node { n: i64, owner: Node[]&<u32>? }

fn linked() -> Node[] {
    var xs: Node[] = [Node { n: 42 }];
    xs[0].owner .= xs;
    return xs;
}

fn forward() -> Node[] { linked() }

fn main() {
    let kept = forward();
    assert(kept[0].owner .== kept);
    var grown: Node[>..] = forward();
    print(grown.len);
}
