'use strict';

// Compile and stage the original Qt Linux FullMode host beside the Flutter
// Lite bundle. The two executables share one installation tree: Flutter keeps
// the root entrypoint, while Qt lives under bin/ with $ORIGIN/../lib RPATH.
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { distributionArgs } = require('./distribution.cjs');
const { buildVersion } = require('./release-version.cjs');

const resourceFiles = [
    'archive-baked-surface.bin',
    'archive-baked-surface-bc7.bin',
    'archive-baked-light.bin',
    'archive-baked-normal.bin',
    'archive-cassette.bin',
    'archive-cassette-indices.bin',
    'archive-cassette.json',
    'archive-assembly.bin',
    'archive-assembly-indices.bin',
    'archive-assembly.json',
    ...['archive-cassette', 'archive-assembly'].flatMap((name) =>
        ['.json', '.bin', '-indices.bin'].map((suffix) => `glass/${name}${suffix}`),
    ),
    'glass/glass-surface-bc7.bin',
    'NotoSansSymbols2-Regular.ttf',
    'slots.json',
    'scene-fixture.json',
    'boot-lettering-art.json',
    'misans-glyphs.json',
    ...['light', 'regular', 'demibold', 'bold'].map((weight) => `RhineMiSans-${weight}.otf`),
];

const excludedLibraries = new Set([
    'ld-linux-x86-64.so.2',
    'libc.so.6',
    'libm.so.6',
    'libmvec.so.1',
    'libdl.so.2',
    'libpthread.so.0',
    'librt.so.1',
    'libresolv.so.2',
    'libutil.so.1',
    'libnsl.so.1',
    'libgcc_s.so.1',
    'libstdc++.so.6',
    'libz.so.1',
    'libbz2.so.1.0',
    'liblzma.so.5',
    'libzstd.so.1',
    'libexpat.so.1',
    'libffi.so.8',
    'libpcre2-8.so.0',
    'libglib-2.0.so.0',
    'libgobject-2.0.so.0',
    'libgio-2.0.so.0',
    'libgmodule-2.0.so.0',
    'libmount.so.1',
    'libblkid.so.1',
    'libselinux.so.1',
    'libsystemd.so.0',
    'libudev.so.1',
    'libdbus-1.so.3',
    'libfontconfig.so.1',
    'libfreetype.so.6',
    'libharfbuzz.so.0',
    'libgraphite2.so.3',
    'libpng16.so.16',
    // Vendor GL / display / audio stacks must stay tied to the running desktop.
    'libGL.so.1',
    'libGLX.so.0',
    'libEGL.so.1',
    'libGLESv2.so.2',
    'libgbm.so.1',
    'libdrm.so.2',
    'libX11.so.6',
    'libX11-xcb.so.1',
    'libXau.so.6',
    'libXdmcp.so.6',
    'libXext.so.6',
    'libXrender.so.1',
    'libXi.so.6',
    'libXfixes.so.3',
    'libXcursor.so.1',
    'libXrandr.so.2',
    'libXinerama.so.1',
    'libXcomposite.so.1',
    'libXdamage.so.1',
    'libxcb.so.1',
    'libxkbcommon.so.0',
    'libwayland-client.so.0',
    'libwayland-cursor.so.0',
    'libwayland-egl.so.1',
    'libvulkan.so.1',
    'libpulse.so.0',
    'libasound.so.2',
]);
const excludedPattern =
    /^lib(?:wayland-|drm[_-]|vulkan|X11|Xext|Xrender|Xi\.|Xfixes|Xcursor|Xrandr|Xinerama|Xcomposite|Xdamage|Xau|Xdmcp|pulse|asound|nss|nspr|smime|softokn|freebl|plc|plds)/;
const imageFormatPlugins = /^libq(?:jpeg|gif|ico|svg|webp)\.so$/;

function run(command, args, options = {}) {
    const result = spawnSync(command, args, {
        cwd: options.cwd,
        encoding: options.capture ? 'utf8' : undefined,
        stdio: options.capture ? undefined : 'inherit',
        maxBuffer: options.maxBuffer,
        env: options.env || process.env,
    });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(`${command} exited with ${result.status}`);
    }
    return result.stdout || '';
}

function resolveQtRoot(explicit = '') {
    const candidates = [explicit, process.env.RHINE_QT_ROOT, process.env.QT_ROOT, '/usr', '/usr/local']
        .filter(Boolean)
        .map((candidate) => path.resolve(candidate));
    for (const candidate of candidates) {
        if (
            fs.existsSync(path.join(candidate, 'lib/cmake/Qt6/Qt6Config.cmake')) ||
            fs.existsSync(path.join(candidate, 'lib64/cmake/Qt6/Qt6Config.cmake'))
        ) {
            return candidate;
        }
    }
    throw new Error(
        '找不到 Qt 6.12 桌面开发包；请安装 qt6-base/qt6-declarative/qt6-multimedia，或设置 QT_ROOT/RHINE_QT_ROOT。',
    );
}

function qtQuery(qtRoot, key) {
    const kitCandidates = [path.join(qtRoot, 'bin/qmake6'), path.join(qtRoot, 'bin/qmake')].filter(
        (candidate) => fs.existsSync(candidate),
    );
    const commands = kitCandidates.length ? kitCandidates : ['qmake6', 'qmake'];
    for (const command of commands) {
        const result = spawnSync(command, ['-query', key], { encoding: 'utf8' });
        if (result.status === 0 && result.stdout.trim()) {
            return result.stdout.trim();
        }
    }
    throw new Error(`无法查询 Qt 的 ${key}`);
}

function qtTool(qtRoot, name) {
    const results = spawnSync('which', [name], { encoding: 'utf8' });
    const onPath = results.status === 0 ? results.stdout.trim() : '';
    const candidates = [
        path.join(qtQuery(qtRoot, 'QT_INSTALL_LIBEXECS'), name),
        path.join(qtQuery(qtRoot, 'QT_INSTALL_BINS'), name),
        onPath,
    ].filter(Boolean);
    for (const candidate of candidates) {
        if (fs.existsSync(candidate)) {
            return candidate;
        }
    }
    throw new Error(`找不到 Qt 工具 ${name}`);
}

function buildQtDesktop({ root, mode, qtRoot: explicitQtRoot }) {
    const qtRoot = resolveQtRoot(explicitQtRoot);
    const config = mode === 'debug' ? 'Debug' : 'Release';
    const buildDir = path.resolve(root, process.env.RHINE_QT_BUILD_DIR || path.join('build/qt-linux', mode));
    const version = buildVersion();
    const configure = [
        '-S',
        root,
        '-B',
        buildDir,
        '-G',
        'Ninja',
        `-DCMAKE_PREFIX_PATH=${qtRoot}`,
        `-DCMAKE_BUILD_TYPE=${config}`,
        '-DRHINE_PACKAGE_APP=OFF',
        ...distributionArgs(),
        `-DRHINE_VERSION=${version.version}`,
        `-DRHINE_RELEASE_BUILD=${version.release ? 'ON' : 'OFF'}`,
    ];
    run('cmake', configure, { cwd: root });
    const jobs = process.env.RHINE_BUILD_JOBS ? ['--parallel', process.env.RHINE_BUILD_JOBS] : [];
    run('cmake', ['--build', buildDir, '--target', 'RhineMusicDatabase', 'RhinePlaybackService', ...jobs], {
        cwd: root,
    });
    return { qtRoot, config, buildDir };
}

function prepareQtResources(root, bundle) {
    const python = process.env.PYTHON || 'python3';
    run(python, ['scripts/export-assets.py'], { cwd: root });
    run(python, ['scripts/bake-archive-lighting.py'], { cwd: root });
    for (const file of fs.readdirSync(path.join(root, 'Assets/fonts'))) {
        fs.copyFileSync(path.join(root, 'Assets/fonts', file), path.join(root, 'output/resources', file));
    }

    const resources = path.join(bundle, 'resources');
    fs.rmSync(resources, { recursive: true, force: true });
    fs.mkdirSync(resources, { recursive: true });
    for (const name of resourceFiles) {
        const source = path.join(root, 'output/resources', name);
        if (!fs.existsSync(source)) {
            throw new Error(`Qt FullMode resource missing: ${name}`);
        }
        const target = path.join(resources, name);
        fs.mkdirSync(path.dirname(target), { recursive: true });
        fs.copyFileSync(source, target);
    }
    fs.cpSync(path.join(root, 'licenses/Qt'), path.join(resources, 'Qt-Licenses'), {
        recursive: true,
    });
    fs.copyFileSync(path.join(root, 'Resources/rhine-plugin.xml'), path.join(resources, 'rhine-plugin.xml'));

    const bridgeSource = path.join(bundle, 'data/music_bridge/MusicBridge');
    const worker = path.join(bridgeSource, 'worker.cjs');
    const control = path.join(bridgeSource, 'plugin-control-cli.cjs');
    if (!fs.existsSync(worker) || !fs.existsSync(control)) {
        throw new Error('Flutter bundle 缺少 MusicBridge 运行时，无法装配 Qt FullMode');
    }
    fs.cpSync(bridgeSource, path.join(resources, 'MusicBridge'), {
        recursive: true,
    });
}

function directNeeded(file) {
    const result = spawnSync('readelf', ['-d', file], { encoding: 'utf8' });
    if (result.status !== 0) {
        return null;
    }
    const needed = new Set();
    for (const line of (result.stdout || '').split('\n')) {
        const match = /\(NEEDED\).*\[(\S+)\]/.exec(line);
        if (match) {
            needed.add(match[1]);
        }
    }
    return needed;
}

function isExcludedLibrary(name) {
    return excludedLibraries.has(name) || excludedPattern.test(name);
}

function sharedObjects(directory) {
    const found = [];
    for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
        const full = path.join(directory, entry.name);
        if (entry.isDirectory()) {
            found.push(...sharedObjects(full));
        } else if (entry.name.endsWith('.so')) {
            found.push(full);
        }
    }
    return found;
}

function copyDependencyClosure(bundle, initialSources, additionalLibraries = new Map()) {
    const libraries = path.join(bundle, 'lib');
    fs.mkdirSync(libraries, { recursive: true });
    const pending = [...initialSources];
    const deployed = new Set();
    while (pending.length) {
        const source = pending.pop();
        if (!fs.existsSync(source)) {
            continue;
        }
        const result = spawnSync('ldd', [source], { encoding: 'utf8' });
        if (result.status !== 0) {
            continue;
        }
        const direct = directNeeded(source);
        const needed = direct || null;
        for (const line of (result.stdout || '').split('\n')) {
            const match = /^\s*(\S+) => (\S+) \(0x[0-9a-f]+\)$/.exec(line);
            if (!match) {
                continue;
            }
            const name = path.basename(match[1]);
            const location = match[2];
            if (match[1].includes('/') || (needed && !needed.has(name))) {
                continue;
            }
            if (deployed.has(name) || isExcludedLibrary(name)) {
                continue;
            }
            if (!fs.existsSync(location)) {
                continue;
            }
            const replacement = additionalLibraries.get(name);
            const sourceLibrary = replacement || location;
            const destination = path.join(libraries, name);
            deployed.add(name);
            if (!fs.existsSync(destination)) {
                fs.copyFileSync(sourceLibrary, destination);
                fs.chmodSync(destination, 0o755);
            }
            pending.push(destination);
        }
    }
}

function writeFullModeWrapper(bundle) {
    const wrapper = path.join(bundle, 'bin/rhine-fullmode');
    fs.writeFileSync(
        wrapper,
        [
            '#!/bin/sh',
            'set -eu',
            'here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)',
            'lib="$here/../lib"',
            'export LD_LIBRARY_PATH="$lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"',
            'exec "$here/RhineMusicDatabase" "$@"',
            '',
        ].join('\n'),
    );
    fs.chmodSync(wrapper, 0o755);
}

function verifyBundleDependencies(bundle) {
    const lib = path.join(bundle, 'lib');
    const files = [
        path.join(bundle, 'bin/RhineMusicDatabase'),
        path.join(bundle, 'bin/RhinePlaybackService'),
        ...sharedObjects(path.join(bundle, 'plugins')),
        ...sharedObjects(path.join(bundle, 'qml')),
    ];
    const environment = {
        ...process.env,
        LD_LIBRARY_PATH: lib,
    };
    for (const file of files) {
        const result = spawnSync('ldd', [file], {
            encoding: 'utf8',
            env: environment,
        });
        const output = result.stdout || '';
        if (result.status !== 0 || /\bnot found\b/.test(output)) {
            throw new Error(
                `Qt FullMode dependency check failed for ${path.relative(bundle, file)}:\n${output}`,
            );
        }
        for (const line of output.split('\n')) {
            const match = /^\s*(\S+) => (\S+) \(0x[0-9a-f]+\)$/.exec(line);
            if (!match || !fs.existsSync(path.join(lib, path.basename(match[1])))) {
                continue;
            }
            if (!path.resolve(match[2]).startsWith(lib + path.sep)) {
                throw new Error(
                    `Qt FullMode dependency escaped the bundle: ${match[1]} -> ${match[2]} (from ${path.relative(bundle, file)})`,
                );
            }
        }
    }
}

function deployQtRuntime(root, qtRoot, bundle) {
    const plugins = path.join(bundle, 'plugins');
    fs.rmSync(plugins, { recursive: true, force: true });
    fs.mkdirSync(plugins, { recursive: true });
    const pluginSource = qtQuery(qtRoot, 'QT_INSTALL_PLUGINS');
    const sources = [
        path.join(bundle, 'bin/RhineMusicDatabase'),
        path.join(bundle, 'bin/RhinePlaybackService'),
    ];

    for (const folder of [
        'sqldrivers',
        'platforms',
        'imageformats',
        'tls',
        'multimedia',
        'networkinformation',
        'platforminputcontexts',
        'xcbglintegrations',
        'wayland-shell-integration',
        'wayland-decoration-client',
        'wayland-graphics-integration-client',
    ]) {
        const directory = path.join(pluginSource, folder);
        if (!fs.existsSync(directory)) {
            continue;
        }
        for (const file of fs.readdirSync(directory)) {
            if (!file.endsWith('.so')) {
                continue;
            }
            if (
                folder === 'platforms' &&
                !/^libq(?:xcb|wayland(?:-\w+)?|offscreen|minimal)\.so$/.test(file)
            ) {
                continue;
            }
            if (folder === 'imageformats' && !imageFormatPlugins.test(file)) {
                continue;
            }
            if (folder === 'sqldrivers' && file !== 'libqsqlite.so') {
                continue;
            }
            const destination = path.join(plugins, folder, file);
            fs.mkdirSync(path.dirname(destination), { recursive: true });
            fs.copyFileSync(path.join(directory, file), destination);
            sources.push(destination);
        }
    }
    if (!fs.existsSync(path.join(plugins, 'platforms/libqxcb.so'))) {
        throw new Error('Qt X11 platform plugin missing; Linux FullMode cannot start');
    }

    const qmlSource = qtQuery(qtRoot, 'QT_INSTALL_QML');
    const scanned = spawnSync(
        qtTool(qtRoot, 'qmlimportscanner'),
        [
            '-rootPath',
            path.join(root, 'Qt/qml'),
            '-importPath',
            qmlSource,
            '-importPath',
            path.join(root, 'Qt/qml'),
        ],
        { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
    );
    if (scanned.status !== 0) {
        const detail = `${scanned.stderr || ''}${scanned.stdout || ''}`
            .trim()
            .split('\n')
            .slice(-5)
            .join('\n');
        throw new Error(`QML import scan failed${detail ? `: ${detail}` : ''}`);
    }
    const modules = new Set();
    for (const entry of JSON.parse(scanned.stdout.replace(/^[^{[]*/, ''))) {
        if (entry.path && entry.path.startsWith(qmlSource + path.sep)) {
            modules.add(path.relative(qmlSource, entry.path));
        }
    }
    const qmlTargets = path.join(bundle, 'qml');
    fs.rmSync(qmlTargets, { recursive: true, force: true });
    fs.mkdirSync(qmlTargets, { recursive: true });
    for (const module of modules) {
        const source = path.join(qmlSource, module);
        if (!fs.existsSync(source)) {
            continue;
        }
        const destination = path.join(qmlTargets, module);
        fs.cpSync(source, destination, { recursive: true });
        sources.push(...sharedObjects(destination));
    }

    fs.writeFileSync(
        path.join(bundle, 'bin/qt.conf'),
        '[Paths]\nPrefix=..\nPlugins=plugins\nQmlImports=qml\n',
    );
    copyDependencyClosure(bundle, sources);
}

function stageQtDesktop({ root, bundle, qtRoot, config, buildDir }) {
    const bin = path.join(bundle, 'bin');
    fs.rmSync(bin, { recursive: true, force: true });
    fs.mkdirSync(bin, { recursive: true });
    const installRoot = path.join(buildDir, 'install-root');
    fs.rmSync(installRoot, { recursive: true, force: true });
    run('cmake', ['--install', buildDir, '--prefix', installRoot], { cwd: root });
    for (const name of ['RhineMusicDatabase', 'RhinePlaybackService']) {
        const source = path.join(installRoot, 'bin', name);
        if (!fs.existsSync(source)) {
            throw new Error(`Qt install did not produce bin/${name}`);
        }
        const destination = path.join(bin, name);
        fs.copyFileSync(source, destination);
        fs.chmodSync(destination, 0o755);
    }
    prepareQtResources(root, bundle);
    deployQtRuntime(root, qtRoot, bundle);
    writeFullModeWrapper(bundle);
    verifyBundleDependencies(bundle);
}

module.exports = {
    buildQtDesktop,
    deployQtRuntime,
    resolveQtRoot,
    stageQtDesktop,
};
