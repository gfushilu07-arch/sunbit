"""Check the TCP loopback program and the cancellation rules of its native driver."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def check_loopback(exe, project, *, jit=True):
    exe = Path(exe).resolve()
    with tempfile.TemporaryDirectory(prefix="sunbit tcp ") as tmp:
        root = Path(tmp)
        src = root / "source"
        shutil.copytree(project, src)
        entry = src / "main.goose"
        dest = root / "independent"
        dest.mkdir()
        cache = str(root / "empty cache")
        env = dict(os.environ, SUNBIT_HOME=cache, GOOSE_HOME=cache)
        env.pop("GOOSE_STDLIB", None)
        env.pop("GOOSE_TCCLIB", None)
        for opt in ("-O0", "-O2"):
            app = src / ("loopback.exe" if os.name == "nt" else "loopback")
            cmd = [exe, "build", "--offline", opt, "-o", app, entry]
            built = subprocess.run(cmd, cwd=src, env=env, capture_output=True, timeout=120)
            if built.returncode:
                raise RuntimeError(f"TCP loopback build {opt}: {built.stderr!r}")
            moved = dest / app.name
            app.replace(moved)
            runs = [[moved]]
            if jit:
                runs.append([exe, "run", "--offline", opt, entry])
            for run in runs:
                r = subprocess.run(run, env=env, cwd=dest, capture_output=True, timeout=30)
                if r.returncode or r.stderr or r.stdout != b"received 6 bytes; reply 1\n":
                    raise RuntimeError(f"loopback {opt}: exit {r.returncode}, {r.stdout!r} {r.stderr!r}")


def check_native_driver(exe, base, cc, extra=()):
    import toolchain as tc

    fixtures = tc.REPO_ROOT / "test/runtime/fixtures"
    exe = Path(exe).resolve()
    with tempfile.TemporaryDirectory(prefix="network-driver-", dir=base) as tmp:
        root = Path(tmp)
        app = root / ("probe" + tc.EXE_SUFFIX)
        libs = tc.async_driver_link(exe, cc)
        ok, log = cc.compile(fixtures / "tcp_backpressure.c", app, libs=libs, extra=extra)
        if not ok:
            raise RuntimeError(log)
        code, out, err = tc.run_capture([app], timeout=45)
        if code or err or out != "queued write cancellation and physical close verified\n":
            raise RuntimeError(f"real TCP backpressure: {code}\n{out}{err}")
        for level in (0, 2):
            generated = root / "write.c"
            code, out, err = tc.run_capture([exe, f"-O{level}", "--standalone", "-o", generated,
                                             fixtures / "tcp_write_progress.goose"], timeout=90)
            if code:
                raise RuntimeError(out + err)
            ok, log = cc.compile([generated, fixtures.parent / "mock_tcp_driver.c"], app, opt=level, extra=extra)
            if not ok:
                raise RuntimeError(log)
            for unknown, line in ((False, "written 2"), (True, "failure -55 Progress.Unknown")):
                env = dict(os.environ)
                env.pop("SUNBIT_TEST_WRITE_UNKNOWN", None)
                if unknown:
                    env["SUNBIT_TEST_WRITE_UNKNOWN"] = "1"
                expected = f"{line}\nclosed\nCancelled {{ 1 }}\n{line}\nclosed\nCompleted {{ 7 }}\n"
                code, out, err = tc.run_capture([app], env=env, timeout=10)
                if code or out != expected or err:
                    raise RuntimeError(f"committed TCP write at -O{level}: exit {code}\n{out}{err}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True)
    parser.add_argument("--project", default=Path(__file__).resolve().parents[1] / "examples/tcp-loopback")
    parser.add_argument("--no-jit", action="store_true")
    parser.add_argument("--driver", action="store_true", help="also check host backpressure, cancellation and queued accepts")
    args = parser.parse_args()
    check_loopback(args.exe, args.project, jit=not args.no_jit)
    if args.driver:
        repo = Path(__file__).resolve().parents[1]
        sys.path.insert(0, str(repo / "scripts"))
        import toolchain as tc
        with tempfile.TemporaryDirectory(prefix="tcp-driver-") as tmp:
            check_native_driver(args.exe, Path(tmp), tc.test_cc(os.environ.get("GOOSE_CC")))
            for name in ("tcp_backlog", "tcp_deadline"):
                entry = repo / "test/async_io" / (name + ".goose")
                expected = (repo / "test/expected" / (name + ".out")).read_text(encoding="utf-8")
                app = Path(tmp) / (name + tc.EXE_SUFFIX)
                compiler = Path(args.exe).resolve()
                subprocess.run([compiler, "build", "--offline", "-O2", "-o", app, entry], check=True, cwd=tmp, timeout=120)
                code, out, err = tc.run_capture([app], cwd=tmp, timeout=30)
                if code or err or out != expected:
                    raise RuntimeError(f"{name}: exit {code}\n{out}{err}")
    print("TCP loopback: fragmented transfer, half-close, response and relocated offline build verified")
