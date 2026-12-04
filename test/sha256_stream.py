"""Compare raw streamed SHA-256 digests with hashlib using reproducible disk input."""
import argparse
import hashlib
import os
from pathlib import Path
import random
import subprocess
import tempfile


PROBE = """import file;
import os;
import sha256;

fn checksum(seed: u32) -> u8[32] {
    var s = sha256::init();
    var sequence = seed;
    match file::open_reader("input.bin") {
        Opened r => {
            defer file::close(take r);
            var bytes: u8[>..] = [];
            loop {
                bytes.resize(0, 0);
                sequence = sequence * 1664525 + 1013904223;
                let n = file::read_into(r, bytes, 1 + (sequence >> 16) as i64);
                assert(n >= 0);
                if n == 0 { break; }
                sha256::update(s, bytes);
            }
        },
        OpenError error => abort(str("could not open test input: ", error)),
    }
    return sha256::digest(s);
}
fn main() { write_stdout(checksum(7)); write_stdout(checksum(91)); }
"""


def check_sha256_stream(exe, *, jit=True):
    exe = Path(exe).resolve()
    with tempfile.TemporaryDirectory(prefix="sunbit sha256 ") as tmp:
        root = Path(tmp)
        source = root / "probe.goose"
        source.write_text(PROBE, encoding="utf-8")
        oracle = hashlib.sha256()
        generator = random.Random(256)
        with (root / "input.bin").open("wb") as out:
            for size in [65536] * 128 + [37]:
                data = generator.randbytes(size)
                out.write(data)
                oracle.update(data)
        expected = oracle.digest() * 2
        env = dict(os.environ, GOOSE_HOME=str(root / "cache"), SUNBIT_HOME=str(root / "cache"))

        def run(args):
            result = subprocess.run(args, capture_output=True, cwd=root, env=env, timeout=180)
            if result.returncode:
                raise RuntimeError(f"{args}: exit {result.returncode}, stderr {result.stderr!r}")
            return result

        app = root / ("probe.exe" if os.name == "nt" else "probe")
        for level in ("-O0", "-O2"):
            run([exe, "build", "--offline", level, "-o", app, source])
            commands = [[app]]
            if jit:
                commands.append([exe, "run", "--offline", level, source])
            for command in commands:
                result = run(command)
                if result.stdout != expected or result.stderr:
                    raise RuntimeError(f"SHA-256 {level} {command}: got {result.stdout.hex()}, "
                                       f"expected {expected.hex()}, stderr {result.stderr!r}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True)
    parser.add_argument("--no-jit", action="store_true")
    args = parser.parse_args()
    check_sha256_stream(args.exe, jit=not args.no_jit)
    print("SHA-256: binary digests match hashlib for two chunk schedules")
