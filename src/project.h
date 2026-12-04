// Sunbit project input shared by the command line and workspace analysis.
#pragma once

namespace goose {

struct ProjectPackage {
    PackageSource source;
    int line;
    string registry, version;  // Registry URL and exact release for an index declaration.
};

struct ProjectManifest {
    string path, name, entry, contents;
    map<string, ProjectPackage> packages;
};

// The lock is versioned. HTTP userinfo can be a token even without a
// password; an SSH login such as ssh://git@host is a transport identity.
inline bool ProjectUrlHasCredentials(const string &url) {
    auto scheme = url.find("://");
    if (scheme == string::npos) return false;
    auto start = scheme + 3;
    auto authority = url.substr(start, url.find_first_of("/?#", start) - start);
    auto at = authority.rfind('@');
    if (at == string::npos) return false;
    auto protocol = url.substr(0, scheme);
    for (char &c : protocol) c = (char)tolower((unsigned char)c);
    return protocol != "ssh" || authority.substr(0, at).find(':') != string::npos;
}

inline bool RegistryName(const string &name) {
    return !name.empty() && name[0] >= 'a' && name[0] <= 'z' &&
           std::all_of(name.begin(), name.end(), [](char c) {
               return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
           });
}

inline bool ReleaseVersion(const string &version) {
    size_t at = 0;
    for (int part = 0; part < 3; ++part) {
        size_t start = at;
        while (at < version.size() && version[at] >= '0' && version[at] <= '9') ++at;
        if (at == start || (at > start + 1 && version[start] == '0')) return false;
        if (part < 2 && (at == version.size() || version[at++] != '.')) return false;
    }
    return at == version.size();
}

// Index-published locations are data. Only accept explicit Git transport URLs.
inline bool RegistryUrl(const string &url) {
    auto scheme = url.find("://");
    if (scheme == string::npos || url.size() <= scheme + 3 || ProjectUrlHasCredentials(url) ||
        std::any_of(url.begin(), url.end(), [](unsigned char c) { return c <= ' ' || c == 127; })) return false;
    auto protocol = url.substr(0, scheme);
    return protocol == "file" || protocol == "https" || protocol == "http" || protocol == "ssh" || protocol == "git";
}

enum class ProjectFiles { RequireEntry, ManifestOnly };

inline ProjectManifest ReadProject(const string &path, const SourceProvider &sources = {},
                                   ProjectFiles files = ProjectFiles::RequireEntry) {
    ProjectManifest project;
    project.path = ForwardSlashes(AbsolutePath(path));
    if (auto overlay = sources ? sources(project.path) : nullptr) {
        project.contents = *overlay;
        StripBom(project.contents);
    } else if (!LoadSource(project.path, project.contents))
        throw CompileError { cat("cannot read project manifest: ", project.path) };
    auto file = ParseBuildFile(project.path, project.contents);
    auto required = [&](const string &key) -> const BuildValue & {
        auto value = file.Get(key);
        if (!value) throw CompileError { cat(file.path, ": missing project key ", key) };
        return *value;
    };
    auto problem = [&](const BuildValue &at, const string &message) {
        Diagnostic d;
        d.where.line = at.line;
        d.message = message;
        d.text = RenderDiagnostic(d, file.path, {});
        return CompileError { d.text, { d } };
    };
    auto text = [&](const BuildValue &value, const string &key) -> const string & {
        if (value.kind != BuildValue::STR || value.s.empty() || value.s.find('\0') != string::npos)
            throw problem(value, cat(key, " requires a nonempty string without NUL bytes"));
        return value.s;
    };
    auto relative = [&](const BuildValue &value, const string &key) {
        auto name = ForwardSlashes(text(value, key));
        if (IsAbsoluteSource(name)) throw problem(value, cat(key, " requires a relative path"));
        return name;
    };
    auto &format = required("format");
    if (format.kind != BuildValue::INT || (format.i != 1 && format.i != 2))
        throw problem(format, "unsupported project format (expected 1 or 2)");
    if (format.i == 1) file.CheckKeys({ "format", "name", "entry", "paths", "git" });
    else file.CheckKeys({ "format", "name", "entry", "paths", "git", "registries", "releases" });
    map<string, string> registries;
    if (auto rows = file.Get("registries")) {
        if (rows->kind != BuildValue::LIST) throw problem(*rows, "registries must be a list");
        for (auto &row : rows->list) {
            if (row.kind != BuildValue::LIST || row.list.size() != 2)
                throw problem(row, "registries entries are [alias, index URL]");
            auto &alias = text(row.list[0], "registry alias");
            if (!RegistryName(alias)) throw problem(row, "invalid registry alias");
            auto &url = text(row.list[1], "registry URL");
            if (!RegistryUrl(url)) throw problem(row, "expected a Git transport URL without embedded credentials");
            if (!registries.emplace(alias, url).second) throw problem(row, cat("duplicate registry alias: ", alias));
        }
    }
    project.name = text(required("name"), "name");
    auto dir = filesystem::path(file.path).parent_path();
    auto &entry = required("entry");
    project.entry = (dir / relative(entry, "entry")).lexically_normal().generic_string();
    std::error_code ec;
    if (files == ProjectFiles::RequireEntry && !(sources && sources(project.entry)) &&
        !filesystem::is_regular_file(project.entry, ec))
        throw problem(entry, cat("entry is not a source file: ", project.entry));
    for (auto &key : file.order) {
        if (key != "paths" && key != "git" && key != "releases") continue;
        auto &rows = *file.Get(key);
        if (rows.kind != BuildValue::LIST) throw problem(rows, cat(key, " must be a list"));
        bool local = key == "paths";
        for (auto &row : rows.list) {
            if (row.kind != BuildValue::LIST || row.list.size() != (local ? 2u : 3u))
                throw problem(row, local ? "paths entries are [package name, relative directory]"
                                         : key == "releases" ? "releases entries are [package name, registry alias, exact version]"
                                         : "git entries are [package name, repository, ref]");
            auto &name = text(row.list[0], "package name");
            if (!IsIdentStart(name.front()) || !std::all_of(name.begin(), name.end(), IsIdentCont) ||
                Lexer(file.path, name.c_str()).tok != T_IDENT)
                throw problem(row, cat("invalid import name in ", key, ": ", name));
            ProjectPackage package { {}, row.line };
            auto &source = package.source;
            if (local) {
                source.text = relative(row.list[1], "paths");
                source.ispath = true;
                source.dir = PackageDir((dir / source.text).string());
            } else if (key == "releases") {
                if (!RegistryName(name)) throw problem(row, "registry package names must be lowercase ASCII import names");
                auto &alias = text(row.list[1], "registry alias");
                auto registry = registries.find(alias);
                if (registry == registries.end()) throw problem(row, cat("unknown registry alias: ", alias));
                package.registry = registry->second;
                package.version = text(row.list[2], "release version");
                if (!ReleaseVersion(package.version)) throw problem(row, "expected an exact three-part release version");
                source.text = cat(alias, "/", name, "@", package.version);
            } else {
                auto &repo = text(row.list[1], "git repository");
                auto &ref = text(row.list[2], "git ref");
                if (ProjectUrlHasCredentials(repo))
                    throw problem(row, cat("use a Git credential helper or SSH agent for ", name));
                try {
                    source = GitPackageSource(repo, ref);
                } catch (CompileError &e) {
                    throw problem(row, e.msg);
                }
            }
            if (!project.packages.emplace(name, std::move(package)).second)
                throw problem(row, cat("duplicate package in ", key, ": ", name));
        }
    }
    return project;
}

}  // namespace goose
