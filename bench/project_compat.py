"""Compare native logq and packidx using fixed application sources and two toolchains."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
from statistics import median
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT / "test"))
from packidx_cli import make_index
from toolchain import run_measured


def compare(old, new, examples, work):
    env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "GOOSE_", "SUNBIT_"))}
    env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file")
    index, offsets = make_index(work, "sha1", env)
    records = work / "records.jsonl"
    row = b'{"level":"info","msg":"0123456789"}\n'
    records.write_bytes(row * 1_000_000)
    queries = work / "queries"
    oid = sorted(offsets)[0]
    queries.write_bytes((oid.encode() + b"\n") * 100_000)
    inputs = [
        ("logq", ["--count", records], None, 1_000_000, b"1000000\n"),
        ("packidx", [index, "--stdin", "sha1"], queries, 100_000, (offsets[oid] + b"\n") * 100_000),
    ]
    rows = []
    for name, argv, stdin, count, expected in inputs:
        programs = []
        for label, bit in (("previous", old), ("candidate", new)):
            dest = work / label
            dest.mkdir(exist_ok=True)
            tool_env = dict(env, SUNBIT_HOME=str(dest / "cache"))
            exe = dest / (name + (".exe" if os.name == "nt" else ""))
            subprocess.run([bit, "build", "--offline", "-O2", examples / name / "main.goose", "-o", exe],
                           cwd=dest, env=tool_env, check=True, stdout=sys.stderr)
            programs.append((label, exe))
        samples = {label: [] for label, _ in programs}
        # Warm up once, then alternate the order of the two processes.
        for trial in range(6):
            for label, exe in (programs if trial % 2 == 0 else reversed(programs)):
                r = run_measured(exe, argv, stdin_path=stdin)
                assert (r.code, r.err) == (0, "") and r.peak > 0
                assert exe.with_suffix(exe.suffix + ".stdout").read_bytes() == expected
                assert not exe.with_suffix(exe.suffix + ".stderr").read_bytes()
                if trial:
                    samples[label].append((r.ms, r.peak))
        for label, values in samples.items():
            elapsed, memory = zip(*values)
            rows.append(dict(application=name, compiler=label, rows_per_second=round(1000 * count / median(elapsed)),
                             median_ms=round(median(elapsed), 3), median_peak_bytes=int(median(memory))))
    toolchains = []
    for bit in (old, new):
        version = subprocess.check_output([bit, "version"], env=env, text=True).strip()
        native = subprocess.check_output([bit, "toolchain"], env=env, text=True).splitlines()[0]
        toolchains.append(dict(version=version, native=native.strip()))
    return dict(platform=platform.platform(), toolchains=toolchains, optimization="-O2",
                samples_per_program=5, rows=rows,
                sha256={p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in (records, index, queries)})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for option in ("previous", "candidate", "examples"):
        parser.add_argument("--" + option, required=True, type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        result = compare(args.previous.resolve(), args.candidate.resolve(), args.examples.resolve(), Path(tmp).resolve())
    print(json.dumps(result, indent=2))
