// runtime-debug: exercise the checked shifts, narrowing and overlap when expanding ::.
import net;

fn valid(text: const u8[:], family: u8, expected: u8[16], scope: u32 = 0) {
    let a, ok = net::parse_ip(text, 65535);
    if !ok || a.family != family || a.port != 65535 || a.scope != scope || a.bytes != expected {
        print("unexpected address for ", text);
        exit(1);
    }
}
fn invalid(text: const u8[:]) {
    let a, ok = net::parse_ip(text, 123);
    if ok || a.family != 0 { print("accepted ", text); exit(1); }
}
fn main() {
    valid("192.0.2.255", 4, [192, 0, 2, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    valid("0.0.0.0", 4, [0; 16]);
    valid("::", 6, [0; 16]);
    valid("::1%0", 6, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]);
    valid("fe80::%4294967295", 6, [254, 128, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 4294967295);
    valid("2001:dB8::1:2:3:4:5", 6, [32, 1, 13, 184, 0, 0, 0, 1, 0, 2, 0, 3, 0, 4, 0, 5]);
    valid("1:2:3:4:5:6:7:8", 6, [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8]);
    valid("::ffff:192.0.2.1", 6, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 192, 0, 2, 1]);
    valid("ffff:eeee:dddd:cccc:bbbb:aaaa:255.255.255.255", 6,
          [255, 255, 238, 238, 221, 221, 204, 204, 187, 187, 170, 170, 255, 255, 255, 255]);
    for text in ["", "localhost", "1.2.3", "1.2.3.", "1.2.3.4.", "1.2.3.04", "1.2.3.256", "1.2.3.4%1",
                 "1.2.3.4:80", "[::1]", " ::1", "::1 ", ":", "1:", ":1", ":::1", "1::2::3", "1:2:3",
                 "1:2:3:4:5:6:7:8:9", "1:2:3:4:5:6:7::8", "::ffff:192.0.02.1", "::12345", "::1g",
                 "::1%", "::1%eth0", "::1%+1", "::1%1%2", "::1%4294967296", "1.2.3.4\0x"] {
        invalid(text);
    }
    print("IP literals passed");
}
