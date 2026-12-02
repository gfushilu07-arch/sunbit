// Converting the returned array to grow-only storage preserves the link to its field (§4.3).
struct Entry { field: i64[1], inner: i64[1]&<u32>?, owner: Entry[]&<u32>? }

fn entries() -> Entry[] {
    var xs: Entry[] = [Entry { field: [42] }];
    xs[0].inner .= xs[0].field;
    return xs;
}

fn main() {
    var grown: Entry[>..] = entries();
    assert(grown[0].inner .== grown[0].field && grown[0].owner == null);
    var rs: Row[>..<] = rows();
    assert(rs[0].links[1] .== rs[1].n && rs[1].links[0] .== rs[0].n);
}

struct Row { n: i64, links: (i64&<u32>?)[2] }

fn rows() -> Row[] {
    var xs: Row[] = [Row { n: 11, links: [null, null] }, Row { n: 22, links: [null, null] }];
    xs[0].links[1] .= xs[1].n;
    xs[1].links[0] .= xs[0].n;
    return xs;
}
