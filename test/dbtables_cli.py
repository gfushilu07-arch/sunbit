"""Build dbtables offline and exercise SQLite through the JIT and the native ABI."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile

from release_target import RELEASE_TARGETS, check_release_target, standalone_environment

PROJECT = Path(__file__).resolve().parents[1] / "examples/dbtables"


def invoke(command, args, cwd, env, code=0, output=None, error=None):
    p = subprocess.run([*command, *args], cwd=cwd, env=env, capture_output=True, timeout=30)
    stderr_ok = error in p.stderr if error else not p.stderr
    if p.returncode != code or (output is not None and p.stdout.splitlines() != output) or not stderr_ok:
        raise AssertionError((command, args, p.returncode, p.stdout, p.stderr))
    return p.stdout


def exercise(bit, source, work, target, libraries):
    project = work / "project"
    shutil.copytree(source, project, ignore=shutil.ignore_patterns(".bit.lock.guard"))
    if libraries:
        dest = project / "lib" / ("sqlite3" + libraries[0].suffix)
        dest.parent.mkdir()
        (project / "main.build").write_text(f'dylibs = ["sqlite3=lib/{dest.name}"];\n', encoding="ascii")
    lock = project / "bit.lock"
    original = lock.read_bytes()
    env = {k: v for k, v in os.environ.items() if not k.startswith(("GOOSE_", "SUNBIT_")) or k == "GOOSE_CC"}
    env.update(SUNBIT_HOME=str(work / "cache"), GOOSE_HOME=str(work / "cache"), GIT_ALLOW_PROTOCOL="")
    flags = ["--project", project / "bit.project", "--locked", "--offline"]
    subprocess.run([bit, "check", *flags], env=env, cwd=work, check=True, timeout=60)
    commands = []
    for opt in ("-O0", "-O2"):
        app = project / ("dbtables" + opt + bit.suffix)
        subprocess.run([bit, "build", opt, *flags, "-o", app], env=env, cwd=work, check=True, timeout=120)
        if target:
            check_release_target(app, target)
        commands.extend([([app], standalone_environment()),
                         ([bit, "run", opt, *flags, "--"], dict(env, GOOSE_CC=str(work / "no-cc")))])

    db = work / "测试 data.sqlite"
    conn = sqlite3.connect(db)
    try:
        conn.executescript('CREATE TABLE t(id INTEGER PRIMARY KEY AUTOINCREMENT);'
                           'CREATE TABLE "a b"(v); CREATE VIEW v AS SELECT * FROM t;'
                           'CREATE INDEX idx ON "a b"(v); INSERT INTO t DEFAULT VALUES;')
    finally:
        conn.close()
    empty = work / "empty.db"
    empty.write_bytes(b"")
    broken = work / "bad.db"
    broken.write_bytes(b"not a database" * 50)
    missing = work / "missing.db"
    snapshots = {p: p.read_bytes() for p in (db, empty, broken)}
    literal = work / "file:literal.db"
    if os.name != "nt":
        shutil.copyfile(db, literal)
    # Use a separate fixture so read-only output descriptors and SQLite locks never interact.
    output_sink = work / "read-only-output"
    output_sink.touch()
    versions = []
    for library in ([*libraries, libraries[0]] if libraries else [None]):
        if library:
            shutil.copyfile(library, dest)
        observed = set()
        for cmd, run_env in commands:
            version = invoke(cmd, ["--sqlite-version"], work, run_env).strip()
            if not version.isdigit() or int(version) < 3000000:
                raise ValueError(f"unexpected SQLite version {version!r}")
            observed.add(int(version))
            invoke(cmd, ["--help"], work, run_env, output=[b"usage: dbtables FILE | --sqlite-version"])
            for arg in ("--help", "--sqlite-version", db):
                with output_sink.open("rb") as sink:
                    p = subprocess.run([*cmd, arg], cwd=work, env=run_env, stdout=sink,
                                       stderr=subprocess.PIPE, timeout=30)
                if p.returncode != 1 or p.stderr.splitlines() != [b"dbtables: cannot write stdout"]:
                    raise AssertionError((cmd, arg, p.returncode, p.stderr))
            writer = sqlite3.connect(db)
            try:
                writer.execute("BEGIN EXCLUSIVE")
                invoke(cmd, [db], work, run_env, 1, [], b"(SQLite 5)")
            finally:
                writer.close()
            invoke(cmd, [db], work, run_env, output=[b"2"])
            invoke(cmd, [empty], work, run_env, output=[b"0"])
            invoke(cmd, [broken], work, run_env, 1, [], b"not a database")
            invoke(cmd, [missing], work, run_env, 1, [], b"cannot open")
            if os.name != "nt":
                invoke(cmd, [literal.name], work, run_env, output=[b"2"])
            invoke(cmd, [":memory:"], work, run_env, 1, [], b"cannot open")
            invoke(cmd, [""], work, run_env, 2, [], b"usage:")
        if len(observed) != 1 or missing.exists() or lock.read_bytes() != original:
            raise AssertionError((observed, missing.exists(), lock.read_bytes()))
        if any(p.read_bytes() != data for p, data in snapshots.items()):
            raise AssertionError("read-only query changed a fixture")
        versions.append(observed.pop())
        print(f"SQLite {versions[-1]}: JIT and native -O0/-O2 passed", flush=True)
    if libraries:
        if not versions[0] < versions[1] or versions[0] != versions[2]:
            raise AssertionError(f"unexpected SQLite upgrade and rollback versions: {versions}")
        dest.unlink()
        for cmd, run_env in commands:
            # A missing runtime library is a loader diagnostic before main.
            p = subprocess.run([*cmd, db], cwd=work, env=run_env, capture_output=True, timeout=30)
            if p.returncode == 0 or p.stdout or b"cannot load sqlite3" not in p.stderr:
                raise AssertionError((cmd, p.returncode, p.stdout, p.stderr))
    print("Original lock SHA-256", hashlib.sha256(original).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--project", type=Path, default=PROJECT)
    parser.add_argument("--target", choices=RELEASE_TARGETS)
    parser.add_argument("--sqlite-libraries", type=Path, nargs=2, metavar=("OLD", "NEW"),
                        help="two real shared libraries for an additional in-place upgrade and rollback")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="sunbit sqlite ") as tmp:
        root = Path(tmp)
        exercise(args.exe.resolve(), args.project.resolve(), root / "system", args.target, None)
        if args.sqlite_libraries:
            exercise(args.exe.resolve(), args.project.resolve(), root / "swap", args.target, args.sqlite_libraries)


if __name__ == "__main__":
    main()
