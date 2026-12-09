import counter;
import oracle;

fn main() {
    assert(counter::bytes("fixtures/sample.txt") == oracle::sample_size());
    assert(counter::bytes("fixtures/empty.txt") == 0);
    assert(counter::bytes("fixtures/missing.txt") == -1);
}
