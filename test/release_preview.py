"""Contracts exercised with the unpacked Sunbit preview, outside its source tree."""
import hashlib
from pathlib import Path
import sys
import tarfile
import zipfile

from release_target import check_release_target, standalone_environment

HERE = Path(__file__).resolve().parent
# From the accepted run 48226504386. Verify before extracting or executing.
PREVIOUS = {
    "windows-x64": "9d140cb6ceebdb42312b38a8fb3a7a8f53b54f31942bb9bd5a0251d84560ba61",
    "linux-x64": "93618ce72c30110ddab97381a43becdda8654301c52bcd308764b76edffd63f0",
    "macos-arm64": "4ce5d53306b6eb6404daf8bbcfb19312a4f17912596fb3fce30eeab4f895c5b4",
    "macos-x64": "aa737d708a65e31b94108ba18f4477f71e7d47fd42afcc87b5ab2f3d63a1932d",
}


def previous_package(archive, work, target):
    folder = "sunbit-snapshot-9e1eecd-" + target
    ext = ".zip" if target == "windows-x64" else ".tar.gz"
    if archive.name != folder + ext:
        raise ValueError(f"expected previous {target} archive, got {archive.name}")
    with archive.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != PREVIOUS[target]:
            raise ValueError(f"{archive.name}: digest differs from accepted rollback toolchain")
        if ext == ".zip":
            with zipfile.ZipFile(stream) as z:
                z.extractall(work)
        else:
            stream.seek(0)
            with tarfile.open(fileobj=stream, mode="r:gz") as t:
                t.extractall(work, filter="data")
    return work / folder


def check_preview(bit, work, env, target, run):
    fixture = HERE / "codegen/async_bundle_cleanup.goose"
    expected = (HERE / "expected/async_bundle_cleanup.out").read_bytes()
    for level in ("-O0", "-O2"):
        jit = run([bit, "run", level, fixture], work, env)
        app = work / ("bundle-" + level[1:] + bit.suffix)
        run([bit, "build", level, "-o", app, fixture], work, env)
        check_release_target(app, target)
        native = run([app], work, standalone_environment())
        for result in (jit, native):
            if result.stdout != expected or result.stderr:
                raise ValueError(f"{level} bundle cleanup differs: {result}")
    print("Bundle cleanup: JIT and native at -O0 and -O2 matched normal, early and cancelled closes", flush=True)
    # Run the protocol client in its own process with the same clean package environment.
    result = run([sys.executable, HERE / "project_lsp.py", "--exe", bit, "--trial-only"], work, env)
    if result.stdout.splitlines() != [b"Sunbit project LSP checks passed"] or result.stderr:
        raise ValueError(f"missing packaged CLI/LSP result: {result}")
    print("CLI/LSP: project, manifest, lock and resource diagnostics matched in UTF-8 and UTF-16", flush=True)


def check_parallel_sumcheck(app, assets, work, env, expected, run):
    result = run([app, "--jobs", "4", assets / "SHA256SUMS"], work, env)
    if result.stdout.splitlines() != expected or result.stderr:
        raise ValueError(f"parallel candidate checksums differ: {result}")
    folder = work / "damaged input"
    folder.mkdir()
    (folder / "first").write_bytes(b"a")
    (folder / "second").write_bytes(b"b")
    digest = hashlib.sha256(b"b").hexdigest()
    manifest = folder / "SHA256SUMS"
    manifest.write_text(f"{digest}  first\n{digest}  second\n", encoding="ascii")
    result = run([app, "--jobs", "4", manifest], work, env, expected_code=1)
    if result.stdout.splitlines() != [b"first: FAILED", b"second: OK"] or result.stderr:
        raise ValueError(f"parallel mismatch handling differs: {result}")
    print("sumcheck --jobs 4: all eight downloads verified in order; corrupt then intact returned exit 1", flush=True)
