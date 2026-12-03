"""Exercise the independent pack index applications against Git's own index records."""
import argparse
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from packidx_cli import EXAMPLES, EXE_SUFFIX, make_index, run


def commands(bit, name, root, env):
    project = EXAMPLES / name
    options = ["--project", project / "bit.project", "--locked", "--offline"]
    native = root / (name + EXE_SUFFIX)
    run([bit, "build", *options, "-o", native], cwd=root, env=env)
    return [[bit, "run", *options, "--"], [native]]


def check_stat(bit, root, env, indexes):
    usage = b"usage: packstat sha1|sha256 INDEX\n"
    for command in commands(bit, "packstat", root, env):
        for algorithm, (idx, entries) in indexes.items():
            # make_index forces every offset through the wide table for SHA-256.
            wide = len(entries) if algorithm == "sha256" else 0
            expected = (f"format {algorithm}\nobjects {len(entries)}\nwide_offsets {wide}\n"
                        f"index_bytes {idx.stat().st_size}\n").encode()
            p = run([*command, algorithm, idx], cwd=root, env=env)
            assert (p.stdout, p.stderr) == (expected, b""), p
        assert run([*command, "--help"], cwd=root, env=env).stdout == usage
        p = run([*command, "sha1", "empty.idx"], cwd=root, env=env)
        assert (p.stdout, p.stderr) == (b"format sha1\nobjects 0\nwide_offsets 0\nindex_bytes 1072\n", b""), p
        for args, error in [([], usage), (["sha512", "x"], usage),
                            (["sha1", "absent.idx"], b"packstat: cannot read absent.idx\n"),
                            (["sha1", "broken.idx"], b"packstat: invalid sha1 v2 pack index: broken.idx\n")]:
            p = run([*command, *args], cwd=root, env=env, code=2)
            assert (p.stdout, p.stderr) == (b"", error), p


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    bit = parser.parse_args().exe.resolve()
    with TemporaryDirectory(prefix="sunbit consumers ") as tmp:
        root = Path(tmp).resolve()
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        env.update(SUNBIT_HOME=str(root / "cache"), GIT_ALLOW_PROTOCOL="file",
                   GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        indexes = {a: make_index(root, a, env) for a in ("sha1", "sha256")}
        (root / "broken.idx").write_bytes(b"not a Git index")
        (root / "empty.idx").write_bytes(bytes.fromhex("ff744f6300000002") + bytes(1024 + 40))
        check_stat(bit, root, env, indexes)
    print("Independent pack index application checks passed")
