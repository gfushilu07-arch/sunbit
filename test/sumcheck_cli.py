"""Exercise the release checksum verifier from outside the project and asset directories."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from release_target import standalone_environment


PROJECT = Path(__file__).resolve().parents[1] / "examples/sumcheck"


def record(data, name, mode=b" "):
    return hashlib.sha256(data).hexdigest().encode() + b" " + mode + name


def check_sumcheck(exe, project=PROJECT, *, jit=True):
    exe = Path(exe).resolve()
    with tempfile.TemporaryDirectory(prefix="sunbit sumcheck ") as tmp:
        root = Path(tmp)
        src = root / "source"
        shutil.copytree(project, src)
        assets = root / "release files"
        assets.mkdir()
        cli = root / "bin"
        cli.mkdir()
        app = cli / ("sumcheck.exe" if os.name == "nt" else "sumcheck")
        project_args = ["--project", src / "bit.project", "--locked", "--offline"]
        env = dict(os.environ, GOOSE_HOME=str(root / "cache"), SUNBIT_HOME=str(root / "cache"))
        env.pop("GOOSE_STDLIB", None)
        env.pop("GOOSE_TCCLIB", None)
        subprocess.run([exe, "build", *project_args, "-O2", "-o", app], cwd=root, env=env, check=True,
                       stdout=subprocess.PIPE, timeout=120)
        with (src / "bit.lock").open("rb") as readonly:
            r = subprocess.run([app, "--help"], stdout=readonly, stderr=subprocess.PIPE,
                               env=standalone_environment(), cwd=root, timeout=60)
        if r.returncode != 2 or r.stderr != b"sumcheck: cannot write stdout\n":
            raise RuntimeError(f"sumcheck writing to a read-only handle: {r.returncode}, {r.stderr!r}")
        commands = [([app], standalone_environment())]
        if jit:
            commands.append(([exe, "run", *project_args, "-O2", "--"], env))

        name = "归档 one.bin"
        filename = name.encode()
        data = bytes(range(256)) * 513 + b"end"
        archive = assets / name
        (assets / "empty").write_bytes(b"")
        # The caller's directory contains a decoy with the expected name.
        (root / name).write_bytes(b"wrong directory")
        sums = assets / "SHA256SUMS"
        manifest = "release files/SHA256SUMS"
        valid = record(data, filename)
        empty = record(b"", b"empty", b"*")
        empty = empty[:64].upper() + empty[64:]
        for command, runtime_env in commands:
            def expect(args, code, stdout, stderr=b"", *, cwd=root, error_prefix=False):
                r = subprocess.run([*command, *args], capture_output=True, env=runtime_env, cwd=cwd, timeout=60)
                error_ok = r.stderr.startswith(stderr) if error_prefix else r.stderr == stderr
                if (r.returncode, r.stdout) != (code, stdout) or not error_ok:
                    raise RuntimeError(f"sumcheck {args}: exit {r.returncode}, stdout {r.stdout!r}, "
                                       f"stderr {r.stderr!r}")

            usage = b"usage: sumcheck [--only NAME] [MANIFEST]\n"
            expect(["--help"], 0, usage)
            expect(["a", "b"], 2, b"", usage)
            for invalid in (["--only"], ["--only", ""], ["--only", "../empty"],
                            ["--only", "NUL"], ["--only", "x" * (8192 - 66 + 1)],
                            ["--only", "empty", manifest, "extra"]):
                expect(invalid, 2, b"", usage)
            expect(["missing.sums"], 2, b"", b"sumcheck: missing.sums: cannot open (", error_prefix=True)
            expect(["C:manifest"], 2, b"", b"sumcheck: C:manifest: use an absolute drive path\n")
            archive.write_bytes(data)
            sums.write_bytes(valid + b"\r\n" + empty)
            ok_output = filename + b": OK\nempty: OK\n"
            expect([manifest], 0, ok_output)
            expect([manifest.replace("/", "\\")], 0, ok_output)
            expect([], 0, ok_output, cwd=assets)
            (assets / " leading space").write_bytes(b"")
            sums.write_bytes(record(b"", b" leading space"))
            expect([manifest], 0, b" leading space: OK\n")
            for ordinary in (".archive", "com10.txt", "console.bin", "auxiliary", "com0"):
                (assets / ordinary).write_bytes(b"")
                sums.write_bytes(record(b"", ordinary.encode()))
                expect([manifest], 0, ordinary.encode() + b": OK\n")
            select = ["--only", name, manifest]
            missing = record(b"", b"absent.zip")
            sums.write_bytes(missing + b"\r\n" + empty + b"\r\n" + valid)
            expect(select, 0, filename + b": OK\n")
            expect(["--only", name], 0, filename + b": OK\n", cwd=assets)
            expect(["--only", "Empty", manifest], 1, b"", f"sumcheck: {manifest}: no entry for Empty\n".encode())
            expect(["--only", "absent.zip", manifest], 1, b"absent.zip: FAILED\n",
                   b"sumcheck: absent.zip: cannot open (", error_prefix=True)
            # U+FFFD is a valid filename character; malformed encodings are not.
            replacement = "a�归档"
            (assets / replacement).write_bytes(b"")
            sums.write_bytes(record(b"", replacement.encode()) + b"\n")
            expect(["--only", replacement, manifest], 0, replacement.encode() + b": OK\n")
            for malformed in (b"\xff", b"\xc0\xaf", b"\xed\xa0\x80", b"\xf0\x9f\x92", b"\xf4\x90\x80\x80"):
                sums.write_bytes(valid + b"\n" + record(b"", b"name-" + malformed))
                error = f"sumcheck: {manifest}:2: invalid checksum record\n".encode()
                expect(select, 2, b"", error)
                expect([manifest], 2, filename + b": OK\n", error)
            for duplicate in (valid, record(b"other bytes", filename)):
                sums.write_bytes(valid + b"\n" + missing + b"\n" + duplicate)
                expect(select, 2, b"", f"sumcheck: {manifest}:3: duplicate entry for {name}\n".encode())
            for number, lines in ((1, [b"bad", valid]), (2, [valid, b"bad"])):
                sums.write_bytes(b"\n".join(lines))
                expect(select, 2, b"", f"sumcheck: {manifest}:{number}: invalid checksum record\n".encode())
            # A valid record spans the 8192-byte manifest read boundary.
            sums.write_bytes((empty + b"\n") * 120)
            expect([manifest], 0, b"empty: OK\n" * 120)
            # Missing archive, one changed byte in a later block, then a good record.
            archive.write_bytes(data[:65536] + b"X" + data[65537:])
            sums.write_bytes(missing + b"\n" + valid + b"\n" + empty + b"\n")
            failed = b"absent.zip: FAILED\n" + filename + b": FAILED\nempty: OK\n"
            expect(select, 1, filename + b": FAILED\n")
            expect([manifest], 1, failed, b"sumcheck: absent.zip: cannot open (", error_prefix=True)

            bad = [b"", b"0" * 63 + b"  empty", b"z" + empty[1:], empty[:64] + b" ?empty",
                   empty[:66], record(b"", b"empty\0tail"), record(b"", b"../empty"),
                   record(b"", b"C:\\empty"), record(b"", b"/empty"),
                   record(b"", b"a" * (8193 - 66)) + b"\r", record(b"", b"z" * 70000)]
            # These spellings could select a device or another file on Windows.
            bad.extend(record(b"", name) for name in (
                b"empty.", b"empty ", b"nUl", b"CON .txt", b"lpt9.tar", b"AUX", b"PrN",
                b"conin$", b"ConOut$", "COM¹.zip".encode(), "LPT²".encode(), "COM³".encode(),
                b"x?", b"x*", b"x<", b'x"', b"x>", b"x|"))
            sums.write_bytes(valid + b"\n" + b"\n".join(bad) + b"\n" + empty + b"\n")
            diagnostics = b"".join(f"sumcheck: {manifest}:{n}: invalid checksum record\n".encode()
                                   for n in range(2, len(bad) + 2))
            expect([manifest], 2, filename + b": FAILED\nempty: OK\n", diagnostics)
            sums.write_bytes(b"")
            expect([manifest], 2, b"", f"sumcheck: {manifest}: empty manifest\n".encode())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", required=True)
    parser.add_argument("--project", default=PROJECT, type=Path)
    parser.add_argument("--no-jit", action="store_true")
    args = parser.parse_args()
    check_sumcheck(args.exe, args.project, jit=not args.no_jit)
    print("sumcheck: release records, binary data, failures and manifest-relative names verified")
