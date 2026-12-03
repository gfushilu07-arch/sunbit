// Immutable metadata from an explicitly configured Git index.
#pragma once

namespace goose {

struct RegistrySnapshot {
    string dir, commit;

    static RegistrySnapshot Fetch(const string &url) {
        auto source = GitPackageSource(url, "HEAD");
        auto oid = ResolveGitCommit(source);
        auto base = cat(GooseHome(), "/pkg/", ProjectRepoKey(url, true), "/index");
        std::error_code ec;
        filesystem::create_directories(base, ec);
        if (ec) throw CompileError { cat("cannot create registry cache: ", ec.message()) };
        auto dest = cat(base, "/", oid);
        FileLock lock(dest + ".lock", "waiting for the registry index");
        if (!PathExists(dest)) {
            auto git = ProjectGit(), tmp = dest + ".tmp";
            RemoveTree(tmp);
            try {
                RunGit(git, { "init", "--bare", "-q", cat("--object-format=", GitObjectFormat(oid)), tmp });
                RunGit(git, { "-C", tmp, "-c", "fetch.fsckObjects=true", "fetch", "--no-tags", "--depth=1",
                              "-q", "--", url, cat(oid, ":refs/bit/index") });
                if (auto err = RenamePath(tmp, dest)) throw CompileError { err.message() };
            } catch (CompileError &) { RemoveTree(tmp); throw; }
        }
        auto type = RunGit(ProjectGit(), { "--no-replace-objects", "-C", dest, "cat-file", "-t", oid });
        if (type != "commit\n" && type != "commit\r\n") throw CompileError { "registry HEAD must name a commit" };
        RegistrySnapshot snapshot { dest, oid };
        auto header = snapshot.Record("registry.json", { "format" });
        auto format = header.Get("format");
        if (format->kind != Json::NUMBER || format->num != 1)
            throw CompileError { "unsupported registry index format" };
        return snapshot;
    }

    string Entry(const string &path) const {
        auto row = RunGit(ProjectGit(), { "--no-replace-objects", "-C", dir, "ls-tree", "-z", commit, "--", path });
        if (row.empty()) return {};
        auto tab = row.find('\t');
        if ((!row.starts_with("100644 blob ") && !row.starts_with("100755 blob ")) || tab == string::npos ||
            row.substr(tab + 1) != path + '\0')
            throw CompileError { cat("expected an ordinary registry file: ", path) };
        auto oid = row.substr(12, tab - 12);
        if (GitObjectFormat(oid) != GitObjectFormat(commit))
            throw CompileError { cat("invalid registry entry: ", path) };
        return oid;
    }

    Json Record(const string &path, const set<string> &keys) const {
        auto blob = Entry(path);
        if (blob.empty()) throw CompileError { cat("missing registry entry ", path, " at ", commit) };
        auto body = RunGit(ProjectGit(), { "--no-replace-objects", "-C", dir, "cat-file", "blob", blob });
        if (body.find('\0') != string::npos) throw CompileError { cat("NUL in registry entry ", path) };
        auto record = ParseJson(body);
        set<string> found;
        for (auto &[key, value] : record.obj) found.insert(key);
        if (record.kind != Json::OBJECT || found != keys || record.obj.size() != keys.size())
            throw CompileError { cat("missing, duplicate or unexpected keys in registry entry ", path) };
        return record;
    }

    PackageSource Release(const string &name, const string &version) const {
        auto suffix = cat(name, "/", version, ".json");
        if (!Entry("yanked/" + suffix).empty())
            throw CompileError { cat("registry release ", name, "@", version, " was withdrawn at ", commit) };
        auto path = "packages/" + suffix;
        auto record = Record(path, { "name", "version", "url", "objectFormat", "commit" });
        auto url = record.Str("url"), oid = record.Str("commit");
        if (record.Str("name") != name || record.Str("version") != version ||
            !RegistryUrl(url) || GitObjectFormat(oid).empty() || GitObjectFormat(oid) != record.Str("objectFormat"))
            throw CompileError { cat("invalid release identity in ", path) };
        return GitPackageSource(url, oid);
    }
};

}  // namespace goose
