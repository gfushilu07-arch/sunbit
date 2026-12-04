// Inspect the selected nodes and edges of an existing project lock.
#pragma once

namespace goose {

inline string ProjectDepsText(const ProjectLock &lock, const string &why) {
    auto quote = [](const string &value) {
        string text;
        JsonQuote(text, value);
        return text;
    };
    if (!why.empty() && !lock.packages.contains(why))
        throw CompileError { cat("no package ", quote(why), " in bit.lock") };

    string out = cat("project ", quote(lock.name), "\n");
    if (lock.packages.empty()) return out + "no locked dependencies\n";
    for (const auto &[name, node] : lock.packages) {
        if (!why.empty() && name != why) continue;
        auto root = lock.roots.lower_bound(LockRequirement { name });
        bool direct = root != lock.roots.end() && root->name == name;
        Append(out, direct ? "direct " : "transitive ", quote(name));
        if (!node.path.empty()) Append(out, " path ", quote(node.path));
        else if (node.registry.empty()) Append(out, " git ", quote(node.url), " ref ", quote(node.ref),
                                               " commit ", node.commit);
        else Append(out, " release ", quote(node.version), " source ", quote(node.url), " commit ", node.commit,
                    " index ", quote(node.registry), " index-commit ", node.index_commit);
        out += '\n';
    }
    if (why.empty()) return out;

    map<string, vector<string>> parents;
    for (const auto &[name, node] : lock.packages)
        for (const auto &edge : node.requires_packages) parents[edge.name].push_back(name);

    set<string> relevant { why };
    vector<string> pending { why };
    while (!pending.empty()) {
        auto name = std::move(pending.back());
        pending.pop_back();
        auto found = parents.find(name);
        if (found == parents.end()) continue;
        for (const auto &parent : found->second)
            if (relevant.insert(parent).second) pending.push_back(parent);
    }

    auto edges = [&](const string &from, const set<LockRequirement> &requirements) {
        for (const auto &edge : requirements) {
            if (!relevant.contains(edge.name)) continue;
            Append(out, from, " -> ", quote(edge.name));
            if (!edge.path.empty()) Append(out, " path ", quote(edge.path));
            if (!edge.url.empty()) Append(out, " git ", quote(edge.url), " ref ", quote(edge.ref));
            out += '\n';
        }
    };
    edges("project", lock.roots);
    for (const auto &name : relevant) edges(quote(name), lock.packages.at(name).requires_packages);
    return out;
}

inline int RunProjectDeps(const vector<string> &args) {
    string manifest, why;
    for (size_t i = 0; i < args.size(); ++i) {
        const auto &arg = args[i];
        if (arg == "--locked" || arg == "--offline") continue;
        if (arg == "--project" || arg == "--why") {
            auto &value = arg == "--why" ? why : manifest;
            if (value.empty() && i + 1 < args.size() && !args[i + 1].empty() && args[i + 1][0] != '-') {
                value = args[++i];
                continue;
            }
        }
        fprintf(stderr, "bit deps: invalid or repeated argument %s (see bit help deps)\n", arg.c_str());
        return 1;
    }
    try {
        auto project = ReadProject(manifest.empty() ? "bit.project" : manifest, {}, ProjectFiles::ManifestOnly);
        ProjectResolution reader(project, ProjectResolution::UseLock);
        reader.Read();
        auto report = ProjectDepsText(reader.previous, why);
        if (fputs(report.c_str(), stdout) == EOF || fflush(stdout) == EOF)
            throw CompileError { cat("cannot write dependency report: ", strerror(errno)) };
        return 0;
    } catch (const CompileError &e) {
        fprintf(stderr, "bit deps: %s\n", e.msg.c_str());
    } catch (const filesystem::filesystem_error &e) {
        fprintf(stderr, "bit deps: %s\n", e.what());
    }
    return 1;
}

}  // namespace goose
