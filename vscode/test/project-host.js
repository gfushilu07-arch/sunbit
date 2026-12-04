'use strict';

// Run in the two empty folders created by the project-host instructions in README.md.
const vscode = require('vscode');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { promisify } = require('node:util');
const exec = promisify(require('node:child_process').execFile);

async function until(read, label) {
    const deadline = Date.now() + 45000;
    while (Date.now() < deadline) {
        const value = await read();
        if (value) return value;
        await new Promise(resolve => setTimeout(resolve, 75));
    }
    throw new Error('Timed out waiting for ' + label);
}

async function run() {
    const folders = vscode.workspace.workspaceFolders;
    const bit = process.env.GOOSE_TEST_COMPILER;
    assert.ok(bit && path.isAbsolute(bit));
    assert.deepEqual(folders.map(folder => folder.name), ['project one', 'project two']);
    const trusted = process.env.SUNBIT_TEST_RESTRICTED !== '1';
    assert.equal(vscode.workspace.isTrusted, trusted);
    const sources = [];
    for (const [index, folder] of folders.entries()) {
        const cwd = folder.uri.fsPath;
        assert.deepEqual(await fs.readdir(cwd), [], 'requires an empty disposable folder');
        await fs.mkdir(path.join(cwd, 'local'));
        const helper = vscode.Uri.joinPath(folder.uri, 'local', 'dep.goose');
        await fs.writeFile(helper.fsPath, 'namespace dep;\nfn answer() -> i64 {\n    return ' + (41 + index) + ';\n}\n');
        sources.push(helper);
        await fs.writeFile(path.join(cwd, 'bit.project'), 'format = 1; name = "sample"; entry = "app.goose"; paths = [["dep", "local"]];\n');
        await fs.writeFile(path.join(cwd, 'app.goose'), 'import dep;\nfn main() { print(dep::answer()); }\n');
        await fs.writeFile(path.join(cwd, 'solo.goose'), 'fn main() { print(99); }\n');
        if (trusted) await exec(bit, ['lock'], { cwd });
        else if (process.platform !== 'win32') {
            await fs.writeFile(path.join(cwd, 'bit'), '#!/bin/sh\ntouch compiler-was-started\nexit 1\n', { mode: 0o755 });
        }
    }
    await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(sources[0]));
    await vscode.extensions.getExtension('aardappel.goose-language').activate();
    if (!trusted) {
        let started = false;
        const listeners = [vscode.tasks.onDidStartTask(() => { started = true; }),
            vscode.debug.onDidStartDebugSession(() => { started = true; })];
        try {
            for (const action of ['check', 'run', 'build', 'debug']) await vscode.commands.executeCommand('goose.' + action);
            // VS Code itself prompts for trust on fetchTasks() in Restricted
            // Mode. Exercise the extension commands directly and observe them.
            await new Promise(resolve => setTimeout(resolve, 500)); // Includes the fallback check's debounce.
            for (const folder of folders) {
                assert.ok(!(await fs.readdir(folder.uri.fsPath)).includes('compiler-was-started'));
            }
            assert.equal(started, false);
        } finally { listeners.forEach(listener => listener.dispose()); }
        console.log('Restricted workspace blocked compiler tasks and debugging');
        return;
    }

    for (const [index, folder] of folders.entries()) {
        const cwd = folder.uri.fsPath;
        const helper = sources[index];
        await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(helper));
        const allTasks = await vscode.tasks.fetchTasks({ type: 'goose' });
        for (const action of ['check', 'run', 'build']) {
            const task = allTasks.find(task => task.scope?.uri?.fsPath === cwd && task.definition.action === action);
            assert.ok(task, action + ' in ' + cwd);
            const manifest = path.join(cwd, 'bit.project');
            assert.deepEqual(task.execution.args, [action, '--project', manifest, '--locked']);
            assert.equal(task.execution.options.cwd, cwd);
            const { stdout } = await exec(task.execution.process, task.execution.args, { cwd });
            if (action === 'run') assert.equal(stdout.trim(), String(41 + index));
            if (action === 'build') {
                const binary = path.join(cwd, process.platform === 'win32' ? 'app.exe' : 'app');
                assert.equal((await exec(binary, [], { cwd })).stdout.trim(), String(41 + index));
            }
        }
        const solo = vscode.Uri.joinPath(folder.uri, 'solo.goose');
        let finished;
        const taskListener = vscode.tasks.onDidEndTaskProcess(event => {
            if (event.execution.task.definition.action === 'run') finished = event;
        });
        try {
            await vscode.commands.executeCommand('goose.run', solo.toString());
            await until(() => finished, 'standalone run');
            assert.equal(finished.exitCode, 0);
            assert.deepEqual(finished.execution.task.execution.args, ['--jit', solo.fsPath]);
        } finally { taskListener.dispose(); }

        const sourceBreak = new vscode.SourceBreakpoint(new vscode.Location(helper, new vscode.Position(2, 0)));
        vscode.debug.addBreakpoints([sourceBreak]);
        let stopped, ended;
        const tracker = vscode.debug.registerDebugAdapterTrackerFactory('lldb-dap', {
            createDebugAdapterTracker: session => ({
                onDidSendMessage(msg) {
                    if (msg.event === 'stopped') stopped = { session, thread: msg.body.threadId };
                }
            })
        });
        const end = vscode.debug.onDidTerminateDebugSession(session => { ended = session; });
        try {
            if (index === 0) await vscode.commands.executeCommand('goose.debug');
            else {
                await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(sources[0]));
                await vscode.debug.startDebugging(folder, { type: 'goose', request: 'launch', mode: 'native', name: 'Scoped native launch' });
                await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(helper));
            }
            await until(() => stopped, 'LLDB breakpoint');
            const stack = await stopped.session.customRequest('stackTrace', { threadId: stopped.thread });
            assert.equal(await fs.realpath(stack.stackFrames[0].source.path), await fs.realpath(helper.fsPath));
            assert.equal(stack.stackFrames[0].line, 3);
            await stopped.session.customRequest('continue', { threadId: stopped.thread });
            await until(() => ended?.id === stopped.session.id, 'debug session exit');
        } finally {
            tracker.dispose();
            end.dispose();
            vscode.debug.removeBreakpoints([sourceBreak]);
        }

        const doc = await vscode.workspace.openTextDocument(helper);
        const edit = new vscode.WorkspaceEdit();
        edit.replace(helper, new vscode.Range(2, 0, 2, doc.lineAt(2).text.length), '    return unknown_value;');
        assert.ok(await vscode.workspace.applyEdit(edit));
        await vscode.commands.executeCommand('goose.check');
        const diagnostics = await until(() => vscode.languages.getDiagnostics(helper).find(d => d.severity === vscode.DiagnosticSeverity.Error), 'project diagnostic');
        const failed = await exec(bit, ['check', '--locked', '--diagnostics', 'json'], { cwd }).catch(error => error);
        assert.equal(failed.code, 1);
        const [cli] = JSON.parse(failed.stdout);
        assert.equal(diagnostics.message, cli.message);
        assert.equal(diagnostics.range.start.line + 1, cli.line);
        assert.equal(await fs.realpath(path.resolve(cwd, cli.file)), await fs.realpath(helper.fsPath));
    }
    // A folder-scoped launch can explicitly target a file in the other root.
    const external = await vscode.workspace.openTextDocument(vscode.Uri.joinPath(folders[1].uri, 'solo.goose'));
    const edit = new vscode.WorkspaceEdit();
    edit.insert(external.uri, new vscode.Position(0, 0), '// unsaved launch input\n');
    assert.ok(await vscode.workspace.applyEdit(edit));
    let launch, terminated;
    const tracker = vscode.debug.registerDebugAdapterTrackerFactory('lldb-dap', {
        createDebugAdapterTracker: () => ({
            onWillReceiveMessage(msg) { if (msg.command === 'launch') launch = msg.arguments; }
        })
    });
    const listener = vscode.debug.onDidTerminateDebugSession(session => { terminated = session; });
    try {
        await vscode.debug.startDebugging(folders[0], {
            type: 'goose', request: 'launch', mode: 'native', name: 'Run standalone without debugging', program: external.uri.fsPath
        }, { noDebug: true });
        await until(() => launch && terminated, 'standalone native run');
        assert.equal(launch.noDebug, true);
        assert.equal(external.isDirty, false);
        assert.equal(await fs.readFile(external.uri.fsPath, 'utf8'), external.getText());
        await until(async () => !(await fs.stat(launch.program).catch(() => undefined)), 'temporary executable cleanup');
    } finally {
        listener.dispose();
        tracker.dispose();
    }
    console.log('Two workspace roots passed locked commands, explicit file, native breakpoints and CLI diagnostics');
}
module.exports = { run };
