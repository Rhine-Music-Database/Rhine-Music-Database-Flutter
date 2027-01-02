const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const test = require('node:test');

const { prepareLyriconSources } = require('./lyricon-patches.cjs');

const root = path.resolve(__dirname, '..');
const sdk = path.join(root, 'third_party/lyricon-api');
const player =
    'provider/src/main/kotlin/io/github/proify/lyricon/provider/internal/player/AidlRemotePlayer.kt';

function fixture(t) {
    const build = path.join(root, 'build');
    fs.mkdirSync(build, { recursive: true });
    const dir = fs.mkdtempSync(path.join(build, 'lyricon-test-'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    return dir;
}

test('generate the patched provider repeatedly without modifying upstream', (t) => {
    const dir = fixture(t);
    const generated = path.join(dir, 'lyricon-provider', player);
    const source = path.join(sdk, player);
    const original = fs.readFileSync(source, 'utf8');
    prepareLyriconSources(dir);
    const result = fs.readFileSync(generated, 'utf8');
    assert.notEqual(result, original);
    assert.doesNotMatch(result, /positionBuffer\?\.putLong|Log\.e/);
    fs.writeFileSync(generated, 'stale output');
    prepareLyriconSources(dir);
    assert.equal(fs.readFileSync(generated, 'utf8'), result);
    assert.equal(fs.readFileSync(source, 'utf8'), original);
});

test('a non-applicable patch fails rather than compiling an unpatched copy', (t) => {
    const dir = fixture(t);
    const patch = path.join(root, 'patches/lyricon-api/0001-remote-player.patch');
    const broken = path.join(dir, 'broken.patch');
    fs.writeFileSync(broken, fs.readFileSync(patch, 'utf8').replace('android.util.Log', 'unmatched'));
    assert.throws(() => prepareLyriconSources(dir, broken), /git .*apply/);
    assert.deepEqual(fs.readdirSync(dir), ['broken.patch']);
});

test('the CLI rejects an absent gitlink even with a previously generated copy', (t) => {
    const dir = fixture(t);
    prepareLyriconSources(dir);
    const script = require.resolve('./lyricon-patches.cjs');
    const result = spawnSync(process.execPath, [script, dir], {
        env: { ...process.env, GIT_INDEX_FILE: path.join(dir, 'empty-index') },
        encoding: 'utf8',
    });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /requires gitlink and SDK HEAD/);
});
