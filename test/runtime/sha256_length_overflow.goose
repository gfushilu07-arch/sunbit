// runtime-debug: exercise the byte counter boundary without allocating exabytes.
import sha256;
fn main() {
    var s = sha256::init();
    s.bytes = 0x1ffffffffffffffe;
    sha256::update(s, "x");
    sha256::update(s, "");
    print(s.bytes);
    sha256::update(s, "y");
}
