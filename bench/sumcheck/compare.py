"""Measure sumcheck's ordered worker pool against its production serial path."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import random
import shutil
import statistics
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import toolchain as tc

MIB = 1024 * 1024
LAYOUTS = {"one": (1, 8 * MIB), "large": (8, 4 * MIB), "small": (1024, 1024)}
HELP = b"usage: sumcheck [--jobs N] [--only NAME] [MANIFEST]\n"


def dataset(directory, count, size):
    """Write distinct deterministic file contents, keeping at most 1 MiB of payload in Python."""
    directory.mkdir()
    manifest = bytearray()
    expected = bytearray()
    for i in range(count):
        name = f"asset-{i:04d}.bin"
        digest = hashlib.sha256()
        with (directory / name).open("wb") as stream:
            for offset in range(0, size, MIB):
                seed = f"sumcheck-v1/{size}/{i}/{offset}".encode()
                chunk = hashlib.shake_256(seed).digest(min(MIB, size - offset))
                stream.write(chunk)
                digest.update(chunk)
        manifest.extend(f"{digest.hexdigest()}  {name}\n".encode())
        expected.extend(f"{name}: OK\n".encode())
    path = directory / "SHA256SUMS"
    path.write_bytes(manifest)
    return path, bytes(expected), hashlib.sha256(manifest).hexdigest()


def benchmark_env(root):
    # Use the selected bit's own runtime, stdlib and TinyCC files. Retain
    # GOOSE_CC because the selected native compiler is recorded in the report.
    env = {k: v for k, v in os.environ.items()
           if k.upper() == "GOOSE_CC" or not k.upper().startswith(("GOOSE_", "SUNBIT_"))}
    env.update(SUNBIT_HOME=str(root / "cache"), GOOSE_HOME=str(root / "cache"))
    return env


def prepare(bit, root, env):
    project = ROOT / "examples/sumcheck"
    lock = (project / "bit.lock").read_bytes()
    programs = {}
    for variant in ("production", "pool-control"):
        src = root / variant
        src.mkdir()
        for name in ("bit.project", "bit.lock", "main.goose"):
            shutil.copyfile(project / name, src / name)
        if variant == "pool-control":
            # Only this temporary copy routes jobs=1 through submit's normal queue.
            # Guard against silently measuring the serial path if submit changes.
            path = src / "main.goose"
            source = path.read_bytes()
            guard = b"if jobs == 1 {"
            if source.count(guard) != 1:
                raise ValueError("sumcheck serial guard changed; inspect the one-worker control")
            path.write_bytes(source.replace(guard, b"if jobs == 0 {"))
        options = ["--project", src / "bit.project", "--locked", "--offline", "-O2"]
        app = src / ("sumcheck" + tc.EXE_SUFFIX)
        subprocess.run([bit, "build", *options, "-o", app], env=env, check=True, stdout=sys.stderr)
        programs["native", variant] = [app]
        programs["jit", variant] = [bit, "run", *options, "--"]
        if (src / "bit.lock").read_bytes() != lock:
            raise ValueError("building changed the original lock")
    return programs


def measure(command, args, expected, directory, env):
    exe, *prefix = command
    trial = tc.run_measured(exe, [*prefix, *args], output_dir=directory, env=env)
    stdout = (directory / (exe.name + ".stdout")).read_bytes()
    stderr = (directory / (exe.name + ".stderr")).read_bytes()
    if trial.code or stderr or stdout != expected or trial.peak <= 0 or trial.ms <= 0:
        raise RuntimeError(f"{[*command, *args]}: exit={trial.code}, peak={trial.peak}, "
                           f"output matches={stdout == expected}, stderr={stderr[:1000]!r}")
    return [round(trial.ms, 3), trial.peak]


def check_mismatch(programs, root, env):
    # Checking only valid files could time a verifier that always prints OK.
    directory = root / "integrity control"
    path, expected, _ = dataset(directory, 2, 1024)
    first = directory / "asset-0000.bin"
    content = bytearray(first.read_bytes())
    content[0] ^= 1
    first.write_bytes(content)
    expected = expected.replace(b"asset-0000.bin: OK", b"asset-0000.bin: FAILED")
    for (_, variant), command in programs.items():
        for jobs in ([1] if variant == "pool-control" else [1, 2, 4]):
            result = subprocess.run([*command, "--jobs", str(jobs), path], env=env,
                                    capture_output=True, timeout=120)
            if (result.returncode, result.stdout, result.stderr) != (1, expected, b""):
                raise ValueError(f"corrupt input accepted or misreported by {command} --jobs {jobs}: {result}")


def compare(bit, root, runs):
    project = ROOT / "examples/sumcheck"
    env = benchmark_env(root)
    programs = prepare(bit, root, env)
    report = dict(platform=platform.platform(), cpu=tc.cpu_name(), logical_cpus=os.cpu_count(),
                  ram_bytes=tc.ram_bytes(), compiler=subprocess.check_output([bit, "version"], env=env, text=True).strip(),
                  native_compiler=subprocess.check_output([bit, "toolchain"], env=env, text=True).splitlines()[0].strip(),
                  optimization="-O2", runs=runs, warmups_per_case=1, order_seed=11,
                  source_sha256={f: hashlib.sha256((project / f).read_bytes()).hexdigest()
                                 for f in ("main.goose", "bit.project", "bit.lock")},
                  sample_units=["elapsed_ms", "peak_bytes"], workloads={})
    rng = random.Random(11)
    for name, (count, size) in {"startup": (0, 0), **LAYOUTS}.items():
        if count:
            path, expected, manifest_hash = dataset(root / name, count, size)
        else:
            expected, manifest_hash = HELP, None
        cases = {}
        for backend in ("native", "jit"):
            if not count:
                cases[backend] = (programs[backend, "production"], ["--help"])
                continue
            for label, variant, jobs in (("serial", "production", 1), ("pool1", "pool-control", 1),
                                         ("jobs2", "production", 2), ("jobs4", "production", 4)):
                cases[f"{backend}_{label}"] = (programs[backend, variant], ["--jobs", jobs, path])
        order = list(cases)
        rng.shuffle(order)
        samples = {key: [] for key in cases}
        for key in order:
            measure(*cases[key], expected, root, env)
        # With eight cases and eight measured rounds every case visits every position.
        for i in range(runs):
            for key in order:
                samples[key].append(measure(*cases[key], expected, root, env))
            order = order[1:] + order[:1]
        rows = {}
        for key, values in samples.items():
            times, peaks = zip(*values)
            ms = statistics.median(times)
            rows[key] = dict(median_ms=round(ms, 3), min_ms=min(times), max_ms=max(times),
                             median_peak_bytes=int(statistics.median(peaks)), max_peak_bytes=max(peaks),
                             samples=values)
            if count:
                rows[key].update(mib_s=round(count * size * 1000 / MIB / ms, 2),
                                 files_s=round(count * 1000 / ms, 2))
        report["workloads"][name] = dict(files=count, bytes_per_file=size, manifest_sha256=manifest_hash,
                                         stdout_sha256=hashlib.sha256(expected).hexdigest(), cases=rows)
        print(f"{name}: {len(cases)} cases, {runs} verified samples each", file=sys.stderr, flush=True)
    check_mismatch(programs, root, env)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--runs", type=int, default=8)
    parser.add_argument("--work-dir", type=Path, help="parent directory for temporary files on the volume to measure")
    args = parser.parse_args()
    if args.runs < 2:
        parser.error("at least two measured rounds required")
    with tempfile.TemporaryDirectory(dir=args.work_dir, prefix="sumcheck-bench-") as tmp:
        data = compare(args.exe.resolve(), Path(tmp).resolve(), args.runs)
    print(json.dumps(data, ensure_ascii=False, indent=2))
