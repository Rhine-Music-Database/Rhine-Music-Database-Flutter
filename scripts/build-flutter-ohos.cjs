'use strict';

// HarmonyOS 本地构建入口（npm run build:flutter:ohos）。
//
// 目标：一次构建产出同时包含 mode picker、LiteMode Flutter 与 FullMode Qt
// 兼容层的 HarmonyOS HAP。Debug 产物不签名，Release 产物保持不签名。
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { buildVersion } = require('./release-version.cjs');
const ohosDeps = require('./ohos-deps.cjs');

const root = path.resolve(__dirname, '..');
process.chdir(root);

const debug = process.argv.includes('--debug');
const flutterOnly = process.argv.includes('--flutter-only');
const buildMode = debug ? 'debug' : 'release';
const targetArg =
    process.argv.find((arg) => arg.startsWith('--arch='))?.slice('--arch='.length) ||
    process.env.RHINE_HARMONY_ARCH ||
    'arm64';
const targetPlatform = { arm64: 'ohos-arm64', x64: 'ohos-x64' }[targetArg];
if (!targetPlatform) {
    throw new Error(`Unsupported HarmonyOS arch: ${targetArg}`);
}
const targetAbi = targetArg === 'x64' ? 'x86_64' : 'arm64-v8a';
const entryBuildProfile = path.join(process.cwd(), 'ohos', 'entry', 'build-profile.json5');
const generatedPluginsFile = path.join(
    process.cwd(),
    'linux',
    'flutter',
    'generated_plugins.cmake',
);
let generatedPluginsBackup = null;

const home = process.env.HOME || '';
const harmonyRoot =
    process.env.RHINE_HARMONY_ROOT ||
    (fs.existsSync(path.join(home, 'harmonyos', 'command-line-tools'))
        ? path.join(home, 'harmonyos', 'command-line-tools')
        : '');
const flutterOhos = process.env.RHINE_FLUTTER_OHOS || path.join(root, 'third_party', 'ohos', 'flutter');
const sdkHome = process.env.HOS_SDK_HOME || (harmonyRoot ? path.join(harmonyRoot, 'sdk') : '');
const hdc = sdkHome ? path.join(sdkHome, 'default', 'openharmony', 'toolchains', 'hdc') : '';

function run(command, args, options = {}) {
    console.log(`\n$ ${[command, ...args].join(' ')}`);
    const result = spawnSync(command, args, { stdio: 'inherit', cwd: root, ...options });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(`${command} exited with ${result.status}`);
    }
}

function requirePath(file, hint) {
    if (!fs.existsSync(file)) {
        throw new Error(`${hint}: ${file}`);
    }
}

function ohosEnvironment() {
    const toolRoot = harmonyRoot ? path.join(harmonyRoot, 'tool') : '';
    const nodeHome = process.env.DEVECO_NODE_HOME || (toolRoot ? path.join(toolRoot, 'node') : '');
    const javaHome = process.env.JAVA_HOME || (toolRoot ? path.join(toolRoot, 'jre') : '');
    const ohosHome = path.join(root, 'output', 'ohos-work', 'home');
    fs.mkdirSync(path.join(ohosHome, '.ohpm', '.mtime'), { recursive: true });
    fs.mkdirSync(path.join(ohosHome, '.ohpm', 'cache'), { recursive: true });
    const sourceRc = path.join(home, '.ohpm', '.ohpmrc');
    if (fs.existsSync(sourceRc)) {
        fs.copyFileSync(sourceRc, path.join(ohosHome, '.ohpm', '.ohpmrc'));
    }
    const ohpmCache = path.join(ohosHome, '.ohpm', 'cache');
    if (!fs.existsSync(path.join(ohpmCache, 'linked-from-host'))) {
        const hostCache = path.join(process.env.HOME || '', '.ohpm', 'cache');
        if (fs.existsSync(hostCache)) {
            fs.cpSync(hostCache, ohpmCache, { recursive: true, force: false });
        }
        fs.writeFileSync(path.join(ohpmCache, 'linked-from-host'), '1\n');
    }
    const pubCache = path.join(ohosHome, '.pub-cache');
    const hostPubCache = path.join(process.env.HOME || '', '.pub-cache');
    // Do not symlink the whole pub cache: pub rewrites package directories on
    // resolution, which can leak OHOS-patched packages into the user's cache.
    // Mirror hosted packages one-by-one instead, omitting the two UI packages
    // that must always resolve from output/ohos-work/pubs.
    if (fs.lstatSync(pubCache, { throwIfNoEntry: false })?.isSymbolicLink()) {
        fs.unlinkSync(pubCache);
    }
    fs.mkdirSync(path.join(pubCache, 'hosted', 'pub.dev'), { recursive: true });
    if (hostPubCache !== pubCache && fs.existsSync(hostPubCache)) {
        for (const name of fs.readdirSync(path.join(hostPubCache, 'hosted', 'pub.dev'))) {
            if (name.startsWith('material_ui-') || name.startsWith('cupertino_ui-')) {
                continue;
            }
            const source = path.join(hostPubCache, 'hosted', 'pub.dev', name);
            const target = path.join(pubCache, 'hosted', 'pub.dev', name);
            if (!fs.lstatSync(target, { throwIfNoEntry: false })) {
                fs.symlinkSync(source, target, 'dir');
            }
        }
        for (const name of ['git', 'bin']) {
            const source = path.join(hostPubCache, name);
            const target = path.join(pubCache, name);
            if (fs.existsSync(source) && !fs.lstatSync(target, { throwIfNoEntry: false })) {
                fs.symlinkSync(source, target, 'dir');
            }
        }
    }
    const hostTools = path.join(process.env.HOME || '', '.hvigor', 'wrapper', 'tools');
    const localTools = path.join(ohosHome, '.hvigor', 'wrapper', 'tools');
    if (fs.existsSync(hostTools) && !fs.existsSync(localTools)) {
        fs.mkdirSync(path.dirname(localTools), { recursive: true });
        fs.cpSync(hostTools, localTools, { recursive: true });
    }
    // OHPM keeps its mtime/lock database under os.homedir()/.ohpm, not
    // OHPM_HOME. Run it in a workspace-scoped HOME so build caches never
    // touch a read-only or shared user home.
    return {
        ...process.env,
        HOME: ohosHome,
        USERPROFILE: ohosHome,
        HVIGOR_USER_HOME: path.join(ohosHome, '.hvigor'),
        HOS_SDK_HOME: sdkHome,
        DEVECO_SDK_HOME: sdkHome,
        OHOS_SDK_HOME: sdkHome ? path.join(sdkHome, 'default', 'openharmony') : '',
        DEVECO_NODE_HOME: nodeHome,
        JAVA_HOME: javaHome,
        OHPM_HOME: process.env.OHPM_HOME || (harmonyRoot ? path.join(harmonyRoot, 'ohpm') : ''),
        HVIGOR_HOME: process.env.HVIGOR_HOME || (harmonyRoot ? path.join(harmonyRoot, 'hvigor') : ''),
        PATH: [
            path.join(flutterOhos, 'bin'),
            harmonyRoot ? path.join(harmonyRoot, 'bin') : '',
            hdc ? path.dirname(hdc) : '',
            nodeHome ? path.join(nodeHome, 'bin') : '',
            javaHome ? path.join(javaHome, 'bin') : '',
            process.env.PATH || '',
        ]
            .filter(Boolean)
            .join(':'),
    };
}

function prepareResources() {
    run(process.execPath, ['scripts/build.cjs', '--resources-only'], {
        env: { ...process.env, RHINE_ANDROID_BUILD: '1' },
    });
    // build.cjs's resources-only path does not stage the CLI module. The
    // HarmonyOS bundle uses the same worker entrypoint as Android, so include
    // the local CLI source tree before bundle-bridge resolves it.
    const bridgeSource = path.join(root, 'MusicBridge');
    const bridgeTarget = path.join(root, 'output', 'resources', 'MusicBridge');
    if (fs.existsSync(path.join(bridgeSource, 'cli'))) {
        fs.cpSync(path.join(bridgeSource, 'cli'), path.join(bridgeTarget, 'cli'), {
            recursive: true,
        });
    }
    if (fs.existsSync(path.join(bridgeSource, 'node_modules'))) {
        fs.cpSync(path.join(bridgeSource, 'node_modules'), path.join(bridgeTarget, 'node_modules'), {
            recursive: true,
            force: false,
        });
    }
    // OHOS Flutter assets are declared explicitly in pubspec.yaml; the
    // MusicBridge worker bundle must be generated for Lite plugin loading.
    run(process.execPath, ['scripts/bundle-bridge.cjs'], {
        env: { ...process.env, RHINE_ANDROID_BUILD: '1' },
    });
}

function buildQtOhos(env) {
    const arch = targetArg === 'x64' ? 'x86_64' : 'arm64-v8a';
    const kit = path.join(root, 'output', 'dependencies', `qt-ohos-${arch}`);
    const buildDirectory = path.join(root, 'output', 'qt-ohos-app-build', arch);
    const deployDirectory = path.join(root, 'output', 'ohos-deploy', arch);
    const nodeRoot = path.join(root, 'output', 'dependencies', 'node-ohos', arch);
    const opensslPrefix = path.join(root, 'output', 'dependencies', `openssl-ohos-${arch}`);
    const toolchainFile = path.join(kit, 'lib', 'cmake', 'Qt6', 'qt.toolchain.cmake');

    requirePath(toolchainFile, `Qt for HarmonyOS ${arch} kit missing; run npm run build:qt:ohos`);
    requirePath(path.join(nodeRoot, 'lib', 'libnode.so'), 'OHOS libnode missing');
    if (!fs.existsSync(path.join(opensslPrefix, 'lib', 'libcrypto.a'))) {
        throw new Error(
            `OHOS OpenSSL ${arch} static libs missing: ${opensslPrefix}; ` +
                `run npm run build:openssl:ohos -- --arch=${targetArg}`,
        );
    }
    fs.mkdirSync(path.join(root, 'output', 'ohos-resources'), { recursive: true });
    run(
        'cmake',
        [
            '-S',
            '.',
            '-B',
            buildDirectory,
            '-G',
            'Ninja',
            `-DCMAKE_TOOLCHAIN_FILE=${toolchainFile}`,
            `-DCMAKE_PREFIX_PATH=${kit}`,
            `-DCMAKE_BUILD_TYPE=${debug ? 'Debug' : 'Release'}`,
            `-DOHOS_ARCH=${arch}`,
            `-DOHOS_SDK_ROOT=${path.join(sdkHome, 'default', 'openharmony')}`,
            '-DQT_HOST_PATH=/usr',
            `-DRHINE_OHOS_NODE_ROOT=${nodeRoot}`,
            `-DRHINE_OHOS_RESOURCES=${path.join(root, 'output', 'ohos-resources')}`,
            '-DRHINE_VERSION=0.4.0',
            `-DOPENSSL_ROOT_DIR=${opensslPrefix}`,
            '-DOPENSSL_USE_STATIC_LIBS=TRUE',
        ],
        { env },
    );
    run('cmake', ['--build', buildDirectory, '--parallel', '8'], { env });
    const settings = path.join(buildDirectory, 'RhineMusicDatabase-harmony-deployment-settings.json');
    requirePath(settings, 'OHOS Qt deployment settings missing');
    const deployQt = [
        '/usr/lib/qt6/bin/harmonydeployqt',
        path.join(env.JAVA_HOME || '', 'bin', 'harmonydeployqt'),
    ].find((file) => fs.existsSync(file));
    if (!deployQt) {
        throw new Error('harmonydeployqt not found');
    }
    // harmonydeployqt copies the whole ohos/ template first and then skips
    // "up-to-date" binaries by timestamp. Old generated libs under ohos/entry
    // can therefore survive into a freshly linked HAP. Remove generated host
    // artifacts before templating and compare the deployed app library hash.
    cleanHostGeneratedArtifacts();
    fs.rmSync(deployDirectory, { recursive: true, force: true });
    run(deployQt, ['--input', settings, '--output', deployDirectory, '--no-build'], { env });
    const deployedApp = path.join(deployDirectory, 'entry', 'libs', arch, 'libRhineMusicDatabase.so');
    requirePath(deployedApp, 'OHOS deployed Qt application library missing');
    const builtApp = path.join(buildDirectory, 'Qt', 'libRhineMusicDatabase.so');
    const builtHash = fileSha256(builtApp);
    const deployedHash = fileSha256(deployedApp);
    if (builtHash !== deployedHash) {
        throw new Error(
            `harmonydeployqt deployed a stale Qt library (built ${builtHash}, deployed ${deployedHash})`,
        );
    }
    return deployDirectory;
}

function fileSha256(file) {
    const crypto = require('node:crypto');
    return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function elfBuildId(file) {
    const result = spawnSync('readelf', ['-n', file], { encoding: 'utf8' });
    if (result.status !== 0) {
        throw new Error(`readelf failed for ${file}: ${result.stderr || result.status}`);
    }
    const match = /Build ID:\s*([0-9a-f]+)/i.exec(result.stdout);
    if (!match) {
        throw new Error(`ELF Build ID missing: ${file}`);
    }
    return match[1].toLowerCase();
}

function cleanHostGeneratedArtifacts() {
    const ohos = path.join(root, 'ohos');
    const entry = path.join(ohos, 'entry');
    for (const directory of [
        path.join(ohos, '.hvigor'),
        path.join(ohos, '.hvigor-cache'),
        path.join(ohos, 'oh_modules'),
        path.join(ohos, 'node_modules'),
        path.join(ohos, 'har'),
        path.join(entry, 'libs'),
        path.join(entry, 'build'),
        path.join(entry, '.cxx'),
        path.join(entry, 'oh_modules'),
        path.join(entry, 'node_modules'),
        path.join(entry, '.preview'),
        path.join(entry, 'src', 'main', 'resources', 'resfile'),
        path.join(entry, 'src', 'main', 'resources', 'rawfile', 'qml'),
        path.join(entry, 'src', 'main', 'resources', 'rawfile', 'MusicBridge'),
        path.join(entry, 'src', 'main', 'resources', 'rawfile', 'flutter_assets'),
    ]) {
        fs.rmSync(directory, { recursive: true, force: true });
    }
    for (const file of [
        path.join(ohos, 'local.properties'),
        path.join(ohos, 'package.json'),
        path.join(ohos, 'package-lock.json'),
        path.join(ohos, 'oh-package-lock.json5'),
        path.join(entry, 'oh-package-lock.json5'),
        path.join(entry, 'src', 'main', 'ets', 'plugins', 'GeneratedPluginRegistrant.ets'),
    ]) {
        fs.rmSync(file, { force: true });
    }
}

function cleanBuildOnlyCaches() {
    // Keep dependency/build caches scoped to output/ohos-work so the root
    // pubspec locks never get rewritten by a OHOS pub get.
    const pubCache = path.join(root, 'output', 'ohos-work', 'home', '.pub-cache', 'hosted', 'pub.dev');
    if (fs.existsSync(pubCache)) {
        for (const entry of fs.readdirSync(pubCache)) {
            if (entry.startsWith('jni-')) {
                fs.rmSync(path.join(pubCache, entry), { recursive: true, force: true });
            }
        }
    }
}

function mergeDeploymentIntoHost(deployDirectory) {
    // flutter build hap cleans rawfile/flutter_assets and only emits the Flutter
    // runtime. Add the Qt deployment after that build: all libs must live under
    // entry/libs/<abi>, while QML runtime assets need resfile/qml. MusicBridge
    // is supplied into rawfile/MusicBridge for the Lite Node runtime.
    const entry = path.join(root, 'ohos', 'entry');
    const deployedEntry = path.join(deployDirectory, 'entry');
    const archDir = targetArg === 'x64' ? 'x86_64' : 'arm64-v8a';
    const libsSource = path.join(deployedEntry, 'libs', archDir);
    const libsTarget = path.join(entry, 'libs', archDir);
    requirePath(libsSource, 'OHOS deployed libs missing');
    fs.rmSync(path.join(entry, 'libs'), { recursive: true, force: true });
    fs.mkdirSync(path.dirname(libsTarget), { recursive: true });
    fs.cpSync(libsSource, libsTarget, { recursive: true });
    // dyld resolves DT_NEEDED to the external libnode SONAME. The published
    // ohos-node-shared binary's SONAME is libnode.so.137, so package it under
    // that runtime name instead of duplicating the 130 MB binary.
    const packagedNode = path.join(libsTarget, 'libnode.so');
    const sonameNode = path.join(libsTarget, 'libnode.so.137');
    if (fs.existsSync(packagedNode)) {
        fs.renameSync(packagedNode, sonameNode);
    }
    const resfileSource = path.join(deployedEntry, 'src', 'main', 'resources', 'resfile');
    const resfileTarget = path.join(entry, 'src', 'main', 'resources', 'resfile');
    if (fs.existsSync(resfileSource)) {
        fs.rmSync(resfileTarget, { recursive: true, force: true });
        fs.cpSync(resfileSource, resfileTarget, { recursive: true });
    }
    const qmlSource = path.join(deployedEntry, 'src', 'main', 'resources', 'rawfile', 'qml');
    const rawTarget = path.join(entry, 'src', 'main', 'resources', 'rawfile');
    if (fs.existsSync(qmlSource)) {
        fs.rmSync(path.join(rawTarget, 'qml'), { recursive: true, force: true });
        fs.cpSync(qmlSource, path.join(rawTarget, 'qml'), { recursive: true });
    }
    const bridgeSource = path.join(root, 'output', 'resources', 'MusicBridge');
    if (fs.existsSync(bridgeSource)) {
        fs.rmSync(path.join(rawTarget, 'MusicBridge'), { recursive: true, force: true });
        fs.cpSync(bridgeSource, path.join(rawTarget, 'MusicBridge'), { recursive: true });
    }
}

function verifyHostPackage({ flutterOnly: verifyFlutter = false } = {}) {
    const archDir = targetAbi;
    const hap = path.join(root, 'build', 'ohos', 'hap', 'entry-default-unsigned.hap');
    requirePath(hap, 'HarmonyOS HAP missing after build');
    const listing = spawnSync('unzip', ['-Z1', hap], { encoding: 'utf8' });
    if (listing.status !== 0) {
        throw new Error(`unzip failed while verifying HAP: ${listing.stderr || listing.status}`);
    }
    const entries = new Set(listing.stdout.split(/\r?\n/).filter(Boolean));
    const required = [
        `libs/${archDir}/libflutter.so`,
        `libs/${archDir}/librhine_node.so`,
        'resources/rawfile/MusicBridge/ios-runtime.cjs',
        'resources/rawfile/MusicBridge/worker.cjs',
    ];
    if (debug) {
        required.push('resources/rawfile/flutter_assets/kernel_blob.bin');
    } else {
        required.push(`libs/${archDir}/libapp.so`);
    }
    if (!verifyFlutter) {
        required.push(
            `libs/${archDir}/libRhineMusicDatabase.so`,
            `libs/${archDir}/libnode.so.137`,
            `libs/${archDir}/libc++_shared.so`,
            `libs/${archDir}/libqohos.so`,
            'resources/rawfile/qml/Main.qml',
        );
        const builtApp = path.join(
            root,
            'output',
            'qt-ohos-app-build',
            targetArg === 'x64' ? 'x86_64' : 'arm64-v8a',
            'Qt',
            'libRhineMusicDatabase.so',
        );
        const packedApp = path.join(root, 'output', 'ohos-work', 'packed-rhine.so');
        fs.mkdirSync(path.dirname(packedApp), { recursive: true });
        const embedded = spawnSync('unzip', ['-p', hap, `libs/${archDir}/libRhineMusicDatabase.so`], {
            encoding: null,
            maxBuffer: 512 * 1024 * 1024,
        });
        if (embedded.status !== 0) {
            throw new Error('failed to extract Qt application library from HAP');
        }
        fs.writeFileSync(packedApp, embedded.stdout);
        const expectedBuildId = elfBuildId(builtApp);
        const packedBuildId = elfBuildId(packedApp);
        fs.rmSync(packedApp, { force: true });
        if (expectedBuildId !== packedBuildId) {
            throw new Error(
                `HAP Qt library has a stale Build ID (built ${expectedBuildId}, packed ${packedBuildId})`,
            );
        }
    }
    for (const entry of required) {
        if (!entries.has(entry)) {
            throw new Error(`HAP is missing ${entry}`);
        }
    }
    const otherAbi = [...entries].some((entry) => {
        const match = /^libs\/([^/]+)\//.exec(entry);
        return match && match[1] !== archDir && match[1] !== 'rawfile';
    });
    if (otherAbi) {
        throw new Error(`HAP contains a non-target ABI (expected only ${archDir})`);
    }
    const signed = [...entries].some((entry) =>
        /(^|\/)(META-INF\/|CERT\.|SIGNATURE|.*\.p7b$)/i.test(entry),
    );
    if (signed) {
        throw new Error('HAP unexpectedly contains signing metadata');
    }
}

function main() {
    requirePath(path.join(flutterOhos, 'bin', 'flutter'), 'OHOS Flutter SDK missing');
    if (!sdkHome) {
        throw new Error('HarmonyOS SDK missing; set HOS_SDK_HOME or RHINE_HARMONY_ROOT');
    }
    requirePath(path.join(root, 'ohos', 'entry', 'src', 'main', 'module.json5'), 'OHOS host missing');
    const env = ohosEnvironment();
    if (!flutterOnly) {
        prepareResources();
    }
    ohosDeps.restorePubspec();
    const originalBuildProfile = fs.readFileSync(entryBuildProfile, 'utf8');
    generatedPluginsBackup = fs.readFileSync(generatedPluginsFile);
    const configuredBuildProfile = originalBuildProfile.replace(
        /("abiFilters"\s*:\s*\[)([^\]]*)(\])/,
        (_, head, _body, tail) => `${head}\n        "${targetAbi}"\n      ${tail}`,
    );
    if (!/"abiFilters"\s*:/.test(originalBuildProfile)) {
        throw new Error('OHOS entry build-profile.json5 has no abiFilters field');
    }
    fs.writeFileSync(entryBuildProfile, configuredBuildProfile);
    try {
        const prepared = require('./ohos-deps.cjs');
        prepared.buildOverrides();
        const deployDirectory = flutterOnly ? '' : buildQtOhos(env);
        // Qt/Node must be merged before Hvigor scans the module for packaging:
        // Flutter's HAP build runs ProcessLibs and will otherwise miss every
        // prebuilt library copied in after the task has already completed.
        if (deployDirectory) {
            mergeDeploymentIntoHost(deployDirectory);
            fs.rmSync(path.join(root, 'ohos', 'entry', 'build'), { recursive: true, force: true });
        }
        const flutter = path.join(flutterOhos, 'bin', 'flutter');
        const pubArgs = [];
        if (!process.argv.includes('--online')) {
            pubArgs.push('--offline');
        }
        run(flutter, ['--suppress-analytics', 'pub', 'get', ...pubArgs], { env });
        run(
            flutter,
            [
                '--suppress-analytics',
                'build',
                'hap',
                debug ? '--debug' : '--release',
                `--target-platform=${targetPlatform}`,
                '--no-codesign',
                '-t',
                'lib/ohos_entrypoints.dart',
            ],
            { env },
        );
        verifyHostPackage({ flutterOnly });
        const version = buildVersion();
        console.log(`HarmonyOS HAP built (${buildMode}, ${targetArg}, unsigned, ${version.version})`);
    } finally {
        const cleanupErrors = [];
        const attempt = (label, action) => {
            try {
                action();
            } catch (error) {
                cleanupErrors.push(`${label}: ${error?.message || error}`);
            }
        };
        attempt('restore entry build profile', () => {
            fs.writeFileSync(entryBuildProfile, originalBuildProfile);
        });
        attempt('restore generated plugins', () => {
            if (generatedPluginsBackup) {
                fs.writeFileSync(generatedPluginsFile, generatedPluginsBackup);
                generatedPluginsBackup = null;
            }
        });
        attempt('clean build-only caches', cleanBuildOnlyCaches);
        attempt('restore pubspec', ohosDeps.restorePubspec);
        attempt('remove pubspec overrides', () => ohosDeps.writeOverrides({}));
        if (cleanupErrors.length > 0) {
            throw new Error(`HarmonyOS build cleanup failed:\n${cleanupErrors.join('\n')}`);
        }
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    buildQtOhos,
    cleanBuildOnlyCaches,
    cleanHostGeneratedArtifacts,
    mergeDeploymentIntoHost,
    ohosEnvironment,
    verifyHostPackage,
};
