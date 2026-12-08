"""Use the downloaded candidate as a project author on its target OS and CPU."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

from release_target import RELEASE_TARGETS, check_release_target, standalone_environment


def archive_name(version, target):
    ext = ".zip" if target == "windows-x64" else ".tar.gz"
    return f"sunbit-{version}-{target}{ext}"


def check_assets(assets, version):
    names = {archive_name(version, target) for target in RELEASE_TARGETS}
    names.update(f"logq-{version}-{target}" + (".exe" if target == "windows-x64" else "")
                 for target in RELEASE_TARGETS)
    checked = {}
    for row in (assets / "SHA256SUMS").read_text(encoding="ascii").splitlines():
        match = re.fullmatch(r"([a-f0-9]{64})  (.+)", row)
        if not match or match[2] not in names:
            raise ValueError(f"unexpected or duplicate candidate record: {row!r}")
        name = match[2]
        with (assets / name).open("rb") as stream:
            actual = hashlib.file_digest(stream, "sha256").hexdigest()
        if actual != match[1]:
            raise ValueError(f"{name}: checksum differs from SHA256SUMS")
        names.remove(name)
        checked[name] = actual
    if names:
        raise ValueError(f"assets missing from SHA256SUMS: {sorted(names)}")
    return checked


def run(argv, cwd, env, expected_code=0):
    result = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, timeout=180)
    if result.returncode != expected_code:
        raise RuntimeError(f"{argv}: exit {result.returncode}\n{result.stdout!r}\n{result.stderr!r}")
    return result


def check_selected_archive(app, assets, work, name, env):
    directory = work / "one download"
    directory.mkdir()
    shutil.copyfile(assets / "SHA256SUMS", directory / "SHA256SUMS")
    archive = directory / name
    shutil.copyfile(assets / name, archive)
    args = [app, "--only", name, "SHA256SUMS"]
    original = run(args, directory, env)
    if original.stdout.splitlines() != [f"{name}: OK".encode()] or original.stderr:
        raise ValueError(f"selected original: {original}")
    with archive.open("r+b") as stream:
        first = stream.read(1)[0]
        stream.seek(0)
        stream.write(bytes([first ^ 1]))
    damaged = run(args, directory, env, expected_code=1)
    if damaged.stdout.splitlines() != [f"{name}: FAILED".encode()] or damaged.stderr:
        raise ValueError(f"selected damaged copy: {damaged}")
    print(f"sumcheck --only: {name} OK; damaged copy FAILED (exit 1)", flush=True)


def exercise(package, work, assets, target, version, digests):
    suffix = ".exe" if target == "windows-x64" else ""
    bit = package / ("bit" + suffix)
    check_release_target(bit, target)
    logq_name = f"logq-{version}-{target}{suffix}"
    with (package / ("logq" + suffix)).open("rb") as packed:
        if hashlib.file_digest(packed, "sha256").hexdigest() != digests[logq_name]:
            raise ValueError(f"{logq_name}: downloaded executable differs from the copy in the archive")
    cache = work / "empty cache"
    env = {k: v for k, v in os.environ.items() if not k.startswith(("GOOSE_", "SUNBIT_"))}
    env.update(SUNBIT_HOME=str(cache), GOOSE_HOME=str(cache), GIT_ALLOW_PROTOCOL="file")
    if target == "windows-x64":
        env["GOOSE_CC"] = "msvc"
    identity = run([bit, "version"], work, env).stdout.decode().strip()
    if not identity.startswith(f"Sunbit {version} ("):
        raise ValueError(f"expected Sunbit {version}, got {identity}")
    print(identity, flush=True)
    project = work / "hello"
    run([bit, "init", project], work, env)
    lock = project / "bit.lock"
    original = lock.read_bytes()
    flags = ["--locked", "--offline"]
    run([bit, "check", *flags], project, env)
    hello = run([bit, "run", *flags], project, env)
    if hello.stdout.splitlines() != [b"Hello, Sunbit!"]:
        raise ValueError(f"unexpected new project output: {hello.stdout!r}")

    tests = project / "tests"
    tests.mkdir()
    # Exercise the example in the documentation that came in this archive.
    guide = (package / "docs/packages.md").read_text(encoding="utf-8")
    section = guide.partition("\n### Testing an application\n")[2]
    section = re.split(r"^#{1,3} ", section, maxsplit=1, flags=re.MULTILINE)[0]
    example = re.search(r"^```goose\n(.+?)^```[ \t]*$", section, re.MULTILINE | re.DOTALL)
    if not example:
        raise ValueError("docs/packages.md: missing Sunbit example under 'Testing an application'")
    # The last candidate before file selection remains replayable with its original contract.
    selection = version != "snapshot-b1050d5"
    paths = ["tests/arithmetic_test.goose"]
    if selection:
        paths.append("tests/second_test.goose")
        (project / paths[1]).write_text("fn main() { assert(3 * 3 == 9); }\n", encoding="utf-8")
    (project / paths[0]).write_text(example[1], encoding="utf-8")
    if selection:
        listed = run([bit, "test", *flags, "--list"], project, env)
        if listed.stdout.splitlines() != [p.encode() for p in paths] or listed.stderr:
            raise ValueError(f"unexpected test list: {listed}")
        missing = "tests/missing_test.goose"
        denied = run([bit, "test", *flags, paths[0], missing], project, env, expected_code=1)
        if denied.stdout or f"test entry not found: {missing}".encode() not in denied.stderr:
            raise ValueError(f"missing test selection: {denied}")
    for backend in ("--jit", "--native"):
        result = run([bit, "test", *flags, backend], project, env)
        expected = [f"ok {p}".encode() for p in paths] + [f"{len(paths)} passed, 0 failed".encode()]
        if result.stdout.splitlines() != expected:
            raise ValueError(f"{backend}: {result.stdout!r}")
        if selection:
            single = run([bit, "test", *flags, backend, paths[1]], project, env)
            if single.stdout.splitlines() != [f"ok {paths[1]}".encode(), b"1 passed, 0 failed"]:
                raise ValueError(f"{backend} single test: {single}")
    if selection:
        print("bit test: --list in order; suite 2 passed and selection 1 passed on JIT and native; missing exit 1",
              flush=True)
    standalone = work / "standalone"
    standalone.mkdir()
    hello_app = project / ("hello" + suffix)
    run([bit, "build", *flags, "-o", hello_app], project, env)
    hello_app = hello_app.rename(standalone / hello_app.name)
    check_release_target(hello_app, target)
    if lock.read_bytes() != original:
        raise ValueError("project lock changed during check, run, test or build")
    print("New project: Hello, Sunbit!; documented test passed on JIT and native", flush=True)

    source = package / "examples/sumcheck"
    original_lock = (source / "bit.lock").read_bytes()
    built = work / ("sumcheck" + suffix)
    run([bit, "build", *flags, "-O2", "-o", built], source, env)
    if (source / "bit.lock").read_bytes() != original_lock:
        raise ValueError("sumcheck lock changed during the offline build")
    app = built.rename(standalone / built.name)
    check_release_target(app, target)
    shutil.rmtree(cache)
    shutil.rmtree(package)
    shutil.rmtree(project)
    runtime_env = standalone_environment()
    native = run([hello_app], standalone, runtime_env)
    if native.stdout != hello.stdout or native.stderr:
        raise ValueError(f"relocated new project: {native.stdout!r}, {native.stderr!r}")
    result = run([app, assets / "SHA256SUMS"], standalone, runtime_env)
    expected = [f"{name}: OK".encode() for name in digests]
    if result.stdout.splitlines() != expected or result.stderr:
        raise ValueError(f"standalone sumcheck: {result.stdout!r}, {result.stderr!r}")
    print(result.stdout.decode().strip(), flush=True)
    if selection:
        check_selected_archive(app, assets, work, archive_name(version, target), runtime_env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", required=True, type=Path)
    parser.add_argument("--platform", required=True, choices=RELEASE_TARGETS)
    parser.add_argument("--version", required=True)
    args = parser.parse_args()
    assets = args.assets.resolve()
    digests = check_assets(assets, args.version)
    archive = assets / archive_name(args.version, args.platform)
    with tempfile.TemporaryDirectory(prefix="sunbit consumer ") as tmp:
        work = Path(tmp)
        if archive.suffix == ".zip":
            with zipfile.ZipFile(archive) as src:
                src.extractall(work)
        else:
            with tarfile.open(archive) as src:
                src.extractall(work, filter="data")
        package = work / f"sunbit-{args.version}-{args.platform}"
        exercise(package, work, assets, args.platform, args.version, digests)


if __name__ == "__main__":
    main()
