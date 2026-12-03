"""Exercise Sunbit project selection from outside the example source trees."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from packidx_cli import EXE_SUFFIX, make_index, run as run_process

EXAMPLES = Path(__file__).resolve().parents[1] / "examples"


def check_execution(bit, work, manifest, cases, env):
    project = manifest.parent
    commands = [
        (work, [bit, "run", project / "main.goose", "--"]),
        (work, [bit, "run", "--project", manifest, "--"]),
        (project, [bit, "run", "--"]),
    ]
    for label, cwd, args in (("file", work, [project / "main.goose"]),
                             ("explicit", work, ["--project", manifest]),
                             ("implicit", project, [])):
        binary = f"{project.name}-{label}{EXE_SUFFIX}"
        run_process([bit, "build", *args, "-o", binary], cwd=cwd, env=env)
        commands.append((work, [cwd / binary]))
    for cwd, command in commands:
        for args, status, expected in cases:
            # Both source selection and the application's data path are relative
            # to real directories, and only the second one follows the caller.
            relative = [os.path.relpath(arg, cwd) if isinstance(arg, Path) else arg for arg in args]
            result = run_process([*command, *relative], cwd=cwd, env=env, code=status)
            assert (result.stdout, result.stderr) == (expected, b""), (command, result)


def check(bit, work):
    env = {**os.environ, "SUNBIT_HOME": str(work / "cache")}

    def run(*args, status=0):
        proc = subprocess.run([bit, *args], cwd=work, capture_output=True, text=True,
                              encoding="utf-8", env=env)
        assert proc.returncode == status, (args, proc.returncode, proc.stdout, proc.stderr)
        return proc

    def manifest(name):
        return f'format = 1;\nname = "{name}";\nentry = "main.goose";\n'

    def example(name, paths=""):
        root = work / f"{name} project"
        shutil.copytree(EXAMPLES / name, root, ignore=shutil.ignore_patterns("bit.lock", ".bit.lock.guard"))
        path = root / "bit.project"
        config = manifest(name) + paths
        path.write_text(config, encoding="utf-8")
        missing = run("check", "--project", path, status=1)
        assert "bit.lock" in missing.stderr and "run bit lock" in missing.stderr, missing
        run("lock", "--offline", "--project", path)
        run("check", "--offline", "--project", path.relative_to(work))
        run_process([bit, "check", "--offline"], cwd=root, env=env)
        run("check", "--offline", root / "main.goose")
        return root, path, config

    _, logq, _ = example("logq")
    records = work / "input.jsonl"
    records.write_bytes(b'{"level":"ok"}\n{"level":"ok"}\n')
    check_execution(bit, work, logq, [(["--count", records], 0, b"2\n")], env)
    root, path, config = example("packidx", 'paths = [["packindex", "packindex"], ["unused", "missing"]];\n')
    index, offsets = make_index(work, "sha1", env)
    oid, offset = next(iter(offsets.items()))
    check_execution(bit, work, path, [([index, oid], 0, offset + b"\n"),
                                     ([index, "0" * 40], 1, b"-\n")], env)

    child = root / "subdirectory"
    child.mkdir()
    missing = run_process([bit, "check"], cwd=child, env=env, code=1)
    assert b"bit.project" in missing.stderr, missing
    # Supplying a file always selects file mode, even beside a broken manifest.
    path.write_text("malformed!", encoding="utf-8")
    run_process([bit, "check", "main.goose"], cwd=root, env=env)

    # The example originally declared the same path in its entry file. Now
    # only the manifest knows that its package lives outside the source tree.
    entry = root / "main.goose"
    original = entry.read_text(encoding="utf-8")
    assert 'import packindex from "./packindex";' in original
    entry.write_text(original.replace(' from "./packindex"', ''), encoding="utf-8")
    (root / "packindex").rename(work / "package source")
    config = config.replace('"packindex", "packindex"', '"packindex", "../package source"')
    path.write_text(config, encoding="utf-8")
    stale = run("check", "--project", path, status=1)
    assert "stale" in stale.stderr and "packindex" in stale.stderr, stale
    run("lock", "--project", path)
    run("check", "--roundtrip", "--project", path)
    mixed = run("check", "--project", path, entry, status=1)
    assert "--project" in mixed.stderr and "input files" in mixed.stderr, mixed

    def invalid(contents, message, file, line=None):
        path.write_text(contents, encoding="utf-8")
        result = run("check", "--project", path, "--diagnostics", "json", status=1)
        diagnostics = json.loads(result.stdout)
        assert any(message in d["message"] and Path(d["file"]).resolve() == file.resolve()
                   and (line is None or d.get("line") == line) for d in diagnostics), diagnostics

    entry.write_text(original, encoding="utf-8")
    invalid(config, path.as_posix() + ":4", entry, 2)
    invalid(config.replace("main.goose", "absent.goose"), "absent.goose", path, 3)
    invalid(config.replace('["unused", "missing"]', '\n["packindex", "missing"]'),
            "duplicate package", path, 5)
    invalid(config.replace('"unused"', '"if"'), "invalid import name", path, 4)
    invalid(config.replace('format = 1', 'format = 3'), "format", path, 1)
    invalid(config.replace('name = "packidx";', ''), "missing project key name", path)
    invalid(config + 'entry = "extra";\n', "given twice", path, 5)
    invalid(config + '\0ignored = 0;', "NUL", path, 5)

    # Verify a transitive requirement relative to its own directory, including
    # its diagnostic when only the manifest (not the root source) declares it.
    (root / "modules").mkdir()
    entry.write_text("import .modules.reader;\nfn main() {}\n", encoding="utf-8")
    module = root / "modules/reader.goose"
    module.write_text('import packindex from "../../package source";\n', encoding="utf-8")
    path.write_text(config, encoding="utf-8")
    run("check", "--project", path)
    module.write_text('import packindex from "./other";\n', encoding="utf-8")
    invalid(config, path.as_posix() + ":4", module, 1)

    git_source = work / "git package"
    git_source.mkdir()
    (git_source / "greet.goose").write_text("namespace greet;\nfn value() -> i64 { return 19; }\n",
                                            encoding="utf-8")
    for args in (["init", "-q"], ["add", "greet.goose"],
                 ["-c", "user.name=Test", "-c", "user.email=test@example.org", "commit", "-qm", "library"],
                 ["tag", "edition@1"]):
        run_process(["git", *args], cwd=git_source, env=env)
    url = git_source.as_uri()
    entry.write_text("import greet;\nfn main() { print(greet::value()); }\n", encoding="utf-8")
    git_config = manifest("gitapp") + f'git = [["greet", "{url}", "edition@1"]];\n'
    path.write_text(git_config, encoding="utf-8")
    missing = run("check", "--project", path, "--offline", status=1)
    assert "stale" in missing.stderr, missing
    run("lock", "--project", path)
    assert run("run", "--project", path).stdout == "19\n"
    assert run("run", "--project", path, "--offline").stdout == "19\n"
    invalid(git_config + 'paths = [["greet", "dep"]];', "duplicate package", path, 5)
    invalid(git_config.replace(url, "https://user:sample@example.invalid/lib"),
            "credential helper", path, 4)
    invalid(git_config.replace(', "edition@1"', ''), "git entries", path, 4)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        check(args.exe.resolve(), Path(tmp).resolve())
    print("Sunbit project CLI checks passed")
