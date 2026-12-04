'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const path = require('node:path');
const { configuration } = require('../src/config');
const { probe, serverSetup, createClient } = require('../src/client');

test('probe reads the protocol version a server prints, and nothing from a compiler without the verb', async () => {
    const spawn = (command, args, options, callback) => {
        assert.deepEqual(args, ['lsp', '--probe']);
        assert.equal(options.cwd, 'work');
        if (command === 'new') callback(null, 'goose lsp 3.17\n', '');
        else if (command === 'old') callback(Object.assign(new Error('exit 1'), { code: 1 }), '', 'goose: unknown option lsp\n');
        else callback(Object.assign(new Error('missing'), { code: 'ENOENT' }), '', '');
    };
    assert.equal(await probe('new', 'work', spawn), '3.17');
    assert.equal(await probe('old', 'work', spawn), undefined);
    assert.equal(await probe('none', 'work', spawn), undefined);
});

test('setting migration preserves explicit false, empty values and restricted workspace boundaries', () => {
    const values = {
        sunbit: { compilerPath: { globalValue: '/user/bit', workspaceValue: '/project/bit' },
            useLanguageServer: { workspaceValue: false }, runArguments: { workspaceValue: [] },
            entryFile: { workspaceValue: '' } },
        goose: { compilerPath: { workspaceValue: '/old/bit' }, useLanguageServer: { workspaceValue: true },
            runArguments: { workspaceValue: ['old'] }, entryFile: { workspaceValue: 'old.goose' },
            stdlibPath: { workspaceValue: 'old/lib' } }
    };
    const workspace = { isTrusted: true, getConfiguration: name => ({
        inspect: key => values[name][key],
        get: (key, fallback) => values[name][key]?.workspaceValue ?? fallback
    }) };
    const config = configuration({ workspace });
    assert.equal(config.get('useLanguageServer', true), false);
    assert.equal(config.get('entryFile'), '');
    assert.deepEqual(config.get('runArguments'), []);
    assert.equal(config.get('stdlibPath'), 'old/lib');
    workspace.isTrusted = false;
    assert.equal(config.get('compilerPath'), '/user/bit');
    assert.equal(config.get('stdlibPath', ''), '');
});

function fakeVscode({ folders, documents = [], active, values = new Map() }) {
    return {
        workspace: {
            isTrusted: true, workspaceFolders: folders,
            textDocuments: documents,
            getConfiguration(_section, uri) {
                const own = values.get(uri) || {};
                return { inspect: key => ({ workspaceFolderValue: own[key] }), get: (key, dflt) => key in own ? own[key] : dflt };
            }
        },
        window: { activeTextEditor: active ? { document: active } : undefined }
    };
}

test('serverSetup takes the first folder\'s compiler and stdlib and every folder\'s entry file', () => {
    const a = { uri: { fsPath: path.resolve('a') } };
    const b = { uri: { fsPath: path.resolve('b') } };
    const values = new Map([
        [a.uri, { compilerPath: 'tools/goose', stdlibPath: '${workspaceFolder}/lib', entryFile: 'main.goose' }],
        [b.uri, { entryFile: 'src/app.goose' }]
    ]);
    const setup = serverSetup(fakeVscode({ folders: [a, b], values }));
    assert.equal(setup.enabled, true);
    assert.equal(setup.cwd, a.uri.fsPath);
    assert.equal(setup.compiler, path.resolve('a', 'tools/goose'));
    assert.equal(setup.stdlib, path.resolve('a', 'lib'));
    assert.deepEqual(setup.entryFiles, [path.resolve('a', 'main.goose'), path.resolve('b', 'src/app.goose')]);
    assert.deepEqual(setup.args, ['lsp', '--stdlib', path.resolve('a', 'lib')]);
});

test('without a folder, the open Goose file\'s directory is the working directory', () => {
    const doc = { languageId: 'goose', uri: { scheme: 'file', fsPath: path.resolve('one', 'prog.goose') } };
    const values = new Map([[doc.uri, { useLanguageServer: false }]]);
    const setup = serverSetup(fakeVscode({ folders: undefined, documents: [doc], active: doc, values }));
    assert.equal(setup.cwd, path.resolve('one'));
    assert.equal(setup.enabled, false);
    assert.deepEqual(setup.entryFiles, []);
    assert.deepEqual(setup.args, ['lsp']);
    assert.equal(setup.compiler, 'bit');
});

test('createClient starts goose lsp on stdio with the entry files and the commands lenses may name as initialization options', () => {
    let seen;
    class LanguageClient {
        constructor(id, name, server, client) { seen = { id, name, server, client }; }
    }
    const output = { name: 'Goose' };
    const watcher = { kind: 'watcher' };
    const setup = { compiler: 'C:/t/goose.exe', args: ['lsp'], cwd: 'C:/w', entryFiles: ['C:/w/main.goose'], stdlib: '' };
    createClient({ LanguageClient, TransportKind: { stdio: 'stdio' } }, setup, output, watcher);
    assert.equal(seen.id, 'sunbit');
    assert.deepEqual(seen.server, { command: 'C:/t/goose.exe', args: ['lsp'], transport: 'stdio', options: { cwd: 'C:/w' } });
    assert.deepEqual(seen.client.documentSelector, [{ language: 'goose', scheme: 'file' }]);
    assert.deepEqual(seen.client.initializationOptions, { entryFiles: ['C:/w/main.goose'], stdlib: '', commands: ['goose.run', 'goose.showInstantiations'] });
    assert.equal(seen.client.outputChannel, output);
    assert.equal(seen.client.synchronize.fileEvents, watcher);
});
