// The resolved package graph, its portable disk format, and the selection
// made for each package as ParseProgram visits the program's imports.
#pragma once

namespace goose {

struct LockRequirement {
    string name, path, url, ref;
    auto operator<=>(const LockRequirement &) const = default;
};

struct LockedPackage {
    string path, url, ref, commit;
    string registry, index_commit, version;
    set<LockRequirement> requires_packages;
    bool operator==(const LockedPackage &) const = default;
    auto SourceIdentity() const { return tie(path, url, ref, commit, registry, index_commit, version); }
};

struct ProjectLock {
    string name, entry;
    set<LockRequirement> roots;
    map<string, LockedPackage> packages;

    static void EncodeEdges(JsonOut &j, const set<LockRequirement> &edges) {
        j.BeginArray();
        for (auto &e : edges) {
            if (e.url.empty() && e.path.empty()) {
                j.Str(e.name);
                continue;
            }
            j.BeginObject();
            j.Member("name", e.name);
            if (e.url.empty()) j.Member("path", e.path);
            else {
                j.Member("url", e.url);
                j.Member("ref", e.ref);
            }
            j.EndObject();
        }
        j.EndArray();
    }

    string Encode() const {
        JsonOut project, rootlist;
        project.BeginObject();
        project.Member("name", name);
        project.Member("entry", entry);
        project.EndObject();
        EncodeEdges(rootlist, roots);
        bool releases = std::any_of(packages.begin(), packages.end(), [](const auto &p) { return !p.second.registry.empty(); });
        string out = cat("{\n  \"format\": ", releases ? 2 : 1, ",\n  \"project\": ", project.s,
                         ",\n  \"roots\": ", rootlist.s, ",\n  \"packages\": [");
        for (auto &[key, p] : packages) {
            JsonOut j;
            j.BeginObject();
            j.Member("name", key);
            if (p.url.empty()) {
                j.Member("kind", "path");
                j.Member("path", p.path);
            } else {
                j.Member("kind", p.registry.empty() ? "git" : "release");
                if (!p.registry.empty()) {
                    j.Member("registry", p.registry);
                    j.Member("indexCommit", p.index_commit);
                    j.Member("version", p.version);
                }
                j.Member("url", p.url);
                if (p.registry.empty()) j.Member("ref", p.ref);
                j.Member("objectFormat", GitObjectFormat(p.commit));
                j.Member("commit", p.commit);
            }
            j.Key("requires");
            EncodeEdges(j, p.requires_packages);
            j.EndObject();
            if (out.back() != '[') out += ',';
            Append(out, "\n    ", j.s);
        }
        if (!packages.empty()) out += "\n  ";
        return out + "]\n}\n";
    }

    void Save(const string &lockfile, const optional<string> &original) const {
        if (ReadFileSnapshot(lockfile) != original)
            throw CompileError { cat(lockfile, " changed during dependency resolution: retry bit lock") };
        auto contents = Encode();
        if (original && contents == *original) return;
        if (!sunbit_write_file_atomic(lockfile.c_str(), contents.data(), contents.size()))
            throw CompileError { cat("could not atomically write ", lockfile) };
    }

    static ProjectLock Decode(const string &contents) {
        if (contents.find('\0') != string::npos) throw CompileError { "NUL in lock file" };
        auto doc = ParseJson(contents);
        auto keys = [](const Json &o, const set<string> &required) {
            set<string> found;
            for (auto &[key, v] : o.obj)
                if (!found.insert(key).second) throw CompileError { cat("duplicate lock key: ", key) };
            if (o.kind != Json::OBJECT || found != required)
                throw CompileError { "missing or unexpected lock keys" };
        };
        auto text = [](const Json &v) -> string {
            if (v.kind != Json::STRING || v.str.empty() || v.str.find('\0') != string::npos)
                throw CompileError { "expected a nonempty lock string" };
            return v.str;
        };
        auto array = [](const Json &o, const string &key) -> const vector<Json> & {
            auto &v = *o.Get(key);
            if (v.kind != Json::ARRAY) throw CompileError { cat(key, " must be an array") };
            return v.arr;
        };
        auto path = [&](const Json &v) {
            auto p = text(v);
            if (IsAbsoluteSource(p) || p.find('\\') != string::npos ||
                filesystem::path(p).lexically_normal().generic_string() != p)
                throw CompileError { "expected a normalized relative lock path" };
            return p;
        };
        auto check_ref = [](string ref, const string &commit) {
            for (char &c : ref) c = (char)tolower((unsigned char)c);
            if (!GitObjectFormat(ref).empty() && ref != commit)
                throw CompileError { "locked Git commit differs from the requested object ID" };
        };
        auto read_edges = [&](const Json &o, const string &key) {
            set<LockRequirement> edges;
            for (auto &e : array(o, key)) {
                LockRequirement edge;
                if (e.kind == Json::STRING) edge.name = text(e);
                else if (e.Get("path")) {
                    keys(e, { "name", "path" });
                    edge.name = text(*e.Get("name"));
                    edge.path = path(*e.Get("path"));
                } else {
                    keys(e, { "name", "url", "ref" });
                    edge.name = text(*e.Get("name"));
                    edge.url = text(*e.Get("url"));
                    edge.ref = text(*e.Get("ref"));
                }
                if (!edges.insert(edge).second) throw CompileError { "duplicate lock requirement" };
            }
            return edges;
        };
        keys(doc, { "format", "project", "roots", "packages" });
        auto &format = *doc.Get("format");
        if (format.kind != Json::NUMBER || (format.num != 1 && format.num != 2)) throw CompileError { "unsupported lock format" };
        auto &project = *doc.Get("project");
        keys(project, { "name", "entry" });
        ProjectLock lock;
        lock.name = text(*project.Get("name"));
        lock.entry = path(*project.Get("entry"));
        lock.roots = read_edges(doc, "roots");
        for (auto &node : array(doc, "packages")) {
            LockedPackage p;
            if (node.Str("kind") == "path") {
                keys(node, { "name", "kind", "path", "requires" });
                p.path = path(*node.Get("path"));
            } else if (node.Str("kind") == "git" || (format.num == 2 && node.Str("kind") == "release")) {
                if (node.Str("kind") == "release") {
                    keys(node, { "name", "kind", "url", "registry", "indexCommit", "version", "commit", "objectFormat", "requires" });
                    p.registry = text(*node.Get("registry"));
                    p.version = text(*node.Get("version"));
                    p.index_commit = text(*node.Get("indexCommit"));
                    if (!RegistryName(node.Str("name")) || !ReleaseVersion(p.version) || !RegistryUrl(p.registry) ||
                        !RegistryUrl(node.Str("url")) || GitObjectFormat(p.index_commit).empty())
                        throw CompileError { "invalid locked registry release" };
                } else keys(node, { "name", "kind", "url", "ref", "commit", "objectFormat", "requires" });
                p.url = text(*node.Get("url"));
                p.commit = text(*node.Get("commit"));
                p.ref = p.registry.empty() ? text(*node.Get("ref")) : p.commit;
                if (GitObjectFormat(p.commit) != text(*node.Get("objectFormat")))
                    throw CompileError { "invalid locked Git object format or commit" };
                check_ref(p.ref, p.commit);
                if (ProjectUrlHasCredentials(p.url)) throw CompileError { "embedded credentials in lock" };
            } else throw CompileError { "unknown lock package kind" };
            p.requires_packages = read_edges(node, "requires");
            if (!lock.packages.emplace(text(*node.Get("name")), std::move(p)).second)
                throw CompileError { "duplicate package name in lock" };
        }
        vector<LockRequirement> pending(lock.roots.begin(), lock.roots.end());
        set<string> reachable;
        while (!pending.empty()) {
            auto edge = std::move(pending.back());
            pending.pop_back();
            auto to = lock.packages.find(edge.name);
            if (to == lock.packages.end()) throw CompileError { cat("missing lock target ", edge.name) };
            if ((!edge.path.empty() && edge.path != to->second.path) ||
                (!edge.url.empty() && edge.url != to->second.url))
                throw CompileError { cat("conflicting lock sources for ", edge.name) };
            if (!edge.url.empty()) check_ref(edge.ref, to->second.commit);
            if (reachable.insert(edge.name).second) {
                auto &children = to->second.requires_packages;
                pending.insert(pending.end(), children.begin(), children.end());
            }
        }
        if (reachable.size() != lock.packages.size()) throw CompileError { "unreachable package in lock" };
        return lock;
    }
};

struct ProjectResolution {
    enum Mode { WriteLock, UseLock, TestLock };
    const ProjectManifest &project;
    Mode mode;
    ProjectLock previous, current;
    set<string> updates;
    map<string, RegistrySnapshot> indexes;
    string lockfile;
    optional<string> original;

    ProjectResolution(const ProjectManifest &manifest, Mode mode) : project(manifest), mode(mode) {
        lockfile = cat(DirOf(project.path), "bit.lock");
        current.name = project.name;
        current.entry = Relative(project.entry);
    }

    string Relative(const string &path) const {
        auto relative = filesystem::path(path).lexically_normal().lexically_relative(
            filesystem::path(project.path).parent_path()).generic_string();
        if (relative.size() > 1 && relative.back() == '/') relative.pop_back();
        if (relative.empty() || IsAbsoluteSource(relative))
            throw CompileError { cat("cannot store a portable path for ", path) };
        return relative;
    }

    void Read() {
        auto contents = ReadFileSnapshot(lockfile);
        if (!contents) {
            if (mode != WriteLock) throw CompileError { cat("missing ", lockfile, ": run bit lock") };
            return;
        }
        try { previous = ProjectLock::Decode(*contents); }
        catch (CompileError &e) { throw CompileError { cat(lockfile, ": ", e.msg) }; }
        if (mode == WriteLock) original = std::move(contents);
        if (mode != WriteLock && (previous.name != current.name || previous.entry != current.entry))
            Stale("project name or entry");
    }

    [[noreturn]] void Stale(const string &what) const {
        if (mode == TestLock)
            throw CompileError { cat("test dependency outside the application lock: ", what) };
        throw CompileError { cat(lockfile, " is stale (", what, "): run bit lock") };
    }

    void VerifyGraph() const {
        if (mode == TestLock) {
            auto contains = [](const auto &locked, const auto &used) {
                return std::includes(locked.begin(), locked.end(), used.begin(), used.end());
            };
            for (auto &edge : current.roots)
                if (!previous.roots.contains(edge)) Stale(cat("direct import ", edge.name));
            for (auto &[name, used] : current.packages) {
                auto old = previous.packages.find(name);
                if (old == previous.packages.end() || old->second.SourceIdentity() != used.SourceIdentity() ||
                    !contains(old->second.requires_packages, used.requires_packages)) Stale(name);
            }
            return;
        }
        if (previous.roots != current.roots || previous.packages != current.packages)
            Stale("reachable packages or import requirements changed");
    }

    void Write(const Ast &ast) const {
        for (auto &name : updates) {
            auto node = current.packages.find(name);
            if (node == current.packages.end())
                throw CompileError { cat("cannot update ", name, ": no reachable package with that name") };
            if (node->second.url.empty())
                throw CompileError { cat("cannot update ", name, ": a path package uses the working tree") };
        }
        auto verify = [&](const string &path, const string &snapshot) {
            string contents;
            if (!LoadSource(path, contents) || contents != snapshot)
                throw CompileError { cat("source changed during bit lock: ", path, ". Retry bit lock") };
        };
        verify(project.path, project.contents);
        for (auto &[path, source] : ast.sources) verify(path, *source);
        current.Save(lockfile, original);
    }

    PackageSource SelectRelease(const string &name, const ProjectPackage &declaration) {
        auto old = previous.packages.find(name);
        bool same = old != previous.packages.end() && old->second.registry == declaration.registry &&
                    old->second.version == declaration.version;
        auto &node = current.packages[name];
        node.registry = declaration.registry;
        node.version = declaration.version;
        if (same && !updates.count(name)) {
            node.index_commit = old->second.index_commit;
            node.commit = old->second.commit;
            return GitPackageSource(old->second.url, node.commit);
        }
        if (mode != WriteLock) Stale(name);
        if (!updates.empty() && !updates.count(name) && old != previous.packages.end())
            throw CompileError { cat("the source of ", name, " also changed: include --update ", name) };
        auto index = indexes.find(node.registry);
        if (index == indexes.end())
            index = indexes.emplace(node.registry, RegistrySnapshot::Fetch(node.registry)).first;
        auto source = index->second.Release(name, node.version);
        if (same && (source.url != old->second.url || source.ref != old->second.commit))
            throw CompileError { cat("registry changed the immutable release ", name, "@", node.version) };
        node.index_commit = index->second.commit;
        node.commit = source.ref;
        return source;
    }

    string Load(const PackageSource &s, const string &name, string &cachekey) {
        auto &node = current.packages[name];
        auto old = previous.packages.find(name);
        if (s.ispath) {
            if (IsAbsoluteSource(s.text)) throw CompileError { cat("absolute path for ", name, " cannot be locked") };
            node.path = Relative(s.dir);
            if (mode != WriteLock && (old == previous.packages.end() || old->second.path != node.path))
                Stale(name);
            return PackageRoot(s, name);
        }
        if (ProjectUrlHasCredentials(s.url)) throw CompileError { cat("embedded credentials for ", name) };
        node.url = s.url;
        node.ref = s.ref;
        if (!node.registry.empty()) return LockedGitRoot(s, name, node.commit, cachekey);
        if (!updates.count(name) && old != previous.packages.end() &&
            old->second.url == s.url && old->second.ref == s.ref)
            node.commit = old->second.commit;
        else {
            if (mode != WriteLock) Stale(name);
            if (!updates.empty() && !updates.count(name) && old != previous.packages.end())
                throw CompileError { cat("the source of ", name, " also changed: include --update ", name) };
            node.commit = ResolveGitCommit(s);
        }
        return LockedGitRoot(s, name, node.commit, cachekey);
    }

    void Edge(const string &from, const string &to, const PackageSource *request) {
        auto target = current.packages.find(to);
        if (target == current.packages.end()) return;  // A toolchain-provided module.
        auto parent = current.packages.find(from);
        LockRequirement edge { to };
        if (parent == current.packages.end()) {
            // The selected source is already in the node; preserve any other
            // ref required by a module in the program's own source tree.
            if (request && !request->ispath && request->ref != target->second.ref) {
                edge.url = request->url;
                edge.ref = request->ref;
            }
            current.roots.insert(std::move(edge));
            return;
        }
        if (request && request->ispath) edge.path = Relative(request->dir);
        if (request && !request->ispath) {
            edge.url = request->url;
            edge.ref = request->ref;
        }
        parent->second.requires_packages.insert(std::move(edge));
    }

    void CheckRef(const string &parent, const string &name, const PackageSource &request) const {
        auto target = current.packages.find(name);
        if (target == current.packages.end()) throw CompileError { cat("no Git selection for ", name) };
        auto old = previous.packages.find(name);
        auto consumer = previous.packages.find(parent);
        LockRequirement edge { name, "", request.url, request.ref };
        if (!updates.count(name) && old != previous.packages.end() && old->second.commit == target->second.commit &&
            (parent.empty() ? previous.roots.count(edge) :
             consumer != previous.packages.end() && consumer->second.requires_packages.count(edge))) return;
        if (mode != WriteLock) Stale(cat("new ref ", request.ref, " for ", name));
        if (ResolveGitCommit(request) != target->second.commit) {
            auto why = cat("conflicting commits for ", name, " at ", request.ref, " and ", target->second.ref);
            if (!updates.empty() && !updates.count(name)) Append(why, ": also check --update ", name);
            throw CompileError { why };
        }
    }
};

}  // namespace goose
