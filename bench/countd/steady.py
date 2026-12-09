"""Sample one idle, live countd process between batches of verified loopback requests."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "test"), str(ROOT / "scripts")]
from countd_service import PROJECT, request
from countd_stop import child, line, send
from release_target import standalone_environment
from toolchain import live_process_usage


def batch(address, normal):
    data = bytes(range(256))
    for i in range(normal):
        payload = data[:i % 257]
        request(address, [payload], len(payload))
    for size in (65537, 131072):
        request(address, [b"x" * size], 0xffffffff)
    start = time.monotonic()
    with socket.create_connection(address, timeout=15) as peer:
        peer.sendall(b"unfinished")
        if peer.recv(1) or time.monotonic() - start < 2.85:
            raise AssertionError("missing three-second deadline or unexpected reply")
    request(address, [b"after timeout"], 13)


def measure(cmd, root, env, batches, normal):
    event = "break" if os.name == "nt" else "terminate"
    with child(cmd, root, env, event) as proc:
        ready = line(proc.stdout)
        if not re.fullmatch(rb"READY [1-9][0-9]*", ready):
            raise RuntimeError(f"unexpected startup {ready!r}")
        address = ("127.0.0.1", int(ready.split()[1]))
        start = time.monotonic()
        samples = []
        accepted = failed = 0

        def snapshot(phase):
            time.sleep(0.1)  # allow the final close callback to run before measuring idle state
            samples.append(dict(phase=phase, accepted=accepted, failed=failed,
                                **live_process_usage(proc), seconds=round(time.monotonic() - start, 3)))

        snapshot("ready")
        for i in range(batches + 1):
            batch(address, normal)
            accepted += normal + 4  # two oversize replies, deadline, recovery probe
            failed += 3
            snapshot("warm" if i == 0 else f"batch-{i}")
        send(proc, event)
        out, err = proc.communicate(timeout=15)
        if (proc.returncode, out.splitlines(), err) != (0, [f"STOP {accepted} {failed}".encode()], b""):
            raise AssertionError((proc.returncode, out, err))
    return dict(pid=proc.pid, normal_per_batch=normal, oversize_bytes=[65537, 131072],
                timeouts_per_batch=1, recovery_probes_per_batch=1, batches_after_warmup=batches,
                samples=samples, shutdown=event, stdout=out.decode().strip(), exit_code=proc.returncode)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--project", type=Path, default=PROJECT, help="countd source directory to measure")
    parser.add_argument("--backend", choices=["both", "native", "jit"], default="both")
    parser.add_argument("--batches", type=int, help="measured batches per backend after one warm-up")
    parser.add_argument("--normal", type=int, help="ordinary requests per batch before rejections and timeout")
    parser.add_argument("--private-console", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if ((args.batches is not None and args.batches < 1) or
            (args.normal is not None and args.normal < 0)):
        parser.error("--batches must be positive and --normal nonnegative")
    if os.name == "nt" and not args.private_console:
        # Deliver Ctrl+Break only to our child group in an isolated console, even over SSH.
        result = subprocess.run([sys.executable, Path(__file__).resolve(), *sys.argv[1:], "--private-console"],
                                creationflags=subprocess.CREATE_NEW_CONSOLE,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        sys.stderr.buffer.write(result.stdout)
        result.check_returncode()
        return
    bit = args.exe.resolve()
    with tempfile.TemporaryDirectory(prefix="sunbit countd steady ") as tmp:
        root = Path(tmp)
        env = {k: v for k, v in os.environ.items()
               if k.upper() == "GOOSE_CC" or not k.upper().startswith(("GOOSE_", "SUNBIT_"))}
        env.update(SUNBIT_HOME=str(root / "cache"), GOOSE_HOME=str(root / "cache"))
        project = root / "source"
        project.mkdir()
        files = ("main.goose", "bit.project", "bit.lock")
        for name in files:
            shutil.copyfile(args.project / name, project / name)
        lock = (project / "bit.lock").read_bytes()
        opts = ["--project", project / "bit.project", "--locked", "--offline", "-O2"]

        def tool_info(command):
            return subprocess.check_output([bit, command], cwd=root, env=env, text=True, timeout=30).splitlines()[0]

        report = dict(platform=platform.platform(), machine=platform.machine(), python=platform.python_version(),
                      bit=tool_info("version"), native_compiler=tool_info("toolchain").strip(), optimization="-O2",
                      project_sha256={f: hashlib.sha256((project / f).read_bytes()).hexdigest() for f in files},
                      runs={})
        for backend, default_batches, default_normal in [("native", 8, 256), ("jit", 3, 32)]:
            if args.backend not in ("both", backend):
                continue
            if backend == "native":
                binary = root / ("countd" + bit.suffix)
                subprocess.run([bit, "build", *opts, "-o", binary], cwd=root, env=env, check=True, timeout=120)
                cmd, child_env = [binary], standalone_environment()
            else:
                cmd, child_env = [bit, "run", *opts, "--"], env
            report["runs"][backend] = measure(cmd, root, child_env, args.batches or default_batches,
                                              args.normal if args.normal is not None else default_normal)
        if (project / "bit.lock").read_bytes() != lock:
            raise AssertionError("offline workload changed its lock")
        with args.output.open("w", encoding="utf-8", newline="\n") as stream:
            json.dump(report, stream, indent=2)
            stream.write("\n")


if __name__ == "__main__":
    main()
