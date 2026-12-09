"""Check the instrumented Linux host while TinyCC executes threaded guest code."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

TEST = Path(__file__).resolve().parent
sys.path.insert(0, str(TEST.parent / "scripts"))
from exit_race import PROGRAM
from toolchain import sanitizer_failure

MARKER = b"sunbit-test: host atexit\n"


def check_instrumentation(objects):
    # Linking an instrumented driver also exposes __asan_init to a plain C
    # runtime. Check that both translation units actually call the checkers.
    for name in ("main.cpp.o", "jit_runtime.c.o"):
        obj = objects / name
        if not obj.is_file():
            raise RuntimeError(f"missing {obj}; pass --objects-dir for this build's goose object directory")
        table = subprocess.run(["nm", "-u", obj], check=True, capture_output=True, timeout=60).stdout
        symbols = [row.split()[-1] for row in table.splitlines() if row.split()]
        for prefix in (b"__asan_report_", b"__ubsan_handle_"):
            if not any(sym.startswith(prefix) for sym in symbols):
                raise RuntimeError(f"{obj}: no {prefix.decode()} references; rebuild with SUNBIT_SANITIZE_HOST=ON")


def check_host(bit, cc):
    with tempfile.TemporaryDirectory(prefix="sunbit jit sanitize ") as tmp:
        root = Path(tmp)
        probe = root / "probe.so"
        subprocess.run([cc, "-shared", "-fPIC", TEST / "threads/host_teardown_probe.c", "-o", probe],
                       check=True, timeout=60)
        # ld.so treats spaces in LD_PRELOAD as separators. The child's cwd
        # is this private directory, so the relative filename is unambiguous.
        env = dict(os.environ, LD_PRELOAD="./probe.so", ASAN_OPTIONS="detect_leaks=1:halt_on_error=1",
                   UBSAN_OPTIONS="halt_on_error=1:print_stacktrace=1", LSAN_OPTIONS="exitcode=91")

        def run(source, stdout, *, normal=True, status=0, diagnostics=()):
            cmd = [bit, "run", "-O2", source]
            r = subprocess.run(cmd, cwd=root, env=env, capture_output=True, timeout=90)
            err = r.stderr
            if (r.returncode != status or r.stdout != stdout
                    or sanitizer_failure(err.decode(errors="replace"))
                    or err.count(MARKER) != int(normal)):
                raise RuntimeError(f"{source.name}: {r}")
            err = err.replace(MARKER, b"")
            if (not diagnostics and err) or any(fragment not in err for fragment in diagnostics):
                raise RuntimeError(f"{source.name}: unexpected diagnostics {err!r}")

        def fixture(name, **expect):
            output = (TEST / "expected" / (name + ".out")).read_bytes()
            run(TEST / "threads" / (name + ".goose"), output, **expect)

        for name in ("thread_return_channels", "thread_contained_many", "queue_producers"):
            fixture(name)
        fixture("thread_main_leaves_worker", normal=False)
        fixture("thread_contained_child", normal=False, status=1, diagnostics=(b"assert failed",))
        race = root / "exit_race.goose"
        race.write_text(PROGRAM, encoding="utf-8")
        for _ in range(3):
            run(race, b"", normal=False, status=7, diagnostics=(b"exiting\n",))
    print("JIT host sanitizer: joined workers, contained aborts and pending queues returned normally; "
          "live-worker return, fatal abort and concurrent exit terminated with 0, 1 and 7.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--cc", default=os.environ.get("CC", "clang"))
    parser.add_argument("--objects-dir", type=Path, help="directory containing goose's main.cpp.o and jit_runtime.c.o")
    args = parser.parse_args()
    bit = args.exe.resolve(strict=True)
    check_instrumentation(args.objects_dir or bit.parent / "CMakeFiles/goose.dir/src")
    check_host(bit, args.cc)
