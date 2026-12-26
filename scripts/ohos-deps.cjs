'use strict';

// OHOS Flutter 构建的依赖适配器。
//
// - material_ui / cupertino_ui 来自固定的 flutter/packages 子模块，子模块保持只读；
//   项目补丁只作用于 output/ohos-work/pubs/ 的临时副本。
// - OHOS 插件实现来自固定提交的 OpenHarmony SIG flutter_packages 子模块。
// - 不修改根 pubspec.yaml / pubspec.lock，Android 与 Linux 构建不发生依赖漂移。
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '..');
const work = path.join(root, 'output', 'ohos-work');
const pubs = path.join(work, 'pubs');
const pubspec = path.join(root, 'pubspec.yaml');
const pubspecLock = path.join(root, 'pubspec.lock');
const pubspecBackup = path.join(work, 'pubspec.original.yaml');
const pubspecLockBackup = path.join(work, 'pubspec.original.lock');
const overridesFile = path.join(root, 'pubspec_overrides.yaml');
// The OHOS build runs Flutter with HOME=output/ohos-work/home. Resolve the
// package cache from that same location so dependency preparation and the
// actual `flutter pub get` process see identical sources.
const buildHome = path.join(work, 'home');
const pubCache = path.join(
    process.env.RHINE_OHOS_PUB_CACHE ||
        path.join(buildHome, '.pub-cache'),
    'hosted',
    'pub.dev',
);
const hostPubCache = path.join(process.env.HOME || '', '.pub-cache', 'hosted', 'pub.dev');

function run(command, args, options = {}) {
    const result = spawnSync(command, args, {
        cwd: options.cwd || root,
        encoding: 'utf8',
        stdio: options.inherit ? 'inherit' : undefined,
        ...options,
    });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(
            `${command} exited with ${result.status}: ${(result.stderr || result.stdout || '').trim()}`,
        );
    }
    return result.stdout || '';
}

function copyPackage(source, destination) {
    // Build caches are linked from the host pub cache. Dereference the source
    // (and unlink a stale destination link) so a build-only patch can never
    // write through into the shared pub cache or leave a symlink behind.
    const destinationInfo = fs.lstatSync(destination, { throwIfNoEntry: false });
    if (destinationInfo?.isSymbolicLink()) {
        fs.unlinkSync(destination);
    } else {
        fs.rmSync(destination, { recursive: true, force: true });
    }
    fs.mkdirSync(path.dirname(destination), { recursive: true });
    fs.cpSync(fs.realpathSync(source), destination, {
        recursive: true,
        dereference: true,
        filter: (entry) => {
            const base = path.basename(entry);
            return (
                base !== '.git' &&
                base !== 'example' &&
                base !== 'test' &&
                base !== 'build' &&
                base !== '.dart_tool'
            );
        },
    });
}

/**
 * Resolve a host package from the isolated OHOS pub cache, falling back to
 * the operator's pub cache. Builds mirror packages one-by-one as symlinks;
 * broken or missing mirrors must not make an otherwise offline build fail.
 */
function resolvePubPackage(source, directory) {
    for (const candidate of [source, path.join(hostPubCache, directory)]) {
        if (fs.existsSync(path.join(candidate, 'pubspec.yaml'))) {
            return candidate;
        }
    }
    return source;
}

function addOhosCases(directory) {
    let changed = 0;
    function visit(folder) {
        for (const entry of fs.readdirSync(folder, { withFileTypes: true })) {
            const full = path.join(folder, entry.name);
            if (entry.isDirectory()) {
                visit(full);
                continue;
            }
            if (!entry.name.endsWith('.dart')) {
                continue;
            }
            const before = fs.readFileSync(full, 'utf8');
            let after = before.replace(
                /case\s+TargetPlatform\.android\s*:/g,
                'case TargetPlatform.android:\n      case TargetPlatform.ohos:',
            );
            // Expressions such as `TargetPlatform.android || TargetPlatform.iOS`
            // need OHOS grouped with the existing mobile alternatives.
            after = after.replace(
                /TargetPlatform\.android(?=\s*(?:\|\||=>))/g,
                'TargetPlatform.android || TargetPlatform.ohos',
            );
            // In switch expressions, the Android mema/non-Apple branch often
            // lives inside a compound condition such as
            // `android || fuchsia => ...`; add OHOS without duplicating it.
            after = after
                .replace(
                    /TargetPlatform\.android \|\| TargetPlatform\.ohos \|\|/g,
                    'TargetPlatform.android || TargetPlatform.ohos ||',
                )
                .replace(
                    /TargetPlatform\.android(?=\s*\|\|\s*TargetPlatform\.fuchsia)/g,
                    'TargetPlatform.android || TargetPlatform.ohos',
                );
            if (after !== before) {
                fs.writeFileSync(full, after);
                changed += 1;
            }
        }
    }
    visit(path.join(directory, 'lib'));
    return changed;
}

function prepareUiPackages() {
    const uiBaseline = path.join(root, 'third_party', 'ohos', 'flutter-packages-ui', 'packages');
    const packages = [
        ['material_ui', 'material_ui'],
        ['cupertino_ui', 'cupertino_ui'],
    ];
    const overrides = {};
    for (const [name, sourceName] of packages) {
        const source = path.join(uiBaseline, sourceName);
        if (!fs.existsSync(path.join(source, 'pubspec.yaml'))) {
            throw new Error(
                `OHOS UI baseline missing: ${source}. Run git submodule update --init third_party/ohos/flutter-packages-ui`,
            );
        }
        const target = path.join(pubs, name);
        copyPackage(source, target);
        const changed = addOhosCases(target);
        if (changed === 0) {
            throw new Error(`OHOS UI patch made no changes for ${name}; baseline drift`);
        }
        console.log(`OHOS UI dependency patched: ${name} (${changed} files)`);
        overrides[name] = `path: ${path.relative(root, target).replaceAll('\\', '/')}`;
    }
    return overrides;
}

function prepareOhosPlugins() {
    const sigRoot = path.join(root, 'third_party', 'ohos', 'flutter-packages', 'packages');
    const plugins = [
        ['shared_preferences_ohos', path.join(sigRoot, 'shared_preferences', 'shared_preferences_ohos')],
        ['path_provider_ohos', path.join(sigRoot, 'path_provider', 'path_provider_ohos')],
        ['video_player_ohos', path.join(sigRoot, 'video_player', 'video_player_ohos')],
    ];
    const overrides = {};
    for (const [name, source] of plugins) {
        if (!fs.existsSync(path.join(source, 'pubspec.yaml'))) {
            throw new Error(`OHOS plugin implementation missing: ${source}`);
        }
        const target = path.join(pubs, name);
        copyPackage(source, target);
        if (name === 'video_player_ohos') {
            // The upstream OHOS plugin pins pigeon from a Git ref. Fetching
            // that ref rewrites the global pub cache on every `pub get` and
            // breaks on read-only caches; the checked-out submodule already
            // contains the matching pigeon source, so use it as a path
            // dependency in the build-only copy.
            const pluginPubspec = path.join(target, 'pubspec.yaml');
            const pigeonSource = path.join(
                root,
                'third_party',
                'ohos',
                'flutter-packages',
                'packages',
                'pigeon',
            );
            const pigeonTarget = path.join(pubs, 'pigeon');
            if (!fs.existsSync(path.join(pigeonSource, 'pubspec.yaml'))) {
                throw new Error(`OHOS pigeon baseline missing: ${pigeonSource}`);
            }
            copyPackage(pigeonSource, pigeonTarget);
            let text = fs.readFileSync(pluginPubspec, 'utf8');
            text = text.replace(
                /  pigeon:\n(?:    .*\n)+/m,
                `  pigeon:\n    path: ${path.relative(root, pigeonTarget).replaceAll('\\', '/')}\n`,
            );
            fs.writeFileSync(pluginPubspec, text);
            overrides.pigeon = `path: ${path.relative(root, pigeonTarget).replaceAll('\\', '/')}`;
        }
        overrides[name] = `path: ${path.relative(root, target).replaceAll('\\', '/')}`;
        console.log(`OHOS plugin dependency ready: ${name}`);
    }
    return overrides;
}

function prepareHostPlugins() {
    // The upstream facade packages do not declare an ohos platform yet. Patch
    // only the OHOS build copy so their default_package resolves to the SIG
    // implementation without modifying the pub cache or Android/Linux builds.
    // Versions are read from the project lockfile instead of being hard-coded:
    // otherwise an unrelated dependency bump makes OHOS fail with a misleading
    // "pub cache facade package missing" error.
    const lockedVersions = Object.fromEntries(
        [
            ...fs
                .readFileSync(pubspecLock, 'utf8')
                .matchAll(/^  ([a-z0-9_]+):\n(?:    .*\n)+?    version: "([^"]+)"/gm),
        ].map((match) => [match[1], match[2]]),
    );
    const packages = [
        ['shared_preferences', 'shared_preferences_ohos'],
        ['path_provider', 'path_provider_ohos'],
        ['video_player', 'video_player_ohos'],
    ];
    const overrides = {};
    for (const [name, ohosImplementation] of packages) {
        const version = lockedVersions[name];
        if (!version) {
            throw new Error(`pubspec.lock has no locked version for ${name}`);
        }
        const source = resolvePubPackage(
            path.join(pubCache, `${name}-${version}`),
            `${name}-${version}`,
        );
        if (!fs.existsSync(path.join(source, 'pubspec.yaml'))) {
            throw new Error(`pub cache facade package missing: ${source}`);
        }
        const target = path.join(pubs, name);
        copyPackage(source, target);
        const file = path.join(target, 'pubspec.yaml');
        let text = fs.readFileSync(file, 'utf8');
        if (!/^\s{6}ohos:/m.test(text)) {
            const marker = /^(\s{6})windows:|^(\s{6})web:|^(\s{6})android:/m;
            const match = marker.exec(text);
            if (!match) {
                throw new Error(`No plugin platforms block in ${file}`);
            }
            const indent = match[1] || match[2] || match[3];
            text = text.replace(
                /^(\s{6})(web|windows|android):/m,
                (line, _indent, platformName) =>
                    `${line.replace(`${platformName}:`, 'ohos:')}\n${indent}  default_package: ${ohosImplementation}\n${line}`,
            );
            fs.writeFileSync(file, text);
        }
        overrides[name] = `path: ${path.relative(root, target).replaceAll('\\', '/')}`;
        console.log(`OHOS facade package patched: ${name}`);
    }
    return overrides;
}

function patchJniOhosAbi(text) {
    const marker = '@AbiSpecificIntegerMapping({';
    if (!text.includes(marker)) {
        throw new Error('OHOS jni patch anchor missing');
    }
    if (/Abi\.ohosArm\b/.test(text)) {
        return text;
    }
    return text.replace(
        marker,
        `${marker}\n  Abi.ohosArm: ffi.Int32(),\n` +
            '  Abi.ohosArm64: ffi.Int32(),\n' +
            '  Abi.ohosX64: ffi.Int32(),',
    );
}

function prepareJniPackage() {
    // jni's custom Int32 mapping predates the OHOS ABI constants. The OHOS
    // Dart SDK supplies Abi.ohosArm/ohosArm64/ohosX64 and has the same 32-bit
    // JNI vararg behavior as the other mobile targets. Patch a build-only copy
    // instead of touching the shared pub cache.
    const lockedVersions = Object.fromEntries(
        [...fs.readFileSync(pubspecLock, 'utf8').matchAll(
            /^  ([a-z0-9_]+):\n(?:    .*\n)+?    version: "([^"]+)"/gm,
        )].map((match) => [match[1], match[2]]),
    );
    const version = lockedVersions.jni;
    if (!version) {
        throw new Error('pubspec.lock has no locked version for jni');
    }
    const source = resolvePubPackage(path.join(pubCache, `jni-${version}`), `jni-${version}`);
    if (!fs.existsSync(path.join(source, 'lib', '_internal.dart'))) {
        throw new Error(`pub cache jni package missing: ${source}`);
    }
    const target = path.join(pubs, 'jni');
    copyPackage(source, target);
    const internal = path.join(target, 'lib', '_internal.dart');
    const before = fs.readFileSync(internal, 'utf8');
    const alreadyPatched = /Abi\.ohosArm\b/.test(before);
    const after = patchJniOhosAbi(before);
    if (!alreadyPatched && after === before) {
        throw new Error(`OHOS jni patch made no changes in ${internal}`);
    }
    fs.writeFileSync(internal, after);
    console.log(`OHOS dependency patched: jni-${version}${alreadyPatched ? ' (reuse)' : ''}`);
    return {
        jni: `path: ${path.relative(root, target).replaceAll('\\', '/')}`,
    };
}

function writeOverrides(overrides) {
    if (!overrides || Object.keys(overrides).length === 0) {
        fs.rmSync(overridesFile, { force: true });
        return;
    }
    const content = Object.entries(overrides)
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([name, value]) => `  ${name}:\n    ${value}`)
        .join('\n');
    fs.writeFileSync(
        overridesFile,
        `# Generated by scripts/ohos-deps.cjs. Do not commit.\ndependency_overrides:\n${content}\n`,
    );
}

/**
 * Temporarily add the OHOS implementation packages as direct dependencies.
 * Flutter only treats a platform as available when the implementation plugin
 * is part of the resolved dependency graph, while dependency_overrides alone
 * does not add an unlisted package. The original pubspec is restored by
 * restorePubspec() in the same build finally block.
 */
function activateOhosPluginsInPubspec(implementations) {
    if (!fs.existsSync(pubspecBackup)) {
        fs.copyFileSync(pubspec, pubspecBackup);
    }
    if (!fs.existsSync(pubspecLockBackup)) {
        fs.copyFileSync(pubspecLock, pubspecLockBackup);
    }
    let text = fs.readFileSync(pubspec, 'utf8');
    // Drop the Android/Rust plugin dependency in this milestone. dbus stays in
    // the resolution graph because the shared Linux/platform library imports
    // it unconditionally; it is pure Dart and does not create an OHOS native
    // module. rust_lib_flick_player is deliberately absent because OHOS Lite
    // audio uses native AVPlayer rather than Flick.
    text = text.replace(/^  rust_lib_flick_player:\n(?:    .*\n)+/gm, '');
    const insertion = implementations
        .map(([name]) => `  ${name}:\n    path: output/ohos-work/pubs/${name}`)
        .join('\n');
    if (!text.includes(`  ${implementations[0][0]}:`)) {
        const anchor = /^dependencies:\n/m;
        if (!anchor.test(text)) {
            throw new Error('pubspec.yaml has no dependencies block');
        }
        text = text.replace(anchor, `dependencies:\n${insertion}\n`);
        fs.writeFileSync(pubspec, text);
    }
}

function restorePubspec() {
    if (fs.existsSync(pubspecBackup)) {
        fs.copyFileSync(pubspecBackup, pubspec);
        fs.rmSync(pubspecBackup, { force: true });
    }
    if (fs.existsSync(pubspecLockBackup)) {
        fs.copyFileSync(pubspecLockBackup, pubspecLock);
        fs.rmSync(pubspecLockBackup, { force: true });
    }
}

function buildOverrides() {
    fs.mkdirSync(pubs, { recursive: true });
    const ui = prepareUiPackages();
    const implementations = prepareOhosPlugins();
    const host = prepareHostPlugins();
    const jni = prepareJniPackage();
    const overrides = { ...ui, ...implementations, ...host, ...jni };
    writeOverrides(overrides);
    activateOhosPluginsInPubspec(Object.entries(implementations));
    return overrides;
}

if (require.main === module) {
    buildOverrides();
    console.log('pubspec_overrides.yaml written for OHOS build');
}

module.exports = {
    activateOhosPluginsInPubspec,
    addOhosCases,
    buildOverrides,
    copyPackage,
    patchJniOhosAbi,
    prepareJniPackage,
    prepareOhosPlugins,
    prepareHostPlugins,
    prepareUiPackages,
    restorePubspec,
    writeOverrides,
};
