"""Audit immutable project checkouts with a real nested Git submodule."""
import argparse
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def check(bit, work):
    env = {**os.environ, "SUNBIT_HOME": str(work / "cache"), "GIT_ALLOW_PROTOCOL": "file"}

    def run(cmd, cwd, code=0):
        proc = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, timeout=90)
        assert proc.returncode == code, (cmd, proc.returncode, proc.stdout, proc.stderr)
        return proc

    def git(cwd, *args):
        return run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.org", *args],
                   cwd).stdout.decode().strip()

    def repository(name):
        repo = work / name
        repo.mkdir()
        git(repo, "init", "-q", "--object-format=sha1")
        return repo

    def commit(repo):
        git(repo, "add", ".")
        git(repo, "commit", "-qm", "package")
        return git(repo, "rev-parse", "HEAD")

    leaf = repository("code")
    (leaf / ".gitignore").write_text("*.generated\n", encoding="utf-8")
    code = leaf / "code.goose"
    code.write_text("namespace helpers;\nfn answer() -> i64 { return 7; }\n", encoding="utf-8")
    commit(leaf)
    nested = repository("middle")
    git(nested, "submodule", "add", "-q", leaf.as_uri(), "nested")
    commit(nested)
    top = repository("top")
    git(top, "submodule", "add", "-q", nested.as_uri(), "sub")
    (top / "lib.goose").write_text("namespace lib;\nimport .sub.nested.code;\n"
                                   "fn answer() -> i64 { return helpers::answer(); }\n", encoding="utf-8")
    oid = commit(top)
    project = work / "app"
    project.mkdir()
    (project / "bit.project").write_text('format = 1; name = "app"; entry = "app.goose";\n'
                                          f'git = [["lib", "{top.as_uri()}", "{oid}"]];\n', encoding="utf-8")
    (project / "app.goose").write_text("import lib;\nfn main() { print(lib::answer()); }\n", encoding="utf-8")
    run([bit, "lock"], project)
    snapshot = (project / "bit.lock").read_bytes()
    assert run([bit, "run", "--locked", "--offline"], project).stdout == b"7\n"
    original, = (work / "cache/pkg/locked").glob(f"*/*/sha1/{oid}")

    # An ignored extra file in a nested submodule must be detected even
    # when the outer gitlink still matches. A repair preserves old readers.
    extra = original / "sub/nested/extra.generated"
    extra.write_text("unexpected input", encoding="utf-8")
    def repair():
        error = run([bit, "check", "--offline"], project, code=1)
        assert oid.encode() in error.stderr and b"bit fetch" in error.stderr, error
        run([bit, "fetch"], project)
        assert run([bit, "run", "--offline"], project).stdout == b"7\n"
        assert (project / "bit.lock").read_bytes() == snapshot
    repair()
    assert extra.is_file()
    repaired = original.with_name(oid + ".repair1")
    assert not (repaired / "sub/nested/extra.generated").exists()

    # A clean working tree at the wrong submodule commit is also invalid.
    code.write_text("namespace helpers;\nfn answer() -> i64 { return 8; }\n", encoding="utf-8")
    other = commit(leaf)
    sub = repaired / "sub/nested"
    git(sub, "fetch", "-q", "origin", other)
    git(sub, "checkout", "-q", "--detach", other)
    repair()
    assert git(sub, "rev-parse", "HEAD") == other
    repaired = original.with_name(oid + ".repair2")
    git(repaired, "submodule", "deinit", "-q", "-f", "--", "sub")
    repair()
    repaired = original.with_name(oid + ".repair3")
    (repaired / "lib.goose").write_text("namespace lib;\nfn answer() -> i64 { return 9; }\n", encoding="utf-8")
    repair()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        check(args.exe.resolve(), Path(tmp).resolve())
    print("Sunbit recursive cache integrity checks passed")
