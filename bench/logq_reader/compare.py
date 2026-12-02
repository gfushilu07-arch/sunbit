"""Compare the two file readers in the real logq CLI using one Sunbit compiler."""
import argparse
import json
import os
from pathlib import Path
import platform
import shutil
from statistics import median
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from toolchain import RunResult, run_measured


def build(bit, cc, directory, scoped):
    directory.mkdir()
    src = directory / "src"
    shutil.copytree(ROOT / "examples/logq", src)
    generated = directory / "logq.c"
    command = [bit, "-O2", "--standalone", "-o", generated]
    if scoped:
        shutil.copyfile(HERE / "input.goose", src / "input.goose")
        command += ["--include", HERE / "reader.h"]
    subprocess.run([*command, src / "main.goose"], check=True)
    libs = [] if os.name == "nt" else ["-lm", "-pthread"]
    if sys.platform.startswith("linux"):
        libs.append("-ldl")
    binaries = []
    for name, flags in (("logq-traced", ["-include", HERE / "trace.h"]), ("logq", [])):
        binary = directory / (name + (".exe" if os.name == "nt" else ""))
        subprocess.run([cc, "-std=gnu11", "-O2", *flags, generated, "-o", binary, *libs], check=True)
        binaries.append(binary)
    return binaries


def timed(binary, args, directory):
    if not sys.platform.startswith("linux"):
        return run_measured(binary, args)
    # On Linux avoid attributing the spawning Python process's RSS to logq.
    report = directory / "peak-kib"
    start = perf_counter()
    r = subprocess.run(["/usr/bin/time", "-f", "%M", "-o", report, binary, *args],
                       capture_output=True, text=True, timeout=120)
    peak = int(report.read_text().splitlines()[-1]) * 1024
    return RunResult(ms=(perf_counter() - start) * 1000, peak=peak,
                     out=r.stdout.strip(), err=r.stderr.strip(), code=r.returncode)


def compare(bit, cc, root, repeats):
    variants = {name: build(bit, cc, root / name, name == "scoped") for name in ("range", "scoped")}
    record = b'{"level":"info","msg":"0123456789"}\n'
    count = 100_000
    normal = root / "records.jsonl"
    normal.write_bytes(record * count)
    bad = root / "bad.jsonl"
    bad.write_bytes(record + b'{\n')
    tail = root / "tail.jsonl"
    tail.write_bytes(record * 2000 + b'42')
    empty = root / "empty.jsonl"
    empty.touch()
    missing = root / "missing.jsonl"
    folder = root / "directory"
    folder.mkdir()

    def diagnostic(path, message):
        return os.fsencode(path) + message

    blocks = (normal.stat().st_size + 65535) // 65536
    tail_blocks = (tail.stat().st_size + 65535) // 65536
    cases = [
        ("count", ["--count", normal], 0, f"{count}\n".encode(), b"", (blocks + 1, 1)),
        ("empty", ["--count", empty], 0, b"0\n", b"", (1, 1)),
        ("bad", [bad], 1, record, diagnostic(bad, b":2: json: expected a key at byte 1\n"), (1, 1)),
        ("bad-final-line", ["--count", tail], 1, b"", diagnostic(tail, b":2001: expected a JSON object\n"), (tail_blocks + 1, 1)),
        ("missing", [missing], 1, b"", diagnostic(missing, b": cannot read file\n"), (0, 0)),
        ("directory", [folder], 1, b"", diagnostic(folder, b": cannot read file\n"), None),
    ]
    report = root / "trace"
    rows = []
    for case, args, code, out, err, counts in cases:
        rows_by_name = {}
        for i, (name, (traced, _)) in enumerate(variants.items()):
            report.unlink(missing_ok=True)
            proc = subprocess.run([traced, *args], cwd=root, capture_output=True, timeout=120,
                                  env={**os.environ, "BIT_READER_TRACE": report.name})
            assert (proc.returncode, proc.stdout, proc.stderr) == (code, out, err), (case, name, proc)
            attempts, opened, closed = map(int, report.read_text().split())
            assert closed == opened, (case, name, opened, closed)
            if counts is not None:
                assert opened == counts[i] and attempts == max(1, counts[i]), (case, name, attempts, opened)
            else:
                assert attempts == 1 and opened in (0, 1), (case, name, attempts, opened)
            rows_by_name[name] = dict(attempts=attempts, opens=opened, closes=closed, samples=[])
        for round_no in range(repeats):
            order = list(variants) if round_no % 2 == 0 else list(reversed(variants))
            for name in order:
                result = timed(variants[name][1], args, root)
                assert (result.code, result.out, result.err) == (code, out.decode().strip(), err.decode().strip())
                assert result.peak > 0
                rows_by_name[name]["samples"].append((result.ms, result.peak))
        for row in rows_by_name.values():
            ms, peak = zip(*row.pop("samples"))
            row.update(median_ms=round(median(ms), 3), median_peak_bytes=int(median(peak)))
        rows.append(dict(case=case, code=code, stdout=out.decode(),
                         stderr=err.decode().replace(str(root) + os.sep, ""), readers=rows_by_name))
    print(json.dumps(dict(platform=platform.platform(), bit=subprocess.check_output([bit, "version"], text=True).strip(),
                          cc=subprocess.check_output([cc, "--version"], text=True).splitlines()[0],
                          chunk_bytes=65536, input_bytes=normal.stat().st_size, repeats=repeats, cases=rows), indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bit", required=True, type=Path)
    parser.add_argument("--cc", default="clang")
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be positive")
    with TemporaryDirectory(prefix="sunbit reader ") as tmp:
        compare(args.bit.resolve(), args.cc, Path(tmp), args.repeats)
