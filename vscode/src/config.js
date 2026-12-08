'use strict';

const fs = require('node:fs');
const path = require('node:path');

const settingScopes = ['globalValue', 'workspaceValue', 'workspaceFolderValue',
    'globalLanguageValue', 'workspaceLanguageValue', 'workspaceFolderLanguageValue'];
const restrictedKeys = new Set(['compilerPath', 'entryFile', 'stdlibPath', 'runArguments']);

function configuration(vscode, uri) {
    const current = vscode.workspace.getConfiguration('sunbit', uri);
    const legacy = vscode.workspace.getConfiguration('goose', uri);
    return {
        get(key, fallback) {
            const own = current.inspect(key);
            // Legacy keys can be present even when no installed extension
            // declares them restricted. Only user values are eligible here.
            if (!vscode.workspace.isTrusted && restrictedKeys.has(key)) {
                return own?.globalValue ?? legacy.inspect(key)?.globalValue ?? fallback;
            }
            if (own && settingScopes.some(scope => own[scope] !== undefined)) return current.get(key, fallback);
            const previous = legacy.inspect(key);
            if (previous && settingScopes.some(scope => previous[scope] !== undefined)) return legacy.get(key, fallback);
            return current.get(key, fallback);
        }
    };
}

function expand(value, folder, file) {
    return value.replace(/\$\{workspaceFolder\}/g, () => folder)
        .replace(/\$\{file\}/g, () => file);
}

function absolute(value, folder, file) {
    return path.resolve(folder, expand(value, folder, file));
}

function compilerPath(configured, folder) {
    if (configured) {
        const expanded = expand(configured, folder, '');
        return /[\\/]/.test(expanded) ? path.resolve(folder, expanded) : expanded;
    }
    const name = process.platform === 'win32' ? 'bit.exe' : 'bit';
    for (const relative of [name, `build/Release/${name}`, `build/Debug/${name}`, `build/${name}`]) {
        const candidate = path.join(folder, relative);
        if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) return candidate;
    }
    return 'bit';
}

function projectManifest(folder, compiler) {
    if (!folder || !/^bit(?:\.exe)?$/i.test(path.basename(compiler))) return undefined;
    const manifest = path.join(folder.uri.fsPath, 'bit.project');
    // An occupied or dangling manifest should produce the CLI's project error.
    return fs.lstatSync(manifest, { throwIfNoEntry: false }) ? manifest : undefined;
}

function settings(vscode, uri, definition = {}, taskFolder) {
    const workspaceFolder = taskFolder || vscode.workspace.getWorkspaceFolder(uri);
    const cwd = workspaceFolder ? workspaceFolder.uri.fsPath : path.dirname(uri.fsPath);
    const config = configuration(vscode, taskFolder?.uri || uri);
    const compiler = compilerPath(config.get('compilerPath', ''), cwd);
    const project = (!definition.file || definition.action === 'test') && definition.action !== 'generateC'
        ? projectManifest(workspaceFolder, compiler) : undefined;
    const source = absolute(definition.file || config.get('entryFile', '') || uri.fsPath, cwd, uri.fsPath);
    const file = project || source;
    return {
        workspaceFolder, cwd, file, source, project, compiler,
        stdlib: config.get('stdlibPath', '') ? absolute(config.get('stdlibPath'), cwd, uri.fsPath) : '',
        timeout: Math.min(300000, Math.max(1000, config.get('checkTimeout', 15000))),
        checkOnSave: config.get('checkOnSave', true),
        runArguments: config.get('runArguments', []),
        output: definition.output ? absolute(definition.output, cwd, source) : source.replace(/(?:\.goose)?$/, '.c')
    };
}

// The command line of a compiler action; a check with `diagnostics: 'json'`
// asks for its errors and warnings as JSON on stdout (docs/implementation.md
// §1), which a compiler without the flag rejects.
function argumentsFor(action, config, options = {}) {
    if (action === 'test') {
        const args = ['test', '--project', config.project, '--locked'];
        if (options.backend) args.push('--' + options.backend);
        if (options.file) args.push('./' + path.relative(config.cwd, config.source).split(path.sep).join('/'));
        return args;
    }
    const args = [];
    switch (action) {
        case 'check': case 'build': args.push(action); break;
        case 'buildDebug': args.push('build', '-g', '-o', config.output); break;
        case 'run': if (config.project) args.push('run'); break;
        case 'generateC': break;
        default: throw new Error(`Unknown Goose task action: ${action}`);
    }
    if (options.diagnostics) args.push('--diagnostics', options.diagnostics);
    if (config.stdlib) args.push('--stdlib', config.stdlib);
    if (action === 'run' && !config.project) args.push('--jit');
    if (action === 'generateC') args.push('-o', config.output);
    if (config.project) args.push('--project', config.project, '--locked');
    else args.push(config.file);
    if (action === 'run' && config.runArguments.length) args.push('--', ...config.runArguments);
    return args;
}

// Mirror StdlibDirs in src/main.cpp, including lookup next to a PATH executable.
function stdlibDirectories(config, env = process.env) {
    let executable = config.compiler;
    if (!path.isAbsolute(executable)) {
        const names = process.platform === 'win32' && !path.extname(executable)
            ? [`${executable}.exe`, executable] : [executable];
        executable = (env.PATH || '').split(path.delimiter)
            .flatMap(dir => names.map(name => path.resolve(dir, name)))
            .find(candidate => fs.existsSync(candidate)) || '';
    }
    const dirs = [config.stdlib, env.GOOSE_STDLIB].filter(Boolean)
        .map(dir => path.resolve(config.cwd, dir));
    if (executable) {
        for (let i = 0; i < 4; i++) {
            dirs.push(path.resolve(path.dirname(executable), ...Array(i).fill('..'), 'stdlib'));
        }
    }
    dirs.push(path.join(config.cwd, 'stdlib'));
    return [...new Set(dirs)];
}

module.exports = { absolute, compilerPath, configuration, projectManifest, settings, argumentsFor, stdlibDirectories };
