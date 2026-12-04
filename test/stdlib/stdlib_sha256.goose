// runtime-debug: padding boundaries, snapshots and independent copies.
import sha256;

fn hex(raw: u8[32]) -> u8[64] {
    let digits = "0123456789abcdef";
    var result: u8[64] = [0; 64];
    for i in 32 {
        result[2 * i] = digits[raw[i] >> 4];
        result[2 * i + 1] = digits[raw[i] & 15];
    }
    return result;
}
fn one(data: const u8[:]) -> u8[32] {
    var s = sha256::init();
    sha256::update(s, data);
    return sha256::digest(s);
}
fn main() {
    var s = sha256::init();
    print(hex(sha256::digest(s)));
    sha256::update(s, "a");
    let checkpoint = sha256::digest(s);
    var fork = s;
    sha256::update(s, "");
    assert(sha256::digest(s) == checkpoint);
    sha256::update(s, "bc");
    sha256::update(fork, " different suffix");
    print(hex(sha256::digest(s)));
    assert(sha256::digest(fork) == one("a different suffix"));
    print(hex(one("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")));

    // An input slice and its destination state can share the same tail.
    var pattern: u8[64] = [0; 64];
    for i in 64 { pattern[i] = (29 * i + 3) as! u8; }
    for used in [0, 8, 31, 63] {
        for start in [0, 3, 16, 40, 63] {
            for end in start..65 {
                var shared = sha256::init();
                sha256::update(shared, pattern[..used]);
                shared.tail = pattern;
                var separate = shared;
                sha256::update(shared, shared.tail[start..end]);
                sha256::update(separate, pattern[start..end]);
                assert(sha256::digest(shared) == sha256::digest(separate));
            }
        }
    }

    var bytes: u8[130] = [0; 130];
    for i in bytes.len { bytes[i] = (i * 29) as! u8; }
    for n in [55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 130] {
        let expected = one(bytes[..n]);
        for split in n + 1 {
            var parted = sha256::init();
            sha256::update(parted, bytes[..split]);
            sha256::update(parted, bytes[split..n]);
            assert(sha256::digest(parted) == expected);
        }
        print(hex(expected));
    }
}
