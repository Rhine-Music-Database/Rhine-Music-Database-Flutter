const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const test = require('node:test');

const { applyFlickPatches, restoreFlickPatches } = require('./flick-patches.cjs');

const sourceRoot = path.resolve(__dirname, '..');
const sourceSubmodule = path.join(sourceRoot, 'third_party', 'Flick');

function git(cwd, args) {
    const result = spawnSync('git', ['-C', cwd, ...args], {
        encoding: 'utf8',
        maxBuffer: 8 << 20,
    });
    assert.equal(result.status, 0, result.stderr || result.stdout);
    return result.stdout.trim();
}

function createFixture() {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-flick-patches-'));
    const submodule = path.join(root, 'third_party', 'Flick');
    fs.mkdirSync(submodule, { recursive: true });
    fs.cpSync(
        path.join(sourceSubmodule, 'rust', 'src'),
        path.join(submodule, 'rust', 'src'),
        { recursive: true },
    );
    fs.cpSync(
        path.join(sourceSubmodule, 'rust', 'Cargo.toml'),
        path.join(submodule, 'rust', 'Cargo.toml'),
    );
    fs.cpSync(
        path.join(sourceRoot, 'patches', 'flick'),
        path.join(root, 'patches', 'flick'),
        { recursive: true },
    );

    git(submodule, ['init']);
    git(submodule, ['config', 'user.name', 'Flick Patch Test']);
    git(submodule, ['config', 'user.email', 'flick-patch-test@localhost']);
    git(submodule, ['add', '.']);
    git(submodule, ['commit', '-m', 'base']);

    const patches = fs
        .readdirSync(path.join(root, 'patches', 'flick'))
        .filter((file) => file.endsWith('.patch'))
        .sort();
    return { root, submodule, patches };
}

function patchAddedFiles(root) {
    const files = new Set();
    for (const patch of fs
        .readdirSync(path.join(root, 'patches', 'flick'))
        .filter((file) => file.endsWith('.patch'))
        .sort()) {
        const text = fs.readFileSync(
            path.join(root, 'patches', 'flick', patch),
            'utf8',
        );
        for (const match of text.matchAll(
            /^--- \/dev\/null\n\+\+\+ b\/(.+)$/gm,
        )) {
            files.add(match[1]);
        }
    }
    return [...files];
}

test('an interrupted patch prefix converges back to the complete stack', () => {
    const { root, submodule, patches } = createFixture();
    try {
        const prefix = patches.slice(0, 4);
        for (const patch of prefix) {
            git(submodule, [
                'apply',
                path.join(root, 'patches', 'flick', patch),
            ]);
        }
        git(submodule, ['add', '.']);
        assert.notEqual(
            git(submodule, ['status', '--porcelain']),
            '',
            'the fixture must start from an interrupted prefix stack',
        );

        const applied = applyFlickPatches(root, { expectedBaseline: null });
        assert.equal(applied.length, patches.length);
        const added = patchAddedFiles(root);
        for (const file of added) {
            assert.equal(
                fs.existsSync(path.join(submodule, file)),
                true,
                `补丁新增文件 ${file} 必须存在`,
            );
        }

        restoreFlickPatches(root, { expectedBaseline: null });
        assert.equal(git(submodule, ['status', '--porcelain']), '');
        for (const file of added) {
            assert.equal(
                fs.existsSync(path.join(submodule, file)),
                false,
                `补丁新增文件 ${file} 必须在还原时删除`,
            );
        }
    } finally {
        fs.rmSync(root, { recursive: true, force: true });
    }
});

test('restore refuses locally edited managed files', () => {
    const { root, submodule } = createFixture();
    try {
        const managed = path.join(submodule, 'rust', 'src', 'audio', 'engine.rs');
        const before = fs.readFileSync(managed, 'utf8');
        fs.appendFileSync(managed, '\n// local unpublished edit\n');

        assert.throws(
            () => applyFlickPatches(root, { expectedBaseline: null }),
            /非补丁栈本地修改/,
        );
        assert.equal(fs.readFileSync(managed, 'utf8'), `${before}\n// local unpublished edit\n`);
    } finally {
        fs.rmSync(root, { recursive: true, force: true });
    }
});

test('restore refuses locally edited patch-created files', () => {
    const { root, submodule } = createFixture();
    try {
        applyFlickPatches(root, { expectedBaseline: null });
        const [created] = patchAddedFiles(root);
        assert.ok(created, 'fixture must include a patch-created file');
        const managed = path.join(submodule, created);
        const before = fs.readFileSync(managed, 'utf8');
        fs.appendFileSync(managed, '\n// local unpublished edit\n');

        assert.throws(
            () => restoreFlickPatches(root, { expectedBaseline: null }),
            /非补丁栈本地修改/,
        );
        assert.equal(
            fs.readFileSync(managed, 'utf8'),
            `${before}\n// local unpublished edit\n`,
        );
    } finally {
        fs.rmSync(root, { recursive: true, force: true });
    }
});

test('apply refuses a mismatched Flick baseline', () => {
    const { root } = createFixture();
    try {
        assert.throws(
            () => applyFlickPatches(root, { expectedBaseline: 'deadbeef' }),
            /补丁基线/,
        );
    } finally {
        fs.rmSync(root, { recursive: true, force: true });
    }
});

test('Flutter Android and Linux builds apply and restore Flick patches', () => {
    for (const name of ['build-flutter-android.cjs', 'build-flutter-linux.cjs']) {
        const source = fs.readFileSync(path.join(sourceRoot, 'scripts', name), 'utf8');
        assert.match(
            source,
            /require\('\.\/flick-patches\.cjs'\)/,
            `${name} 必须接入 Flick 补丁工具`,
        );
        assert.match(
            source,
            /try\s*\{\s*applyFlickPatches\(root\)/s,
            `${name} 必须在构建前应用 Flick 补丁`,
        );
        assert.match(
            source,
            /finally\s*\{\s*const reverted = restoreFlickPatches\(root\)/s,
            `${name} 必须在 finally 中还原 Flick 补丁`,
        );
    }
});
