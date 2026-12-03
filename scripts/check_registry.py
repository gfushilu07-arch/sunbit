"""Validate private Sunbit registry metadata in Git and compare immutable releases across two commits."""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

NAME = re.compile(r"[a-z][a-z0-9_]*")
VERSION = re.compile(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")
# Import names follow the compiler lexer. The registry suite checks this table.
RESERVED = set((
    "import namespace struct enum type fn thread_fn export simd recursive let var extern const "
    "pad reusable if else while for in loop block guard match defer return break continue as true "
    "false null self bool varint i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 "
).split())


def git(repo, *args):
    result = subprocess.run(["git", "--no-replace-objects", "-C", repo, *args], capture_output=True)
    if result.returncode:
        raise ValueError(result.stderr.decode(errors="replace").strip() or "Git command failed")
    return result.stdout


def object_fields(data, path, fields):
    def unique(pairs):
        obj = dict(pairs)
        if len(obj) != len(pairs):
            raise ValueError("duplicate JSON key")
        return obj
    try:
        record = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
        if not isinstance(record, dict) or set(record) != set(fields):
            raise ValueError("missing or unexpected keys")
        return record
    except (ValueError, RecursionError) as error:
        raise ValueError(f"{path}: {error}") from error


def source_url(url):
    if not isinstance(url, str) or any(ord(c) <= 32 or ord(c) == 127 for c in url):
        return False
    protocol, sep, location = url.partition("://")
    if not sep or not location or protocol not in ("file", "http", "https", "ssh", "git"):
        return False
    authority = re.split(r"[/#?]", location, maxsplit=1)[0]
    user, at, _ = authority.rpartition("@")
    return not at or (protocol == "ssh" and ":" not in user)


def snapshot(repo, ref):
    oid = git(repo, "rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()
    listing = git(repo, "ls-tree", "-r", "-t", "-z", oid)
    releases, withdrawals = {}, set()
    has_format = False
    for entry in listing.split(b"\0"):
        if not entry:
            continue
        metadata, raw = entry.split(b"\t", 1)
        top = raw.split(b"/", 1)[0].lower()
        if top not in (b"registry.json", b"packages", b"yanked"):
            continue  # Maintainer files, such as review workflows, are outside the index.
        path = raw.decode("utf-8")
        parts = path.split("/")
        if parts[0] != top.decode():
            raise ValueError(f"noncanonical registry path: {path}")
        mode, kind, blob = metadata.decode("ascii").split()
        if kind == "tree":
            if (top == b"registry.json" or len(parts) > 2 or
                    (len(parts) == 2 and not NAME.fullmatch(parts[1]))):
                raise ValueError(f"unexpected registry directory: {path}")
            continue
        if kind != "blob" or mode not in ("100644", "100755"):
            raise ValueError(f"expected an ordinary file: {path}")
        if path == "registry.json":
            fmt = object_fields(git(repo, "cat-file", "blob", blob), path, ("format",))["format"]
            if type(fmt) is not int or fmt != 1:
                raise ValueError("unsupported registry format")
            has_format = True
            continue
        if len(parts) != 3 or parts[0] not in ("packages", "yanked") or not parts[2].endswith(".json"):
            raise ValueError(f"unexpected registry path: {path}")
        name, version = parts[1], parts[2][:-5]
        if not NAME.fullmatch(name) or name in RESERVED or not VERSION.fullmatch(version):
            raise ValueError(f"invalid registry package or version: {path}")
        release = parts[0] == "packages"
        fields = ("name", "version", "url", "objectFormat", "commit") if release else ("name", "version")
        record = object_fields(git(repo, "cat-file", "blob", blob), path, fields)
        if record["name"] != name or record["version"] != version:
            raise ValueError(f"record identity differs from path: {path}")
        key = (name, version)
        if release:
            url, fmt, commit = record["url"], record["objectFormat"], record["commit"]
            if (not source_url(url) or fmt not in ("sha1", "sha256") or not isinstance(commit, str) or
                    not re.fullmatch(r"[0-9a-f]{40}" if fmt == "sha1" else r"[0-9a-f]{64}", commit)):
                raise ValueError(f"invalid release source: {path}")
            releases[key] = (url, fmt, commit)
        else:
            withdrawals.add(key)
    if not has_format:
        raise ValueError("missing registry.json")
    for name, version in sorted(withdrawals - releases.keys()):
        raise ValueError(f"withdrawal has no release: {name}@{version}")
    return releases, withdrawals


def check(repo, head, base=None):
    releases, withdrawals = snapshot(repo, head)
    if base is not None:
        before, yanked = snapshot(repo, base)
        for (name, version), identity in before.items():
            if releases.get((name, version)) != identity:
                raise ValueError(f"immutable release removed or retargeted: {name}@{version}")
        for name, version in sorted(yanked - withdrawals):
            raise ValueError(f"withdrawal removed: {name}@{version}")
    return len(releases), len(withdrawals)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path("."))
    parser.add_argument("--head", default="HEAD", help="proposed Git revision")
    parser.add_argument("--base", help="trusted revision containing previously published releases")
    args = parser.parse_args()
    try:
        count, withdrawn = check(args.repo, args.head, args.base)
    except (ValueError, OSError) as exc:
        print(f"registry check: {exc}", file=sys.stderr)
        sys.exit(1)
    print(f"Verified {count} release(s), {withdrawn} withdrawn")
