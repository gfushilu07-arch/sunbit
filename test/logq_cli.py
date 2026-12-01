"""Check logq through bit run and its standalone native executable."""
import argparse
import json
import os
import platform
from statistics import median
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import time
from tempfile import TemporaryDirectory

USAGE = b"usage: logq [--level VALUE] [--count] [FILE|-]\n"
EXAMPLE = Path(__file__).resolve().parents[1] / "examples" / "logq"


def check_release_target(binary, target):
    """Check the on-disk format and CPU independently of the build host."""
    if target.startswith("macos-"):
        arch = "x86_64" if target == "macos-x64" else "arm64"
        actual = subprocess.check_output(["/usr/bin/lipo", "-archs", binary], text=True).split()
        if actual != [arch]:
            raise SystemExit(f"{binary}: expected {arch}, found {' '.join(actual)}")
        return
    with binary.open("rb") as stream:
        header = stream.read(64)
        if target == "linux-x64":
            # ELF identification: 64-bit, little endian, current version.
            # Accept both a fixed-address executable and a PIE.
            if (len(header) == 64 and header.startswith(b"\x7fELF\x02\x01\x01")
                    and int.from_bytes(header[16:18], "little") in (2, 3)
                    and int.from_bytes(header[18:20], "little") == 62):  # EM_X86_64
                return
        elif target == "windows-x64" and len(header) == 64 and header.startswith(b"MZ"):
            # e_lfanew locates the PE signature, COFF header and optional header.
            stream.seek(int.from_bytes(header[60:64], "little"))
            pe = stream.read(26)
            characteristics = int.from_bytes(pe[22:24], "little")
            if (len(pe) == 26 and pe.startswith(b"PE\0\0")
                    and int.from_bytes(pe[4:6], "little") == 0x8664  # IMAGE_FILE_MACHINE_AMD64
                    and characteristics & 0x0002 and not characteristics & 0x2000  # executable, not DLL
                    and int.from_bytes(pe[20:22], "little") >= 2  # optional header contains its magic
                    and int.from_bytes(pe[24:26], "little") == 0x20b):  # PE32+
                return
    raise SystemExit(f"{binary}: expected a {target} executable")


def exercise(command, cwd, env):
    def expect(args=(), data=b"", out=b"", code=0, error=b"", prefix=False, stdin=None):
        result = subprocess.run([*command, *args], cwd=cwd, env=env, input=data if stdin is None else None,
                                stdin=stdin, capture_output=True, timeout=60)
        matches = result.stderr.startswith(error) if prefix else result.stderr == error
        assert (result.returncode, result.stdout, matches) == (code, out, True), (
            args, result.returncode, result.stdout[:300], result.stderr[:300])
        return 1

    checks = 0
    info = b'{ "msg":"ready", "level":"info" }'
    alert = b'{"level":"err\\u006fr","msg":"disk"}'
    lines = info + b"\r\n" + alert
    checks += expect(data=lines, out=info + b"\n" + alert + b"\n")
    checks += expect(["--level", "error", "-"], lines, out=alert + b"\n")
    checks += expect(["--count", "--level", "error"], lines, out=b"1\n")
    checks += expect(["--count"], out=b"0\n")
    checks += expect(["--help"], out=USAGE)
    for args in (["--level"], ["--level", "--count"], ["--other"], ["a", "b"]):
        checks += expect(args, code=2, error=USAGE)
    checks += expect(["absent.log"], code=1, error=b"absent.log: ", prefix=True)
    for bad in (b"", b"{", b"42", b"null", b'{"x":"\xff"}', b'{"x":"\xed\xa0\x80"}', b'{"x":"\xf0\x90"}'):
        data = info + b"\n" + bad + b"\n"
        checks += expect(data=data, code=1, out=info + b"\n", error=b"stdin:2: ", prefix=True)
        checks += expect(["--count"], data, code=1, error=b"stdin:2: ", prefix=True)
    if os.name == "posix":
        # Keep the writer open. The incomplete last line ends in a read error
        # (EAGAIN) even though its bytes would make a valid JSON object.
        for flags, expected in (([], info + b"\n"), (["--count"], b"")):
            rd, wr = os.pipe()
            try:
                os.set_blocking(rd, False)
                os.write(wr, info + b"\n" + info)
                checks += expect(flags, stdin=rd, code=1, out=expected, error=b"stdin: cannot read input\n")
            finally:
                os.close(rd)
                os.close(wr)
        # A downstream command such as head can finish before logq. Keep
        # the inherited POSIX pipe behavior in both execution modes.
        rd, wr = os.pipe()
        os.close(rd)
        previous = signal.signal(signal.SIGPIPE, signal.SIG_IGN)
        try:
            for restore, status, error in ((True, -signal.SIGPIPE, b""),
                                           (False, 1, b"stdout: cannot write output\n")):
                result = subprocess.run([*command, "--help"], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                        stdout=wr, stderr=subprocess.PIPE, restore_signals=restore, timeout=60)
                assert (result.returncode, result.stderr) == (status, error), result
                checks += 1
        finally:
            signal.signal(signal.SIGPIPE, previous)
            os.close(wr)
    # A read-only file is a valid inherited handle, but cannot accept output.
    sink = cwd / "read-only-sink"
    sink.touch()
    for flags, data in ((["--help"], b""), (["--count"], info), ([], info)):
        with sink.open("rb") as out:
            result = subprocess.run([*command, *flags], cwd=cwd, env=env, input=data,
                                    stdout=out, stderr=subprocess.PIPE, timeout=60)
        assert result.returncode == 1 and result.stderr == b"stdout: cannot write output\n", result
        checks += 1
    duplicate = b'{"level":"a","level":"b"}'
    mixed = duplicate + b'\n{}\n{"level":null}\n{"level":2}\n{"level":"A"}\n'
    checks += expect(["--level", "a"], mixed, out=duplicate + b"\n")
    checks += expect(["--level", "b", "--count"], mixed, out=b"0\n")

    # Put CR at the last byte of the first read, and split a UTF-8 sequence
    # between subsequent reads. Keep a line spanning multiple reads as well.
    def record(payload):
        return b'{"msg":"' + payload + b'"}'
    first = record(b"a" * (65535 - len(record(b""))))
    second = record(b"b" * (65534 - len(b'{"msg":"')) + "🦆�".encode() + b"c" * 70000)
    path = cwd / "input log.jsonl"
    path.write_bytes(first + b"\r\n" + second + b"\n" + info)
    checks += expect([path.name], out=first + b"\n" + second + b"\n" + info + b"\n")
    checks += expect(["--count", path.name], out=b"3\n")
    path.write_bytes(info + b'\n{"x":"\x80"}')
    checks += expect([path.name], out=info + b"\n", code=1, error=path.name.encode() + b":2: ", prefix=True)
    path.write_bytes(b"")
    checks += expect([path.name, "--count"], out=b"0\n")
    return checks


def measure(exe, native, cwd):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
    from toolchain import RunResult, run_measured

    def run(args):
        if not sys.platform.startswith("linux"):
            return run_measured(native, args)
        # GNU time forks the measured child from a small native process. A
        # direct wait4 from Python on Linux can include the spawning Python
        # process's resident high-water mark, hiding growth in a small CLI.
        timer = shutil.which("time")
        if not timer:
            raise RuntimeError("Linux RSS measurement requires GNU time on PATH")
        report = cwd / "rss-kib"
        start = time.perf_counter()
        proc = subprocess.run([timer, "-f", "%M", "-o", report, native, *args],
                              capture_output=True, text=True, timeout=120)
        elapsed = (time.perf_counter() - start) * 1000
        return RunResult(ms=elapsed, peak=int(report.read_text()) * 1024,
                         out=proc.stdout.strip(), err=proc.stderr.strip(), code=proc.returncode)

    # One match in each thousand fixed-width records. Both output contracts
    # can be checked exactly without buffering the input in the test driver.
    info = b'{"level":"info","msg":"0123456789"}\n'
    warn = info.replace(b"info", b"warn")
    batch = info * 999 + warn
    samples = []
    for lines in (10_000, 1_000_000):
        path = cwd / "memory.jsonl"
        with path.open("wb") as output:
            for _ in range(lines // 1000):
                output.write(batch)
        for mode, flags, expected in (("count", ["--count"], str(lines)),
                                      ("filter", ["--level", "warn"], (warn * (lines // 1000)).decode().strip())):
            for _ in range(3):
                result = run([*flags, path])
                assert result.code == 0 and result.peak > 0 and result.out == expected and not result.err
                samples.append(dict(mode=mode, lines=lines, peak_bytes=result.peak, elapsed_ms=round(result.ms, 1)))
    version = subprocess.check_output([exe, "version"], text=True).strip()
    print(json.dumps(dict(platform=platform.platform(), compiler=version, optimization="-O2",
                          chunk_bytes=65536, max_line_bytes=len(info) - 1, samples=samples), indent=2))
    if sys.platform.startswith("linux"):
        for mode in ("count", "filter"):
            def rss(lines):
                return median(r["peak_bytes"] for r in samples if r["mode"] == mode and r["lines"] == lines)
            assert rss(1_000_000) - rss(10_000) <= 16 * 1024 * 1024, mode


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True, type=Path)
    parser.add_argument("--project", type=Path, default=EXAMPLE, help="the logq source directory")
    parser.add_argument("--native", type=Path, help="also exercise a prebuilt logq from a release")
    targets = parser.add_mutually_exclusive_group()
    targets.add_argument("--release-platform", choices=("linux-x64", "windows-x64", "macos-x64", "macos-arm64"),
                         help="verify the target of the compiler and both versions of logq")
    targets.add_argument("--macos-arch", choices=("x86_64", "arm64"), help="macOS CPU to verify")
    parser.add_argument("--measure", action="store_true", help="measure native peak RSS on two input sizes")
    args = parser.parse_args()
    exe = args.exe.resolve()
    target = args.release_platform or {"x86_64": "macos-x64", "arm64": "macos-arm64"}.get(args.macos_arch)
    if target:
        check_release_target(exe, target)
        if args.native:
            check_release_target(args.native, target)
    with TemporaryDirectory(prefix="sunbit logq ") as temp:
        root = Path(temp)
        project = root / "outside workspace"
        shutil.copytree(args.project, project)
        main_file = project / "main.goose"
        build_env = {**os.environ, "SUNBIT_HOME": str(root / "build cache")}
        count = exercise([exe, "run", main_file, "--"], root, build_env)
        native = root / ("logq.exe" if os.name == "nt" else "logq")
        subprocess.run([exe, "build", "-O2", "-o", native, main_file], cwd=root, env=build_env, check=True, timeout=120)
        if target:
            check_release_target(native, target)
        deployed = root / "deployed"
        deployed.mkdir()
        standalone = deployed / native.name
        shutil.move(native, standalone)
        runtime_env = {k: v for k, v in os.environ.items()
                       if not k.startswith(("GOOSE_", "SUNBIT_"))}
        runtime_env["PATH"] = ""
        count += exercise([standalone], deployed, runtime_env)
        if args.measure:
            measure(exe, standalone, deployed)
        if args.native:
            shutil.copy2(args.native, standalone)
            count += exercise([standalone], deployed, runtime_env)
        print(f"logq: {count} CLI checks passed")


if __name__ == "__main__":
    main()
