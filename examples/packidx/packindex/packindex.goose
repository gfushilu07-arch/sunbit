namespace packindex;
import binary;
import std;

// All tables borrow the index file. Object and table sizes are in bytes.
struct Index {
    fanout:  const u8[:],
    names:   const u8[:],
    offsets: const u8[:],
    wide:    const u8[:],
    width:   i64,
}

fn open(data: const u8[:], width: i64) -> Index, bool {
    let empty = Index { "", "", "", "", 0 };
    if width != 20 && width != 32 { return empty, false; }
    let names_at = 8 + 256 * 4;
    if data.len < names_at + 2 * width { return empty, false; }
    if binary::u32be(data, 0) != 0xff744f63 || binary::u32be(data, 4) != 2 { return empty, false; }

    let fanout = data[8..names_at];
    let count = binary::u32be(fanout, 255 * 4) as i64;
    let crc_at = names_at + count * width;
    let offsets_at = crc_at + count * 4;
    let wide_at = offsets_at + count * 4;
    let trailer = data.len - 2 * width;
    if wide_at > trailer || (trailer - wide_at) % 8 != 0 { return empty, false; }
    let slots = (trailer - wide_at) / 8;
    if slots > count { return empty, false; }
    let index = Index { fanout, data[names_at..crc_at], data[offsets_at..wide_at], data[wide_at..trailer], width };

    // Verify the search order, bucket counts and wide-offset references once per file.
    var seen: bool[>..] = [];
    seen.resize(slots, false);
    var wide_count = 0;
    var row = 0;
    for bucket in 256 {
        let end = binary::u32be(fanout, bucket * 4) as i64;
        if end < row || end > count { return empty, false; }
        while row < end {
            let at = row * width;
            if index.names[at] != bucket { return empty, false; }
            if row > 0 && compare(index.names[at - width..at], index.names[at..at + width]) >= 0 { return empty, false; }
            let offset = binary::u32be(index.offsets, row * 4);
            if offset >= 0x80000000 {
                let slot = (offset & 0x7fffffff) as i64;
                if slot >= slots || seen[slot] { return empty, false; }
                seen[slot] = true;
                wide_count += 1;
            }
            row += 1;
        }
    }
    if wide_count != slots { return empty, false; }
    return index, true;
}

fn find_offset(index: Index, oid: const u8[:]) -> u64, bool {
    if oid.len != index.width || index.width == 0 { return 0, false; }
    let bucket = oid[0] as i64;
    var low = if bucket == 0 { 0 } else { binary::u32be(index.fanout, (bucket - 1) * 4) as i64 };
    var high = binary::u32be(index.fanout, bucket * 4) as i64;
    while low < high {
        let mid = low + (high - low) / 2;
        let at = mid * index.width;
        let order = compare(index.names[at..at + index.width], oid);
        if order < 0 { low = mid + 1; }
        else if order > 0 { high = mid; }
        else {
            let offset = binary::u32be(index.offsets, mid * 4);
            if offset < 0x80000000 { return offset, true; }
            return binary::u64be(index.wide, (offset & 0x7fffffff) as i64 * 8), true;
        }
    }
    return 0, false;
}
