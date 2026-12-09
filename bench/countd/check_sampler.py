"""Check the live counters against known allocations in a disposable child process."""
import os
import sys
from pathlib import Path

from steady import child, line
from toolchain import live_process_usage


def fixture():
    import mmap
    import tempfile
    # Create the mapping before the first handle count. Touching and then
    # unmapping it changes resident pages independently of the 32 descriptors.
    with tempfile.TemporaryFile() as file, mmap.mmap(-1, 32 * 1024 * 1024) as memory:
        print("ready", flush=True)
        input()
        handles = [os.dup(file.fileno()) for _ in range(32)]
        for i in range(0, len(memory), 4096):
            memory[i] = 42
        print("open", flush=True)
        input()
        for handle in handles:
            os.close(handle)
        print("closed", flush=True)
        input()
    print("unmapped", flush=True)
    input()


def check():
    with child([sys.executable, Path(__file__).resolve(), "--fixture"], Path.cwd(), os.environ, None) as proc:
        samples = []
        for phase in (b"ready", b"open", b"closed", b"unmapped"):
            if line(proc.stdout) != phase:
                raise AssertionError(f"sampler fixture did not reach {phase!r}")
            samples.append(live_process_usage(proc))
            proc.stdin.write(b"\n")  # child() uses unbuffered pipes
        if proc.wait(timeout=10) or proc.stderr.read():
            raise AssertionError("sampler fixture failed")
    key = "open_handles" if os.name == "nt" else "open_fds"
    before, live, after, unmapped = samples
    if (live[key] - before[key], after[key] - before[key]) != (32, 0):
        raise AssertionError(samples)
    # Expect resident growth while the freshly touched pages are still held.
    # A peak-only sampler passes the growth check but cannot pass the drop.
    if min(live["rss_bytes"] - before["rss_bytes"],
           live["rss_bytes"] - unmapped["rss_bytes"]) < 8 * 1024 * 1024:
        raise AssertionError(samples)
    print("Verified +32 then -32 open resources and resident growth and release in the sampled process.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--fixture"]:
        fixture()
    else:
        check()
