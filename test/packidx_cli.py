"""Exercise the Sunbit pack-index reader against Git and rebuild a pinned copy offline."""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory

EXAMPLES = Path(__file__).resolve().parents[1] / "examples"
APP = EXAMPLES / "packidx"


def run(cmd, *, cwd, env, data=b"", code=0):
    p = subprocess.run(cmd, cwd=cwd, env=env, input=data, capture_output=True, timeout=120)
    assert p.returncode == code, (cmd, p.returncode, p.stdout, p.stderr)
    return p


def make_index(root, algorithm, env):
    repo = root / algorithm
    repo.mkdir()

    def git(*args, data=b""):
        return run(["git", *args], cwd=repo, env=env, data=data).stdout

    git("init", "-q", f"--object-format={algorithm}")
    ids = [git("hash-object", "-w", "--stdin", data=f"record {i}\n".encode()).strip() for i in range(24)]
    # Force wide offsets even for this tiny pack so both table layouts are exercised.
    threshold = "2,0" if algorithm == "sha256" else "2"
    pack = git("pack-objects", f"--index-version={threshold}", "sample", data=b"\n".join(ids) + b"\n")
    idx = repo / f"sample-{pack.decode().strip()}.idx"
    rows = git("show-index", f"--object-format={algorithm}", data=idx.read_bytes()).splitlines()
    expected = {row.split()[1].decode(): row.split()[0] for row in rows}
    assert set(expected) == {oid.decode() for oid in ids}
    return idx, expected


def exercises(root, env, programs, indexes):
    def expect(args, code, output, error=b""):
        for command in programs:
            p = run([*command, *args], cwd=root, env=env, code=code)
            assert p.stdout == output and p.stderr == error, (command, args, p.stdout, p.stderr)

    for idx, entries in indexes:
        ids = list(reversed(entries))
        expect([idx, *(oid.upper() for oid in ids)], 0, b"".join(entries[oid] + b"\n" for oid in ids))
        expect([idx, "0" * len(ids[0]), ids[0]], 1, b"-\n" + entries[ids[0]] + b"\n")
    idx, entries = indexes[0]
    oid = next(iter(entries))
    expect([idx, oid, "z" * 40], 2, b"", b"packidx: invalid hexadecimal object ID\n")
    expect([idx, oid, "0" * 64], 2, b"", b"packidx: object IDs must have the same length\n")
    expect(["absent.idx", oid], 2, b"", b"packidx: cannot read absent.idx\n")

    # One record, first bucket, with a 64-bit offset beyond the 32-bit range.
    fanout = struct.pack(">256I", *([1] * 256))
    header = bytes.fromhex("ff744f6300000002")
    tables = header + fanout + bytes(20 + 4)
    wide = tables + struct.pack(">IQ", 0x80000000, 0x100000007) + bytes(40)
    sample = root / "structural.idx"
    sample.write_bytes(wide)
    expect([sample, "0" * 40], 0, b"4294967303\n")
    sample.write_bytes(header + bytes(1024 + 40))
    expect([sample, "0" * 40], 1, b"-\n")
    # Bad version, truncation, decreasing fanout, names out of order, invalid
    # large-offset reference, or an unreferenced extra slot.
    invalid = [b"", wide[:7] + b"\x01" + wide[8:], wide[:-1],
               wide[:12] + bytes(4) + wide[16:],
               tables + struct.pack(">I", 0x80000001) + wide[-48:],
               tables + bytes(4) + wide[-48:]]
    raw = idx.read_bytes()
    first = 8 + 256 * 4
    invalid.append(raw[:first] + raw[first + 20:first + 40] + raw[first:first + 20] + raw[first + 40:])
    for content in invalid:
        sample.write_bytes(content)
        expect([sample, "0" * 40], 2, b"", b"packidx: invalid v2 pack index for this object ID width\n")


def check(exe, tmp):
    root = Path(tmp).resolve()
    env = {**os.environ, "SUNBIT_HOME": str(root / "cache"), "GIT_ALLOW_PROTOCOL": "file",
           "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
    suffix = ".exe" if os.name == "nt" else ""
    indexes = [make_index(root, algorithm, env) for algorithm in ("sha1", "sha256")]
    src = APP / "main.goose"
    run([exe, "check", "--offline", src], cwd=root, env=env)

    # Publish the exact source package to a temporary local Git origin. The
    # project copy changes only its dependency declaration to the full commit.
    origin = root / "package source"
    shutil.copytree(APP / "packindex", origin)

    def git(*args):
        return run(["git", "-c", "user.name=Sunbit test", "-c", "user.email=test@example.invalid",
                    *args], cwd=origin, env=env).stdout.decode().strip()

    git("init", "-q", "--object-format=sha1")
    git("add", "packindex.goose")
    git("commit", "-qm", "Pack index reader")
    rev = git("rev-parse", "HEAD")
    uri = origin.as_uri()
    local_import = 'import packindex from "./packindex";'
    source = src.read_text(encoding="utf-8")
    assert source.count(local_import) == 1
    pinned = root / "main.goose"
    pinned.write_text(source.replace(local_import, f'import packindex from "{uri}@{rev}";'), encoding="utf-8")
    cold = run([exe, "check", "--offline", pinned], cwd=root, env=env, code=1)
    assert b"is not fetched" in cold.stderr, cold.stderr
    run([exe, "fetch", pinned], cwd=root, env=env)

    # Upgrade the test package by adding a source module. Fetching the first
    # revision must not satisfy an offline request for the second revision.
    (origin / "revision.goose").write_text("namespace packindex;\nfn revision() -> i64 { 2 }\n", encoding="utf-8")
    git("add", "revision.goose")
    git("commit", "-qm", "Add a revision module")
    rev2 = git("rev-parse", "HEAD")
    upgraded = root / "upgraded.goose"
    upgraded.write_text(source.replace(local_import, f'import packindex from "{uri}@{rev2}";\n'
                                       'import packindex.revision;'), encoding="utf-8")
    cold = run([exe, "check", "--offline", upgraded], cwd=root, env=env, code=1)
    assert b"is not fetched" in cold.stderr and rev2.encode() in cold.stderr, cold.stderr
    run([exe, "fetch", upgraded], cwd=root, env=env)
    origin.rename(root / "detached origin")
    idx, entries = indexes[0]
    oid = next(iter(entries))
    updated = run([exe, "run", "--offline", upgraded, "--", idx, oid], cwd=root, env=env)
    assert updated.stdout == entries[oid] + b"\n" and not updated.stderr, updated
    native = root / ("packidx" + suffix)
    run([exe, "build", "--offline", "-o", native, pinned], cwd=root, env=env)
    exercises(root, env, [[exe, "run", "--offline", pinned, "--"], [native]], indexes)

    # The companion project's toolchain and stdlib also suffice offline.
    logq = root / ("logq" + suffix)
    run([exe, "build", "--offline", "-o", logq, EXAMPLES / "logq" / "main.goose"], cwd=root, env=env)
    p = run([logq, "--level", "error", "--count"], cwd=root, env=env, data=b'{"level":"error"}\n')
    assert p.stdout == b"1\n" and not p.stderr, p

    # A transitive module requiring another ref should identify both revisions.
    (root / "consumer.goose").write_text(f'import packindex from "{uri}@{rev2}";\n', encoding="utf-8")
    pinned.write_text(pinned.read_text(encoding="utf-8") + "\nimport consumer;\n", encoding="utf-8")
    conflict = run([exe, "check", "--offline", pinned], cwd=root, env=env)
    assert rev2.encode() in conflict.stderr and f"declares at {rev}".encode() in conflict.stderr, conflict.stderr


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="sunbit packidx ") as tmp:
        check(args.exe.resolve(), tmp)
    print("packidx passed Git format, CLI and offline package checks")
