"""Threads ending the process at once: the main program and eight workers each
write to stderr and call exit(7) together, with the output redirected, which
crashed in the C library's teardown on Windows when two exits ran it at once.
Every run must end with the code they all exit with."""
import os
import subprocess
import tempfile
from pathlib import Path

import toolchain as tc

PROGRAM = """\
import os;

struct Go { n: i64 }

thread_fn worker() {
    qget<Go>();
    write_stderr("worker exiting\\n");
    exit(7);
}

fn main() {
    for i in 8 { thread_spawn(worker); }
    for i in 8 { qput(Go { n: i }); }
    write_stderr("main exiting\\n");
    exit(7);
}
"""

RUNS = 20

BLOCKED_READER = """\
import os;

fn read_input() { var line: u8[>..] = []; read_line(line); }
thread_fn reader() { qput(true); read_input(); }
thread_fn stopper() { qget<bool>(); sleep_ms(200); print("stopping"); exit(37); }

fn main() {
    if args().len > 1 {
        thread_spawn(stopper);
        qput(true);
        read_input();
    } else {
        thread_spawn(reader);
        qget<bool>();
        sleep_ms(200);
        print("stopping");
    }
}
"""


def check_blocked_reader(exe, root, jit):
    source = root / "blocked_reader.goose"
    tc.write_text(source, BLOCKED_READER)
    app = root / ("blocked_reader" + tc.EXE_SUFFIX)
    build = subprocess.run([exe, "build", source, "-o", app], cwd=root, capture_output=True, timeout=300)
    if build.returncode:
        raise RuntimeError(f"blocked reader build: {tc.decode(build.stdout + build.stderr)}")
    commands = [([app], [b"stopping"])]
    if jit:
        commands.append(([exe, "run", "--diagnostics", "json", source, "--"], [b"stopping", b"[]"]))
    # Keep the write end open until process exit. EOF would release the
    # reader's stdin lock and hide a global stdio flush on the exit path.
    read_fd, write_fd = os.pipe()
    with os.fdopen(read_fd, "rb") as reader, os.fdopen(write_fd, "wb"):
        for command, lines in commands:
            for args, status in (([], 0), (["worker-exit"], 37)):
                argv = command + args
                run = subprocess.run(argv, cwd=root, stdin=reader, capture_output=True, timeout=15)
                if run.returncode != status or run.stdout.splitlines() != lines or run.stderr:
                    raise RuntimeError(f"blocked reader: {argv}: {run}")


def check_exit_race(exe, base, jit=False):
    """Raises RuntimeError on a failure."""
    base = Path(base).resolve()
    base.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="exit-race-", dir=base) as tmp:
        root = Path(tmp)
        source = root / "exit_race.goose"
        tc.write_text(source, PROGRAM)
        app = root / ("exit_race" + tc.EXE_SUFFIX)
        r = subprocess.run([str(exe), "build", "-o", str(app), str(source)], cwd=root,
                           capture_output=True, text=True, errors="replace", timeout=300)
        if r.returncode != 0:
            raise RuntimeError(f"exit race: goose build:\n{r.stdout}{r.stderr}")
        commands = [[str(app)]]
        if jit:
            commands.append([str(exe), "--jit", str(source)])
        for cmd in commands:
            for i in range(RUNS):
                with open(root / "out.txt", "wb") as out, open(root / "err.txt", "wb") as err:
                    code = subprocess.run(cmd, cwd=root, stdout=out, stderr=err, timeout=60).returncode
                text = tc.decode((root / "err.txt").read_bytes())
                if code != 7 or "exiting" not in text:
                    raise RuntimeError(f"exit race: {cmd[0]} run {i + 1} of {RUNS} ended with {code}, "
                                       f"expected 7 and the exit message:\n{text}")
        check_blocked_reader(exe, root, jit)
