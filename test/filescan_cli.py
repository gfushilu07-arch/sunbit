"""Build filescan outside its checkout and compare its raw output with ordinary file reads."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from release_target import RELEASE_TARGETS, check_release_target, standalone_environment


def check_filescan(exe, project, *, jit=True, target=None):
    exe = Path(exe).resolve()
    with tempfile.TemporaryDirectory(prefix="sunbit file scan ") as tmp:
        root = Path(tmp)
        work = root / "source"
        shutil.copytree(project, work)
        entry = work / "main.goose"
        dest = root / "standalone"
        dest.mkdir()
        app = work / ("filescan.exe" if os.name == "nt" else "filescan")
        cache = str(root / "empty cache")
        env = dict(os.environ, SUNBIT_HOME=cache, GOOSE_HOME=cache)
        env.pop("GOOSE_STDLIB", None)
        env.pop("GOOSE_TCCLIB", None)

        runtime_env = standalone_environment()
        def run(argv, **kwargs):
            return subprocess.run(argv, env=env if argv[0] == exe else runtime_env, cwd=dest,
                                  capture_output=True, timeout=120, **kwargs)

        run([exe, "check", "--offline", "--roundtrip", entry], check=True)
        run([exe, "build", "--offline", "-O2", "-o", app, entry], check=True)
        app = app.rename(dest / app.name)
        if target:
            check_release_target(app, target)
        commands = [[app]]
        if jit:
            commands.append([exe, "run", "--offline", "-O2", entry, "--"])
        path = dest / "二进制 input.dat"
        for command in commands:
            usage = b"usage: filescan [--first] FILE\n"
            help_result = run([*command, "--help"])
            missing = run([*command, "--first"])
            if (help_result.returncode, help_result.stdout, help_result.stderr) != (0, usage, b""):
                raise RuntimeError("filescan --help")
            if (missing.returncode, missing.stdout, missing.stderr) != (2, b"", usage):
                raise RuntimeError("filescan --first without a file")
            for length in (0, 1, 4096, 4097, 25777):
                path.write_bytes((bytes(range(256)) * ((length + 255) // 256))[:length])
                for flags in ([], ["--first"]):
                    with path.open("rb") as src:
                        expected = src.read(4096 if flags else -1)
                    r = run([*command, *flags, path.name])
                    if r.returncode or r.stdout != expected or r.stderr:
                        raise RuntimeError(f"filescan {flags} {length} bytes: exit {r.returncode}, "
                                           f"{len(r.stdout)} output bytes, stderr {r.stderr!r}")
            path.unlink()
            r = run([*command, path.name])
            if r.returncode != 1 or r.stdout or path.name.encode() not in r.stderr:
                raise RuntimeError(f"missing input: exit {r.returncode}, stderr {r.stderr!r}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True)
    parser.add_argument("--project", default=Path(__file__).resolve().parents[1] / "examples/filescan")
    parser.add_argument("--no-jit", action="store_true")
    parser.add_argument("--release-platform", choices=RELEASE_TARGETS)
    args = parser.parse_args()
    check_filescan(args.exe, args.project, jit=not args.no_jit, target=args.release_platform)
    print("filescan: bytes, first block, missing file and relocated offline build verified")
