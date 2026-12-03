"""Verify project roots and offline source resolution through bit lsp."""
import argparse
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from lsp_protocol import Client, uri_of


def check(bit, work):
    folder = work / "workspace"
    folder.mkdir()
    manifest = folder / "bit.project"
    entry = folder / "entry.goose"
    source = "import dep;\nfn main() { print(dep::answer()); }\n"
    entry.write_text(source, encoding="utf-8")
    config = 'format = 1;\nname = "editor";\nentry = "entry.goose";\npaths = [["dep", "../first"]];\n'
    manifest.write_text(config, encoding="utf-8")
    for name in ["first", "second"]:
        library = work / name
        library.mkdir()
        (library / "dep.goose").write_text("namespace dep;\nfn answer() -> i64 { return 42; }\n",
                                           encoding="utf-8")

    with patch.dict(os.environ, SUNBIT_HOME=str(work / "empty cache"), PATH=""):
        client = Client(bit, work)
    folder_uri, uri, manifest_uri = map(uri_of, (folder, entry, manifest))

    def definition():
        return client.request("textDocument/definition", {"textDocument": {"uri": uri},
                              "position": {"line": 1, "character": source.splitlines()[1].index("answer")}})

    def points_to(directory):
        location = definition()
        assert location and location["uri"] == uri_of(work / directory / "dep.goose"), location
        assert client.published[uri.lower()] == [], client.published

    def changed():
        client.send("workspace/didChangeWatchedFiles",
                    {"changes": [{"uri": manifest_uri, "type": 2}]}, request=False)

    try:
        client.request("initialize", {"processId": None, "capabilities": {},
                       "workspaceFolders": [{"uri": folder_uri, "name": "workspace"}],
                       "initializationOptions": {"entryFiles": [str(entry)]}})
        client.send("initialized", {}, request=False)
        client.send("textDocument/didOpen", {"textDocument": {
            "uri": uri, "languageId": "goose", "version": 1, "text": source}}, request=False)
        points_to("first")
        manifest.write_text(config.replace("../first", "../second"), encoding="utf-8")
        changed()
        points_to("second")
        manifest.write_text(config.replace("../first", "../missing"), encoding="utf-8")
        changed()
        assert not definition()
        assert any("not a directory" in d["message"] for d in client.published[uri.lower()])
        (work / "missing").mkdir()
        added = work / "missing" / "dep.goose"
        added.write_bytes((work / "first" / "dep.goose").read_bytes())
        client.send("workspace/didChangeWatchedFiles", {"changes": [
            {"uri": uri_of(added), "type": 1}]}, request=False)
        points_to("missing")

        manifest.write_text(config.replace("format = 1", "format = 2"), encoding="utf-8")
        changed()
        assert not definition()
        assert any("format" in d["message"] for d in client.published[manifest_uri.lower()])
        manifest.write_text(config, encoding="utf-8")
        changed()
        points_to("first")
        assert client.published[manifest_uri.lower()] == []

        # Keep the configured source entry usable when a folder goes away.
        descriptor = {"uri": folder_uri, "name": "workspace"}
        client.send("workspace/didChangeWorkspaceFolders",
                    {"event": {"added": [], "removed": [descriptor]}}, request=False)
        assert not definition()
        client.send("workspace/didChangeWorkspaceFolders",
                    {"event": {"added": [descriptor], "removed": []}}, request=False)
        points_to("first")

        # The editor process has an empty cache and no Git on PATH. An
        # unfetched source must report the offline remedy at the import.
        client.send("textDocument/didChange", {"textDocument": {"uri": uri, "version": 2},
                    "contentChanges": [{"text": source.replace("import dep;",
                    'import other from "https://example.invalid/other.git@v1";\nimport dep;')}]},
                    request=False)
        client.request("workspace/symbol", {"query": "answer"})
        assert any("bit fetch" in d["message"] and d["range"]["start"]["line"] == 0
                   for d in client.published[uri.lower()]), client.published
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
