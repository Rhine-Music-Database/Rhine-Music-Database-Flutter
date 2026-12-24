const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');

const { assertApkPlatforms, checkApkPlatforms, jdkHome } = require('./android-toolchain.cjs');

function createSdk(t, ...platforms) {
    const sdk = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-android-sdk-'));
    t.after(() => fs.rmSync(sdk, { recursive: true, force: true }));
    for (const platform of platforms) {
        const directory = path.join(sdk, 'platforms', platform);
        fs.mkdirSync(directory, { recursive: true });
        fs.writeFileSync(path.join(directory, 'android.jar'), 'stub');
    }
    return sdk;
}

test('APK preflight requires both module platforms and suggests only missing packages', (t) => {
    assert.equal(
        checkApkPlatforms(createSdk(t)).installCommand,
        'sdkmanager --install "platforms;android-36" "platforms;android-37.0"',
    );
    const appOnly = createSdk(t, 'android-37.0');
    assert.equal(checkApkPlatforms(appOnly).installCommand, 'sdkmanager --install "platforms;android-36"');
    assert.throws(() => assertApkPlatforms(appOnly), /Qt kit .*media-kit-core/);

    const complete = createSdk(t, 'android-36', 'android-37.0');
    assert.equal(checkApkPlatforms(complete).installCommand, '');
    assert.doesNotThrow(() => assertApkPlatforms(complete));
});

function runBuildScript(sdk, script, ...args) {
    return spawnSync(process.execPath, [path.join(__dirname, script), ...args], {
        encoding: 'utf8',
        env: { ...process.env, ANDROID_SDK_ROOT: sdk, RHINE_ANDROID_QT: path.join(sdk, 'missing-kit') },
    });
}

test('diagnostics distinguish Qt from Lyricon and reject an empty android-37.0 directory', (t) => {
    const sdk = createSdk(t, 'android-36', 'android-37');
    fs.mkdirSync(path.join(sdk, 'platforms', 'android-37.0'));
    const report = runBuildScript(sdk, 'build-android.cjs', '--prepare-only', '--check');
    assert.equal(report.status, 0, report.stderr);
    assert.match(report.stdout, /ok +platform android-36.*Qt kit/);
    assert.match(report.stdout, /MISS +platform android-37[.]0.*Lyricon.*android[.]jar/);
    assert.ok(report.stdout.includes('sdkmanager --install "platforms;android-37.0"'));
    assert.doesNotMatch(report.stdout, /platforms;android-36/);
});

test('resource preparation and both Flutter build modes fail early when only API 36 is installed', (t) => {
    const sdk = createSdk(t, 'android-36');
    for (const [script, ...args] of [
        ['build-android.cjs', '--prepare-only'],
        ['build-flutter-android.cjs'],
        ['build-flutter-android.cjs', '--flutter-only'],
    ]) {
        const result = runBuildScript(sdk, script, ...args);
        assert.equal(result.status, 1, result.stderr);
        assert.match(result.stderr, /Lyricon/);
        assert.ok(result.stderr.includes('sdkmanager --install "platforms;android-37.0"'), result.stderr);
        assert.doesNotMatch(result.stderr, /platforms;android-36/);
    }
});

function createJdk(root, name, major) {
    const home = path.join(root, name);
    const binary = path.join(home, 'bin', 'java');
    fs.mkdirSync(path.dirname(binary), { recursive: true });
    fs.writeFileSync(binary, `#!/bin/sh\nprintf 'openjdk version "${major}" 2026-01-01\\n' >&2\n`, 'utf8');
    fs.chmodSync(binary, 0o755);
    return home;
}

test(
    'system JDK candidates are filtered by the caller version range',
    { skip: process.platform === 'win32' },
    () => {
        const root = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-android-toolchain-'));
        const work = path.join(root, 'work');
        const previousJavaHome = process.env.JAVA_HOME;
        delete process.env.JAVA_HOME;
        try {
            const jdk27 = createJdk(root, 'jdk-27', 27);
            const jdk21 = createJdk(root, 'jdk-21', 21);
            const systemHomes = [jdk27, jdk21];

            assert.equal(jdkHome(work, { maxMajor: 21, systemHomes }), jdk21);
            assert.equal(jdkHome(work, { maxMajor: 25, systemHomes }), jdk21);
            assert.equal(jdkHome(work, { maxMajor: 21, systemHomes: [jdk27] }), path.join(work, 'jdk'));
        } finally {
            if (previousJavaHome === undefined) {
                delete process.env.JAVA_HOME;
            } else {
                process.env.JAVA_HOME = previousJavaHome;
            }
            fs.rmSync(root, { recursive: true, force: true });
        }
    },
);

test('managed JDK keeps priority over a newer system JDK', { skip: process.platform === 'win32' }, () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-android-toolchain-'));
    const work = path.join(root, 'work');
    const previousJavaHome = process.env.JAVA_HOME;
    delete process.env.JAVA_HOME;
    try {
        const managed = createJdk(path.join(work, 'jdk'), 'jdk-18', 18);
        const system = createJdk(root, 'jdk-21', 21);
        assert.equal(jdkHome(work, { maxMajor: 21, systemHomes: [system] }), managed);
    } finally {
        if (previousJavaHome === undefined) {
            delete process.env.JAVA_HOME;
        } else {
            process.env.JAVA_HOME = previousJavaHome;
        }
        fs.rmSync(root, { recursive: true, force: true });
    }
});
