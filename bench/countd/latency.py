"""Compare native countd revisions under a fixed number of loopback clients."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "test"))
from countd_service import request, server
from release_target import standalone_environment

SERIAL_REV = "27c2bea43276b1398a1dcac2b99ebae0a1c30df9"
# The equivalence of an exported baseline must also be checkable without Git.
SERIAL_FILES = {
    "bit.project": "3533c199333e6065e4930391d81795fdafdbd85cb092090bd5649cdf256df06e",
    "bit.lock": "bb4893aaa66aa218b94caee6b75cc9577f296ec6966b256091ee47b0c65c2586",
    "main.goose": "fd077102693bdc75069c7cb948a15768da2b5d7f69cb8b72279a2c884745af9c",
}
FILES = ("bit.project", "bit.lock", "main.goose")
WARMUP = 32
SLOW_EVERY = 8
HOLD_MS = 25


def prepare_project(work, label, source, bit, env):
    project = work / label
    project.mkdir()
    hashes = {}
    for name in FILES:
        if source is None:
            data = subprocess.check_output(["git", "show", f"{SERIAL_REV}:examples/countd/{name}"], cwd=ROOT)
        else:
            data = (source / name).read_bytes()
        (project / name).write_bytes(data)
        hashes[name] = hashlib.sha256(data).hexdigest()
        if label == "serial" and hashes[name] != SERIAL_FILES[name]:
            raise ValueError(f"serial baseline {name} differs from {SERIAL_REV}")
    executable = project / ("countd" + bit.suffix)
    cache = str(project / "cache")
    subprocess.run([bit, "build", "-O2", "--locked", "--offline", "-o", executable], cwd=project,
                   env=dict(env, SUNBIT_HOME=cache, GOOSE_HOME=cache), check=True, timeout=120)
    for name in FILES:
        if hashlib.sha256((project / name).read_bytes()).hexdigest() != hashes[name]:
            raise ValueError(f"build changed {label}/{name}")
    return executable, hashes


def trial(executable, work, clients, requests, mixed):
    total = WARMUP + requests
    with server([executable, str(total)], work, standalone_environment()) as (process, address):
        def exchange(index):
            # Every eighth client request in the mixed profile delays its half-close.
            held = mixed and index % SLOW_EVERY == 0
            payload = b"x" * (32 + index % 993)

            def chunks():
                yield payload
                if held:
                    time.sleep(HOLD_MS / 1000)

            start = time.perf_counter_ns()
            request(address, chunks(), len(payload))
            return time.perf_counter_ns() - start

        with ThreadPoolExecutor(max_workers=clients) as pool:
            list(pool.map(exchange, range(WARMUP)))
            start = time.perf_counter_ns()
            samples = list(pool.map(exchange, range(requests)))
            wall_ns = time.perf_counter_ns() - start
        stdout, stderr = process.communicate(timeout=15)
        if (process.returncode, stdout.splitlines(), stderr) != (0, [f"STOP {total} 0".encode()], b""):
            raise ValueError(f"unexpected countd exit: {process.returncode}, {stdout!r}, {stderr!r}")
    fast = [ns for i, ns in enumerate(samples) if not mixed or i % SLOW_EVERY]
    slow = samples[::SLOW_EVERY] if mixed else []
    return dict(wall_ns=wall_ns, latency_ns=samples, stop=stdout.decode().strip(),
                requests_per_s=requests * 1e9 / wall_ns, fast_ms=percentiles(fast),
                held_ms=percentiles(slow) if slow else None)


def percentiles(samples):
    ordered = sorted(samples)
    return {f"p{p}": ordered[math.ceil(len(ordered) * p / 100) - 1] / 1e6 for p in (50, 95)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--project", type=Path, default=ROOT / "examples/countd")
    parser.add_argument("--serial-project", type=Path, help=f"offline copy of the serial project (default: git {SERIAL_REV[:8]})")
    parser.add_argument("--clients", type=int, default=4)
    parser.add_argument("--requests", type=int, default=256, help="measured requests per trial")
    parser.add_argument("--rounds", type=int, default=4, help="paired trials per profile")
    args = parser.parse_args()
    if args.clients < 1 or args.requests < 8 or args.rounds < 1:
        parser.error("require at least one client, eight requests and one round")
    if args.clients > args.requests:
        parser.error("--clients cannot exceed the number of measured requests")
    bit = args.exe.resolve()
    env = {k: v for k, v in os.environ.items() if not k.startswith(("GOOSE_", "SUNBIT_")) or k == "GOOSE_CC"}
    env["GIT_ALLOW_PROTOCOL"] = ""
    with tempfile.TemporaryDirectory(prefix="sunbit countd latency ") as directory:
        work = Path(directory)
        def identity(command):
            return subprocess.check_output([bit, command], cwd=work, env=env, text=True, timeout=30).splitlines()[0]
        report = dict(platform=platform.system(), os_release=platform.release(), machine=platform.machine(),
                      python=platform.python_version(), bit=identity("version"), compiler=identity("toolchain"),
                      optimization="-O2", clients=args.clients, requests=args.requests, rounds=args.rounds,
                      warmup=WARMUP, slow_every=SLOW_EVERY, hold_ms=HOLD_MS, sources={}, trials=[])
        programs = {}
        for label, source in (("serial", args.serial_project), ("concurrent", args.project)):
            programs[label], report["sources"][label] = prepare_project(work, label, source, bit, env)
        for name in ("bit.lock", "bit.project"):
            if report["sources"]["serial"][name] != report["sources"]["concurrent"][name]:
                raise ValueError(f"comparison requires identical {name}")
        for iteration in range(args.rounds):
            order = list(programs) if iteration % 2 == 0 else list(reversed(programs))
            for mixed in (False, True):
                for label in order:
                    row = trial(programs[label], work, args.clients, args.requests, mixed)
                    report["trials"].append(dict(round=iteration+1, profile="mixed" if mixed else "fast",
                                                 server=label, **row))
    args.output.write_text(json.dumps(report, separators=(",", ":"), allow_nan=False) + "\n", encoding="utf-8")
    for profile in ("fast", "mixed"):
        for label in programs:
            rows = [r for r in report["trials"] if r["profile"] == profile and r["server"] == label]
            rate = statistics.median(r["requests_per_s"] for r in rows)
            p95 = statistics.median(r["fast_ms"]["p95"] for r in rows)
            print(f"{profile} {label}: median {rate:.1f} requests/s, median fast p95 {p95:.3f} ms")


if __name__ == "__main__":
    main()
