"""Verify project roots and offline source resolution through bit lsp."""
import argparse
import os
from pathlib import Path
import json
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from lsp_protocol import Client, uri_of


def check(bit, work):
    folder = work / "workspace"
    folder.mkdir()
    manifest = folder / "bit.project"
    entry = folder / "app/main.goose"
    entry.parent.mkdir()
    source = "import dep;\nfn main() { print(dep::answer()); }\n"
    entry.write_text(source, encoding="utf-8")
    config = ('format = 1;\nname = "editor";\nentry = "app/main.goose";\n'
              'paths = [["dep", "../first"], ["extra", "../extra"]];\n')
    manifest.write_text(config, encoding="utf-8")
    for name in ["first", "second", "extra"]:
        library = work / name
        library.mkdir()
        module = "extra" if name == "extra" else "dep"
        (library / f"{module}.goose").write_text(
            f"namespace {module};\nfn answer() -> i64 {{ return 42; }}\n", encoding="utf-8")

    test = folder / "tests/answer_test.goose"
    test.parent.mkdir()
    test.write_text(source, encoding="utf-8")
    test_uri = uri_of(test)
    # The query is on a different line in the unsaved buffer.
    test_source = "\n" + source

    lockfile = folder / "bit.lock"

    def lock():
        subprocess.run([bit, "lock"], cwd=folder, check=True, capture_output=True,
                       env={**os.environ, "SUNBIT_HOME": str(work / "cli cache")})
    lock()

    def run_test():
        return subprocess.run([bit, "test", "--locked", "--offline", "tests/answer_test.goose"],
                              cwd=folder, capture_output=True,
                              env={**os.environ, "SUNBIT_HOME": str(work / "cli cache")})

    passed = run_test()
    assert passed.returncode == 0 and b"1 passed, 0 failed" in passed.stdout, passed
    with patch.dict(os.environ, SUNBIT_HOME=str(work / "empty cache"), PATH=""):
        client = Client(bit, work)
    folder_uri, uri, manifest_uri = map(uri_of, (folder, entry, manifest))

    def definition(doc=None, text=None):
        lines = (text or (test_source if doc == test_uri else source)).splitlines()
        return client.request("textDocument/definition", {"textDocument": {"uri": doc or uri},
                              "position": {"line": len(lines) - 1, "character": lines[-1].index("answer")}})

    def points_to(directory):
        for doc in (uri, test_uri):
            location = definition(doc)
            assert location and location["uri"] == uri_of(work / directory / "dep.goose"), (doc, location)
            assert client.published[doc.lower()] == [], client.published

    def changed(file=manifest):
        client.send("workspace/didChangeWatchedFiles",
                    {"changes": [{"uri": uri_of(file), "type": 2}]}, request=False)

    try:
        client.request("initialize", {"processId": None, "capabilities": {},
                       "workspaceFolders": [{"uri": folder_uri, "name": "workspace"}],
                       "initializationOptions": {"entryFiles": [str(entry)]}})
        client.send("initialized", {}, request=False)
        client.send("textDocument/didOpen", {"textDocument": {
            "uri": uri, "languageId": "goose", "version": 1, "text": source}}, request=False)
        client.send("textDocument/didOpen", {"textDocument": {
            "uri": test_uri, "languageId": "goose", "version": 1, "text": test_source}}, request=False)
        points_to("first")
        unlocked = test_source.replace("dep", "extra")
        test.write_text(unlocked, encoding="utf-8")
        denied = run_test()
        reason = "test dependency outside the application lock: extra"
        assert denied.returncode == 1 and reason.encode() in denied.stderr, denied
        client.send("textDocument/didChange", {"textDocument": {"uri": test_uri, "version": 2},
                    "contentChanges": [{"text": unlocked}]}, request=False)
        assert not definition(test_uri, unlocked)
        assert any(reason in d["message"] for d in client.published[test_uri.lower()]), client.published
        manifest.write_text(config.replace("format = 1", "format = 3") + 'test_packages = ["extra"];\n', encoding="utf-8")
        lock()
        changed()
        changed(lockfile)
        assert definition(test_uri, unlocked)["uri"] == uri_of(work / "extra/extra.goose")
        assert not client.published[test_uri.lower()] and run_test().returncode == 0
        manifest.write_text(config, encoding="utf-8")
        lock()
        changed()
        changed(lockfile)
        assert not definition(test_uri, unlocked)
        client.send("textDocument/didChange", {"textDocument": {"uri": test_uri, "version": 3},
                    "contentChanges": [{"text": test_source}]}, request=False)
        points_to("first")
        # Only immediate test entries of a selected workspace acquire its lock.
        nested = test.parent / "nested" / test.name
        nested.parent.mkdir()
        nested.write_text(source, encoding="utf-8")
        nested_uri = uri_of(nested)
        client.send("textDocument/didOpen", {"textDocument": {
            "uri": nested_uri, "languageId": "goose", "version": 1, "text": source}}, request=False)
        assert not definition(nested_uri)
        assert any("cannot find" in d["message"] for d in client.published[nested_uri.lower()])
        client.send("textDocument/didClose", {"textDocument": {"uri": nested_uri}}, request=False)

        client.send("textDocument/didOpen", {"textDocument": {
            "uri": uri_of(lockfile), "languageId": "json", "version": 1, "text": lockfile.read_text()}},
                    request=False)
        lockfile.unlink()
        changed(lockfile)
        assert not definition(test_uri)
        assert any("bit lock" in d["message"] for d in client.published[test_uri.lower()])
        lock()
        changed(lockfile)
        points_to("first")
        manifest.write_text(config.replace("../first", "../second"), encoding="utf-8")
        changed()
        assert not definition()
        assert not definition(test_uri)
        assert client.published[test_uri.lower()]
        assert any("stale" in d["message"] for d in client.published[uri.lower()])
        lock()
        changed(lockfile)
        points_to("second")
        manifest.write_text(config.replace("../first", "../missing"), encoding="utf-8")
        (work / "missing").mkdir()
        added = work / "missing" / "dep.goose"
        added.write_bytes((work / "first" / "dep.goose").read_bytes())
        lock()
        (work / "missing").rename(work / "not yet available")
        changed()
        assert not definition()
        assert any("not a directory" in d["message"] for d in client.published[uri.lower()])
        (work / "not yet available").rename(work / "missing")
        client.send("workspace/didChangeWatchedFiles", {"changes": [
            {"uri": uri_of(added), "type": 1}]}, request=False)
        points_to("missing")

        manifest.write_text(config.replace("format = 1", "format = 99"), encoding="utf-8")
        changed()
        assert not definition()
        assert any("format" in d["message"] for d in client.published[manifest_uri.lower()])
        manifest.write_text(config, encoding="utf-8")
        lock()
        changed()
        points_to("first")
        assert client.published[manifest_uri.lower()] == []

        # Keep the configured source entry usable when a folder goes away.
        descriptor = {"uri": folder_uri, "name": "workspace"}
        client.send("workspace/didChangeWorkspaceFolders",
                    {"event": {"added": [], "removed": [descriptor]}}, request=False)
        assert not definition()
        assert not definition(test_uri)
        assert any("cannot find" in d["message"] for d in client.published[test_uri.lower()])
        client.send("workspace/didChangeWorkspaceFolders",
                    {"event": {"added": [descriptor], "removed": []}}, request=False)
        points_to("first")

        # The editor process has an empty cache and no Git on PATH. An
        # unfetched source must report the offline remedy at the import.
        url = "https://example.invalid/other.git"
        oid = "1" * 40
        snapshot = json.loads(lockfile.read_bytes())
        snapshot["roots"].append("other")
        snapshot["packages"].append(dict(name="other", kind="git", url=url, ref="v1", commit=oid,
                                         objectFormat="sha1", requires=[]))
        lockfile.write_text(json.dumps(snapshot), encoding="utf-8")
        overlay = f'import other from "{url}@v1";\n' + source
        client.send("textDocument/didChange", {"textDocument": {"uri": uri, "version": 2},
                    "contentChanges": [{"text": overlay}]}, request=False)
        client.request("workspace/symbol", {"query": "answer"})
        assert any("bit fetch" in d["message"] and d["range"]["start"]["line"] == 0
                   for d in client.published[uri.lower()]), client.published
        assert not (work / "empty cache").exists()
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
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        check(args.exe.resolve(), Path(tmp).resolve())
    print("Sunbit project LSP checks passed")
