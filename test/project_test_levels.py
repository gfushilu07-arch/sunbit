"""Verify that project preflight and test compilation both honor the requested inlining level."""
import argparse
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from packidx_cli import run


def optimization_levels(bit, work):
    project = work / "levels"
    env = {**os.environ, "SUNBIT_HOME": str(work / "cache"), "GIT_ALLOW_PROTOCOL": ""}
    run([bit, "init", project], cwd=work, env=env)
    lock = project / "bit.lock"
    original = lock.read_bytes()
    tests = project / "tests"
    tests.mkdir()
    relative = "tests/level_test.goose"
    probe = project / relative
    # At -O0 both callers share read_at. Inlining lets total prove its own access.
    # This observes the actual compile, so silently dropping a flag can't pass.
    source = """import os;
fn read_at(xs: i64[:], i: i64) -> i64 { return xs[i]; }
checkfree fn total(xs: i64[:]) -> i64 {
    var n = 0;
    for i in xs.len { n += read_at(xs, i); }
    return n;
}
fn main() {
    let xs = [3, 4];
    assert(total(xs) == 7);
    assert(read_at(xs, args().len - 1) == 3);
}
"""
    probe.write_text(source)

    def suite(*args, code=0):
        return run([bit, "test", "--project", project / "bit.project", "--locked", "--offline", *args],
                   cwd=work, env=env, code=code)

    failure = b"checkfree fn total calls read_at"
    for backend in ("--jit", "--native"):
        failed = suite(backend, relative, "-O2", "-O0", code=1)
        assert failure in failed.stderr and failed.stdout.splitlines()[-1] == b"0 passed, 1 failed", failed
        for level in ("-O1", "-O2"):
            ok = suite("-O0", backend, level)
            assert ok.stdout.splitlines() == [b"ok tests/level_test.goose", b"1 passed, 0 failed"], ok
    # Listing checks the app at the selected level but never compiles the test.
    assert suite("--list", "-O0").stdout.splitlines() == [relative.encode()]
    (project / "main.goose").write_text(source)
    failed = suite("--list", "-O0", code=1)
    assert failure in failed.stderr and not failed.stdout, failed
    assert suite("--list").stdout.splitlines() == [relative.encode()]
    for arg in ("-O", "-O3", "-O10"):
        failed = suite("--list", arg, code=1)
        assert b"invalid or conflicting argument " + arg.encode() in failed.stderr and not failed.stdout, failed
    assert lock.read_bytes() == original


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        optimization_levels(args.exe.resolve(), Path(tmp).resolve())
    print("Sunbit test optimization levels passed")
