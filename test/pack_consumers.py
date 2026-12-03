"""Exercise the independent pack index applications against Git's own index records."""
import argparse
import json
import os
from pathlib import Path
import shutil
import sys
from tempfile import TemporaryDirectory

from packidx_cli import EXAMPLES, EXE_SUFFIX, make_index, run

sys.path.insert(0, str(EXAMPLES.parent / "scripts"))
from setup_pack_projects import VERSION, setup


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


def check_where(bit, root, env, indexes):
    for command in commands(bit, "packwhere", root, env):
        for algorithm, (idx, entries) in indexes.items():
            oid, offset = next(iter(entries.items()))
            other = root / f"second {algorithm}.idx"
            shutil.copyfile(idx, other)
            hit = os.fsencode(idx.name) + b"\t" + offset + b"\n"
            cwd = idx.parent
            p = run([*command, oid.upper(), idx.name, other], cwd=cwd, env=env)
            assert (p.stdout, p.stderr) == (hit + os.fsencode(other) + b"\t" + offset + b"\n", b""), p
            p = run([*command, "0" * len(oid), idx], cwd=cwd, env=env, code=1)
            assert (p.stdout, p.stderr) == (b"", b""), p
            p = run([*command, oid, idx.name, "missing.idx"], cwd=cwd, env=env, code=2)
            assert (p.stdout, p.stderr) == (hit, b"packwhere: cannot read missing.idx\n"), p
            p = run([*command, oid, "broken.idx"], cwd=root, env=env, code=2)
            assert p.stdout == b"" and b"invalid v2 pack index" in p.stderr, p
        for value in ("abc", "z" * 40):
            p = run([*command, value, "empty.idx"], cwd=root, env=env, code=2)
            assert p.stdout == b"" and b"object ID" in p.stderr, p


def check_independent_projects(bit, root, env, indexes):
    projects = root / "separate repositories"
    commit = setup(bit, projects)
    assert commit == "a859ed6355ece0bf415e1871bf9e03243f64fb83", commit
    source = projects / "packindex"
    url = source.as_uri()
    source.rename(projects / "unavailable source")
    idx, entries = indexes["sha1"]
    oid, offset = next(iter(entries.items()))
    for name in ("packstat", "packwhere"):
        project = projects / name
        cache = projects / "caches" / name
        offline = {**env, "SUNBIT_HOME": str(cache), "GIT_ALLOW_PROTOCOL": ""}
        assert (project / ".git").is_dir()
        assert (project / "README.md").is_file()
        snapshot = (project / "bit.lock").read_bytes()
        node, = json.loads(snapshot)["packages"]
        assert (node["name"], node["url"], node["ref"], node["commit"]) == ("packindex", url, VERSION, commit)
        cached, = cache.glob(f"pkg/locked/*/*/sha1/{commit}")
        assert (cached / "packindex.goose").is_file()
        native = root / (name + "-detached" + EXE_SUFFIX)
        run([bit, "build", "--offline", "--locked", "-o", native], cwd=project, env=offline)
        if name == "packstat":
            result = run([native, "sha1", idx], cwd=root, env=offline)
            assert f"objects {len(entries)}\n".encode() in result.stdout, result
        else:
            result = run([native, oid, idx], cwd=root, env=offline)
            assert result.stdout == os.fsencode(idx) + b"\t" + offset + b"\n", result
        assert not result.stderr and (project / "bit.lock").read_bytes() == snapshot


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
        check_where(bit, root, env, indexes)
        check_independent_projects(bit, root, env, indexes)
    print("Independent pack index application checks passed")
