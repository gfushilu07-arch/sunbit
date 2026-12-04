// SHA-256 for byte streams, FIPS 180-4 sections 4.1.2, 5 and 6.2.
namespace sha256;
import binary;
import std;

struct State {
    words: u32[8] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
                     0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19],
    tail:  u8[64] = [0; 64],
    bytes: u64    = 0,
}

fn init() -> State { State { .. } }

let ROUND: u32[64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

fn compress(words: u32[8]&, block_bytes: const u8[:]) {
    var w: u32[64] = [0; 64];
    for i in 16 { w[i] = binary::u32be(block_bytes, i * 4); }
    for i in 16..64 {
        let x = w[i - 15];
        let y = w[i - 2];
        let s0 = rotr(x, 7) ^ rotr(x, 18) ^ (x >> 3);
        let s1 = rotr(y, 17) ^ rotr(y, 19) ^ (y >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    var a, b, c, d = words[0], words[1], words[2], words[3];
    var e, f, g, h = words[4], words[5], words[6], words[7];
    for i in 64 {
        let choose = (e & f) ^ (~e & g);
        let majority = (a & b) ^ (a & c) ^ (b & c);
        let t1 = h + (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) + choose + ROUND[i] + w[i];
        let t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) + majority;
        h = g;
        g = f;
        f = e;
        e = d + t1;
        d = c;
        c = b;
        b = a;
        a = t1 + t2;
    }
    words[0] += a;
    words[1] += b;
    words[2] += c;
    words[3] += d;
    words[4] += e;
    words[5] += f;
    words[6] += g;
    words[7] += h;
}

// Fill the old tail, compress whole input blocks directly, then retain the rest.
fn update(s: State&, data: const u8[:]) {
    if data.len == 0 { return; }
    let max_bytes: u64 = 0x1fffffffffffffff;
    if s.bytes > max_bytes || data.len as u64 > max_bytes - s.bytes {
        abort("SHA-256 input exceeds 2^61 - 1 bytes");
    }
    let used = (s.bytes & 63) as i64;
    s.bytes += data.len as u64;
    var at: i64 = 0;
    if used != 0 {
        let remaining = 64 - used;
        if data.len < remaining {
            s.tail[used..used + data.len].move_from(data);
            return;
        }
        // The unread suffix of data can still refer to the old tail.
        var pending = s.tail;
        pending[used..].move_from(data[..remaining]);
        compress(s.words, pending);
        at = remaining;
    }
    while data.len - at >= 64 {
        compress(s.words, data[at..at + 64]);
        at += 64;
    }
    if at < data.len { s.tail[..data.len - at].move_from(data[at..]); }
}

// Padding is applied to a copy. The caller can read another snapshot or append.
fn digest(s: State) -> u8[32] {
    var words = s.words;
    var tail = s.tail;
    let used = (s.bytes & 63) as i64;
    tail[used] = 0x80;
    for i in used + 1..64 { tail[i] = 0; }
    if used >= 56 {
        compress(words, tail);
        tail = [0; 64];
    }
    let bits = s.bytes << 3;
    for i in 8 { tail[63 - i] = (bits >> (i * 8)) as! u8; }
    compress(words, tail);
    var out: u8[32] = [0; 32];
    for i in 32 { out[i] = (words[i / 4] >> (24 - 8 * (i % 4))) as! u8; }
    return out;
}
