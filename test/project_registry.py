"""Resolve two independent applications through a local Git release index."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))
from setup_pack_projects import VERSION, setup


def check(bit, work):
    projects = work / "team projects"
    source_oid = setup(bit, projects, registry=True)
    index, library = projects / "index", projects / "packindex"
    env = {**os.environ, "GIT_ALLOW_PROTOCOL": "file", "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
    def git(cwd, *args):
        return subprocess.check_output(["git", "-c", "user.name=Team", "-c", "user.email=team@example.org",
                                        *args], cwd=cwd, env=env).decode().strip()
    def run(project, *args, error=None, offline=False):
        cache = projects / "caches" / project.name
        settings = dict(env, SUNBIT_HOME=str(cache), GIT_ALLOW_PROTOCOL="" if offline else "file")
        r = subprocess.run([bit, *args], cwd=project, env=settings, capture_output=True, timeout=90)
        assert (r.returncode == 0 if error is None else r.returncode == 1 and error in r.stderr), (args, r)
        return r

    root = projects / "packstat"
    index_oid = git(index, "rev-parse", "HEAD")
    for name in ("packstat", "packwhere"):
        project = projects / name
        lock = project / "bit.lock"
        snapshot = lock.read_bytes()
        data = json.loads(snapshot)
        assert data["format"] == 2 and data["roots"] == ["packindex"]
        assert data["packages"] == [dict(name="packindex", kind="release", registry=index.as_uri(),
                                          indexCommit=index_oid, version=VERSION, url=library.as_uri(),
                                          commit=source_oid, objectFormat="sha1", requires=[])]
        run(project, "lock", "--offline", offline=True)
        assert lock.read_bytes() == snapshot
        run(project, "check", "--locked", "--offline", offline=True)
        binary = work / (name + (".exe" if os.name == "nt" else ""))
        run(project, "build", "--locked", "--offline", "-o", binary, offline=True)
        assert subprocess.check_output([binary, "--help"]).startswith(f"usage: {name} ".encode())

    manifest, lock, entry = root / "bit.project", root / "bit.lock", root / "main.goose"
    config, original, code = manifest.read_text(), lock.read_bytes(), entry.read_text()
    for old, new, message in [('["packindex", "team"', '["Packindex", "team"', b"lowercase"),
                              ('"team", "1.0.0"', '"other", "1.0.0"', b"unknown registry alias"),
                              ('"1.0.0"', '"1.00.0"', b"exact three-part"),
                              ('"1.0.0"', '"^1.0.0"', b"exact three-part"),
                              ('"1.0.0"', '"1.0.1"', b"missing registry entry"),
                              (index.as_uri(), "https://token@example.invalid/i", b"embedded credentials"),
                              ("format = 2", "format = 1", b"registries")]:
        manifest.write_text(config.replace(old, new), encoding="utf-8")
        run(root, "lock", error=message)
        assert lock.read_bytes() == original
    manifest.write_text(config, encoding="utf-8")

    # A source-file requirement may specify another ref at the same source commit.
    entry.write_text(code.replace("import packindex;", f'import packindex from "{library.as_uri()}@{VERSION}";'),
                     encoding="utf-8")
    run(root, "lock")
    assert json.loads(lock.read_bytes())["roots"][0]["ref"] == VERSION
    run(root, "check", "--offline", offline=True)
    entry.write_text(code.replace("import packindex;", 'import packindex from "example.invalid/team/other@v1";'),
                     encoding="utf-8")
    run(root, "lock", error=b"conflicts with")
    entry.write_text(code, encoding="utf-8")
    run(root, "lock")
    assert lock.read_bytes() == original

    # Moving the library's tag cannot alter a release in the index.
    git(library, "commit", "--allow-empty", "-qm", "another commit")
    git(library, "tag", "-f", VERSION)
    assert git(library, "rev-parse", "HEAD") != source_oid
    run(root, "lock", "--update", "packindex")
    assert lock.read_bytes() == original
    record = index / "packages/packindex/1.0.0.json"
    body = record.read_text(encoding="utf-8")
    for contents, message in [(body.replace('"name":', '"name":"extra","name":'), b"duplicate"),
                              (body.replace('"sha1"', '"sha256"'), b"invalid release identity"),
                              (body.replace(source_oid, git(library, "rev-parse", "HEAD")), b"immutable release")]:
        record.write_text(contents, encoding="utf-8")
        git(index, "commit", "-qam", "test record")
        run(root, "lock", "--update", "packindex", error=message)
        assert lock.read_bytes() == original
    record.write_text(body, encoding="utf-8")
    git(index, "commit", "-qam", "restore record")
    # A locked fetch into a new, empty cache needs only the source Git repository.
    index.rename(projects / "index unavailable")
    shutil.move(projects / "caches" / root.name, work / "original cache")
    run(root, "fetch", "--locked")
    library.rename(projects / "source unavailable")
    for name in ("packstat", "packwhere"):
        run(projects / name, "check", "--locked", "--offline", offline=True)
    assert lock.read_bytes() == original

    # LSP opens the exact source in the CLI's populated cache with both
    # upstream repositories unavailable and every Git transport disabled.
    from lsp_protocol import Client, uri_of
    with patch.dict(os.environ, SUNBIT_HOME=str(projects / "caches" / root.name), GIT_ALLOW_PROTOCOL=""):
        client = Client(bit, work)
    try:
        client.request("initialize", {"processId": None, "capabilities": {},
                       "workspaceFolders": [{"uri": uri_of(root), "name": root.name}]})
        client.send("initialized", {}, request=False)
        client.send("textDocument/didOpen", {"textDocument": {"uri": uri_of(entry), "languageId": "goose",
                    "version": 1, "text": code}}, request=False)
        line, text = next((n, t) for n, t in enumerate(code.splitlines()) if "packindex::open" in t)
        location = client.request("textDocument/definition", {"textDocument": {"uri": uri_of(entry)},
                                  "position": {"line": line, "character": text.index("::open") + 2}})
        cached, = (projects / "caches" / root.name).glob(f"pkg/locked/*/*/sha1/{source_oid}/packindex.goose")
        assert location and location["uri"] == uri_of(cached), location
        client.request("shutdown", None)
        client.send("exit", None, request=False)
        assert client.p.wait(timeout=10) == 0
    finally:
        if client.p.poll() is None:
            client.p.kill()
            client.p.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    bit = parser.parse_args().exe.resolve()
    with TemporaryDirectory(prefix="sunbit-registry-") as tmp:
        check(bit, Path(tmp).resolve())
    print("Verified exact registry resolution, source provenance, independent caches and locked offline use")
