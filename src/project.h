// Sunbit project input shared by the command line and workspace analysis.
#pragma once

namespace goose {

struct ProjectPackage {
    PackageSource source;
    int line;
};

struct ProjectManifest {
    string path, name, entry;
    map<string, ProjectPackage> packages;
};

inline ProjectManifest ReadProject(const string &path, const SourceProvider &sources = {}) {
    ProjectManifest project;
    project.path = ForwardSlashes(AbsolutePath(path));
    string source;
    if (auto overlay = sources ? sources(project.path) : nullptr) {
        source = *overlay;
        StripBom(source);
    } else if (!LoadSource(project.path, source))
        throw CompileError { cat("cannot read project manifest: ", project.path) };
    auto file = ParseBuildFile(project.path, source);
    file.CheckKeys({ "format", "name", "entry", "paths" });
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
    if (format.kind != BuildValue::INT || format.i != 1)
        throw problem(format, "unsupported project format (expected format = 1)");
    project.name = text(required("name"), "name");
    auto dir = filesystem::path(file.path).parent_path();
    auto &entry = required("entry");
    project.entry = (dir / relative(entry, "entry")).lexically_normal().generic_string();
    std::error_code ec;
    if (!(sources && sources(project.entry)) && !filesystem::is_regular_file(project.entry, ec))
        throw problem(entry, cat("entry is not a source file: ", project.entry));
    if (auto paths = file.Get("paths")) {
        if (paths->kind != BuildValue::LIST) throw problem(*paths, "paths must be a list");
        for (auto &row : paths->list) {
            if (row.kind != BuildValue::LIST || row.list.size() != 2)
                throw problem(row, "paths entries are [package name, relative directory]");
            auto &name = text(row.list[0], "package name");
            if (!IsIdentStart(name.front()) || !std::all_of(name.begin(), name.end(), IsIdentCont) ||
                Lexer(file.path, name.c_str()).tok != T_IDENT)
                throw problem(row, cat("invalid import name in paths: ", name));
            PackageSource source;
            source.text = relative(row.list[1], "paths");
            source.ispath = true;
            source.dir = PackageDir((dir / source.text).string());
            if (!project.packages.emplace(name, ProjectPackage { source, row.line }).second)
                throw problem(row, cat("duplicate package in paths: ", name));
        }
    }
    return project;
}

}  // namespace goose
