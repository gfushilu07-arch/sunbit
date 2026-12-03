// Immutable Git package identities for bit.lock.
#pragma once

namespace goose {

inline string GitObjectFormat(const string &oid) {
    if (!std::all_of(oid.begin(), oid.end(), [](char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
    })) return "";
    if (oid.size() == 40) return "sha1";
    if (oid.size() == 64) return "sha256";
    return "";
}

inline string ProjectGit() {
    auto git = FindOnPath("git");
    if (git.empty()) throw CompileError { "Git is required to verify a locked Git package" };
    return git;
}

inline string ResolveGitCommit(const PackageSource &s) {
    // A full object ID needs no ref lookup. The checkout below verifies it
    // names a commit, including for an ID provided in the manifest itself.
    auto oid = s.ref;
    for (auto &c : oid) c = (char)tolower((unsigned char)c);
    if (!GitObjectFormat(oid).empty()) return oid;
    if (package_nofetch)
        throw CompileError { cat("cannot resolve ", s.text, " without a lock while offline") };
    auto head = s.ref == "HEAD" || s.ref.starts_with("refs/") ? s.ref : cat("refs/heads/", s.ref);
    auto tag = s.ref.starts_with("refs/") ? s.ref : cat("refs/tags/", s.ref);
    auto peeled = tag + "^{}";
    auto lines = RunGit(ProjectGit(), { "ls-remote", "--", s.url, head, tag, peeled });
    map<string, string> refs;
    std::istringstream input(lines);
    for (string line; std::getline(input, line);) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        auto tab = line.find('\t');
        if (tab == string::npos) continue;
        auto value = line.substr(0, tab);
        if (!GitObjectFormat(value).empty()) refs.emplace(line.substr(tab + 1), value);
    }
    if (head != tag && refs.count(head)) return refs.at(head);
    if (refs.count(peeled)) return refs.at(peeled);
    if (refs.count(tag)) return refs.at(tag);
    throw CompileError { cat("Git did not advertise a commit for ", s.text) };
}

// Hex8 is only the bucket name. Keep a full URL marker per slot so even
// repositories whose hashes collide have independent source and build dirs.
inline string ProjectRepoKey(const string &url) {
    auto prefix = cat("locked/", Hex8(url));
    auto base = cat(GooseHome(), "/pkg/", prefix);
    std::error_code ec;
    filesystem::create_directories(base, ec);
    if (ec) throw CompileError { cat("cannot create Git package cache: ", ec.message()) };
    FileLock lock(base + "/repos.lock", "waiting for the Git package cache");
    for (size_t slot = 0;; slot++) {
        auto key = cat(prefix, "/", slot);
        auto marker = cat(GooseHome(), "/pkg/", key, "/url");
        string value;
        if (LoadFile(marker, value)) {
            if (value == url) return key;
        } else {
            if (PathExists(marker)) throw CompileError { cat("cannot read Git URL marker ", marker) };
            if (!WriteFileIfChanged(marker, url)) throw CompileError { cat("cannot record Git URL at ", marker) };
            return key;
        }
    }
}

inline bool CleanGitCheckout(const string &git, const string &dir, const PackageSource &s, const string &oid) {
    auto line = [&](const vector<string> &args) {
        vector<string> command { "-C", dir };
        command.insert(command.end(), args.begin(), args.end());
        auto out = RunGit(git, command);
        while (!out.empty() && (out.back() == '\r' || out.back() == '\n')) out.pop_back();
        return out;
    };
    if (line({ "config", "--local", "--get", "remote.origin.url" }) != s.url ||
        line({ "rev-parse", "--verify", "HEAD^{commit}" }) != oid ||
        line({ "rev-parse", "--show-object-format" }) != GitObjectFormat(oid)) return false;
    if (!line({ "status", "--porcelain", "--untracked-files=all", "--ignored",
                "--ignore-submodules=none" }).empty()) return false;
    std::istringstream modules(line({ "submodule", "status", "--recursive" }));
    for (string row; std::getline(modules, row);)
        if (row.empty() || row.front() != ' ') return false;
    return true;
}

inline string LockedGitRoot(const PackageSource &s, const string &name, const string &oid, string &cachekey) {
    auto format = GitObjectFormat(oid);
    if (format.empty()) throw CompileError { cat("invalid locked commit for ", name) };
    auto git = ProjectGit();
    cachekey = cat(ProjectRepoKey(s.url), "/", format, "/", oid);
    auto dest = cat(GooseHome(), "/pkg/", cachekey);
    std::error_code ec;
    filesystem::create_directories(filesystem::path(dest).parent_path(), ec);
    if (ec) throw CompileError { cat("cannot create cache for ", name, ": ", ec.message()) };
    FileLock lock(dest + ".lock", cat("waiting for ", name, " at ", oid));
    if (PathExists(dest)) {
        if (!CleanGitCheckout(git, dest, s, oid))
            throw CompileError { cat("modified checkout for ", name, " from ", s.url, " at ", oid) };
    } else {
        if (package_nofetch)
            throw CompileError { cat("missing ", name, " from ", s.url, " at ", oid, ": run bit fetch") };
        auto tmp = dest + ".tmp";
        RemoveTree(tmp);
        try {
            RunGit(git, { "init", "-q", cat("--object-format=", format), tmp });
            RunGit(git, { "-C", tmp, "remote", "add", "origin", s.url });
            RunGit(git, { "-C", tmp, "fetch", "-q", "--depth=1", "origin", oid });
            RunGit(git, { "-C", tmp, "checkout", "-q", "--detach", oid });
            RunGit(git, { "-C", tmp, "submodule", "update", "--init", "--recursive", "--depth=1" });
            if (!CleanGitCheckout(git, tmp, s, oid))
                throw CompileError { cat("checkout does not match locked commit ", oid) };
            if (auto err = RenamePath(tmp, dest)) throw CompileError { err.message() };
        } catch (CompileError &e) {
            RemoveTree(tmp);
            throw CompileError { cat("cannot fetch ", name, " from ", s.url, " at ", oid, ": ", e.msg) };
        }
    }
    if (!PathExists(cat(dest, "/", name, ".goose"))) throw CompileError { cat("missing package entry for ", name) };
    return PackageDir(dest);
}

}  // namespace goose
