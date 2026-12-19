const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { distributionArgs, readDistribution } = require('./distribution.cjs');

function check(system, expected, env = {}, error) {
    const args = [
        '-DCMAKE_SYSTEM_NAME=' + system,
        '-DEXPECTED=' + expected,
        ...distributionArgs(env),
        '-P',
        'scripts/test-distribution.cmake',
    ];
    const result = spawnSync('cmake', args, { encoding: 'utf8' });
    if (error) {
        assert.notEqual(result.status, 0);
        assert.match(result.stderr, error);
    } else {
        assert.equal(result.status, 0, result.stderr);
    }
}

test('community platform limits and npm overrides', () => {
    check('Windows', 'DSP;UPDATER;SENTRY;SQL_CACHE;D3D12_BACKEND;FIDELITYFX');
    check('Linux', 'UPDATER;SQL_CACHE;FIDELITYFX', { RHINE_ENABLE_SENTRY: 'ON', RHINE_ENABLE_DSP: 'ON' });
    for (const system of ['Darwin', 'iOS']) {
        check(system, 'DSP;UPDATER;SENTRY;SQL_CACHE', {
            RHINE_ENABLE_FIDELITYFX: 'ON',
            RHINE_ENABLE_D3D12_BACKEND: 'ON',
        });
    }
    check('Windows', 'UPDATER;SENTRY', {
        RHINE_ENABLE_FIDELITYFX: 'OFF',
        RHINE_ENABLE_DSP: 'OFF',
        RHINE_ENABLE_SQL_CACHE: 'OFF',
        RHINE_ENABLE_D3D12_BACKEND: 'OFF',
    });
    check('Linux', '', { RHINE_DISTRIBUTION: 'unknown' }, /Unsupported RHINE_DISTRIBUTION/);
    check('Linux', '', { RHINE_ENABLE_FIDELITYFX: 'OF' }, /RHINE_ENABLE_FIDELITYFX must be ON or OFF/);
});

test('appstore ignores cached community overrides and rejects unsupported platforms', () => {
    const env = { RHINE_DISTRIBUTION: 'appstore', RHINE_ENABLE_UPDATER: 'ON', RHINE_ENABLE_SENTRY: 'ON' };
    check('iOS', 'DSP;SQL_CACHE', env);
    check('iOS', '', { ...env, RHINE_ENABLE_DSP: 'OFF', RHINE_ENABLE_SQL_CACHE: 'OFF' });
    for (const system of ['Darwin', 'Windows', 'Linux']) {
        check(system, '', env, /appstore requires iOS/);
    }
});

test('default iOS build restores community after appstore in the same CMake cache', (t) => {
    const source = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-distribution-'));
    t.after(() => fs.rmSync(source, { recursive: true, force: true }));
    const build = path.join(source, 'build');
    const config = path.resolve(__dirname, '../cmake/Distribution.cmake').replaceAll('\\', '/');
    fs.writeFileSync(
        path.join(source, 'CMakeLists.txt'),
        `cmake_minimum_required(VERSION 3.24)
project(DistributionTest NONE)
set(CMAKE_SYSTEM_NAME iOS)
include("${config}")
`,
    );
    function configure(env) {
        const args = ['-S', source, '-B', build, ...distributionArgs(env)];
        const result = spawnSync('cmake', args, { encoding: 'utf8' });
        assert.equal(result.status, 0, result.stderr);
        return readDistribution(build);
    }
    const community = { profile: 'community', updater: true, sentry: true };
    assert.deepEqual(configure({}), community);
    assert.deepEqual(configure({ RHINE_DISTRIBUTION: 'appstore' }), {
        profile: 'appstore',
        updater: false,
        sentry: false,
    });
    assert.deepEqual(configure({}), community);
});
