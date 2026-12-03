"""Measure end-to-end filescan and a hand-written loop against the same event driver."""
import argparse
import math
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(REPO / 'scripts'))
import toolchain as tc


def compare(exe, runs, size):
    cc = tc.test_cc(os.environ.get('GOOSE_CC'))
    with tempfile.TemporaryDirectory(prefix='sunbit io bench ') as tmp:
        root = Path(tmp)
        sunbit = root / ('filescan' + tc.EXE_SUFFIX)
        native = root / ('file_loop' + tc.EXE_SUFFIX)
        compiler = 'msvc' if cc.style == 'msvc' else cc.cc
        subprocess.run([exe, 'build', '--offline', '--cc', compiler, '-O2', '-o', sunbit,
                        REPO / 'examples/filescan/main.goose'], check=True)
        ok, log = cc.compile(HERE / 'file_loop.c', native, opt=2, libs=tc.async_driver_link(exe, cc))
        if not ok:
            raise RuntimeError(log)
        path = root / 'input.bin'
        data = (bytes(range(256)) * ((size + 255) // 256))[:size]
        path.write_bytes(data)
        samples = {sunbit: [], native: []}
        for i in range(runs + 1):
            for app in ([sunbit, native] if i % 2 == 0 else [native, sunbit]):
                r = tc.run_measured(app, [path])
                if r.code or r.err or app.with_suffix(app.suffix + '.stdout').read_bytes() != data:
                    raise RuntimeError(f'{app.name}: incorrect output, exit {r.code}, stderr {r.err}')
                if i:
                    samples[app].append(r)
        print(f'{runs} measured processes per variant, {size} bytes, 4096-byte blocks, one outstanding request')
        for app, results in samples.items():
            times = sorted(r.ms for r in results)
            median = statistics.median(times)
            p95 = times[math.ceil(0.95 * runs) - 1]
            print(f'{app.stem}: p50 {median:.2f} ms, p95 {p95:.2f} ms, '
                  f'{size / (1024 * 1024) * 1000 / median:.2f} MiB/s, peak RSS {max(r.peak for r in results) / (1024 * 1024):.2f} MiB')


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--exe', type=Path, required=True)
    p.add_argument('--runs', type=int, default=21)
    p.add_argument('--bytes', type=int, default=1024 * 1024)
    args = p.parse_args()
    if args.runs < 1 or args.bytes < 1:
        p.error('runs and bytes must be positive')
    compare(args.exe.resolve(), args.runs, args.bytes)
