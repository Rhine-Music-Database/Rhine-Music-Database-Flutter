// Android/Flutter 共用资源准备入口。
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { spawnSync } = require('node:child_process');
const { distributionArgs, readDistribution } = require('./distribution.cjs');
const root = path.resolve(__dirname, '..');
process.chdir(root);
const resourcesOnly = process.argv[2] === '--resources-only';
const win = process.platform === 'win32';
const mac = process.platform === 'darwin';
const linux = process.platform === 'linux';
if (!resourcesOnly && !win && !mac && !linux) {
    throw Error('Supported platforms: macOS, Linux and Windows');
}

const python = process.env.PYTHON || 'python3';
const androidBuild = process.env.RHINE_ANDROID_BUILD === '1';

/** 串行执行资源准备命令；参数不经过 Shell 解释。 */
function run(command, args = [], env = {}) {
    const result = spawnSync(command, args, {
        stdio: 'inherit',
        env: {
            ...process.env,
            ...env,
        },
        shell: false,
    });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw Error(`${command} exited with ${result.status}`);
    }
}

/** 读取实际执行的 npm 版本，用于判断新版本才有的安全开关。 */
function npmVersion() {
    const cli = process.env.npm_execpath;
    const result = spawnSync(cli ? process.execPath : 'npm', cli ? [cli, '--version'] : ['--version'], {
        encoding: 'utf8',
    });
    return result.status === 0 ? result.stdout.trim() : '';
}

/**
 * npm 11.6 起默认拒绝安装 remote 类型的依赖，而部分插件锁定的上游 SDK 正是 codeload tarball。
 * 只对声明在根 package.json 的远程来源放行，旧版 npm 不传该参数。
 */
function npmRemoteArgs() {
    const [major, minor] = npmVersion().split('.').map(Number);
    return major > 11 || (major === 11 && minor >= 6) ? ['--allow-remote=root'] : [];
}

function npmCi(folder) {
    const args = [
        'ci',
        '--prefix',
        folder,
        '--omit=dev',
        '--ignore-scripts',
        '--no-audit',
        '--no-fund',
        ...npmRemoteArgs(),
    ];
    const cli = process.env.npm_execpath;
    if (cli) {
        run(process.execPath, [cli, ...args]);
    } else {
        run('npm', args);
    }
}

/** 准备字体、场景资源、锁定的桥接依赖与 Android/Flutter 共用资源。 */
function prepareResources() {
    fs.mkdirSync('output', {
        recursive: true,
    });
    run(python, ['scripts/check-qt-project.py']);
    const store = process.argv[2] === '--resources-only' && process.argv.includes('--appstore');
    const args = store ? ['--appstore'] : [];
    const resources = store ? 'output/appstore/resources' : 'output/resources';
    run(python, ['scripts/export-assets.py', ...args]);
    run(python, ['scripts/bake-archive-lighting.py', ...args]);
    if (store) {
        fs.cpSync('Assets/appstore/fonts', path.join(resources, 'fonts'), { recursive: true });
        fs.copyFileSync('Assets/fonts/NotoSansSymbols2-Regular.ttf', path.join(resources, 'NotoSansSymbols2-Regular.ttf'));
        return;
    }
    for (const file of fs.readdirSync('Assets/fonts')) {
        fs.copyFileSync(path.join('Assets/fonts', file), path.join(resources, file));
    }

    run(process.execPath, ['scripts/check-music-upstream.cjs']);
    const bridge = 'output/resources/MusicBridge';
    fs.mkdirSync(bridge, {
        recursive: true,
    });
    for (const name of fs.readdirSync(bridge)) {
        if (name !== 'node_modules') {
            fs.rmSync(path.join(bridge, name), { recursive: true, force: true });
        }
    }
    for (const file of [
        'worker.cjs',
        'plugin-control.cjs',
        'plugin-control-cli.cjs',
        'plugin-package.cjs',
        'ios-runtime.cjs',
        'android-web-apis.cjs',
        'ios-web-apis.cjs',
        'ios-system-trust.cjs',
        'lyrics-format.cjs',
        'lyrics-furigana.cjs',
        'lyrics-cantonese.cjs',
        'cantonese-dictionary.cjs',
        'lyrics-text.cjs',
        'lyrics-source.json',
        'LyricsKit-LICENSE',
        'package.json',
        'package-lock.json',
    ]) {
        fs.copyFileSync(path.join('MusicBridge', file), path.join(bridge, file));
    }
    fs.cpSync('MusicBridge/client', path.join(bridge, 'client'), {
        recursive: true,
    });
    // The Cantonese dictionary is shared by desktop and embedded mobile runtimes.
    fs.cpSync('MusicBridge/cantonese-data', path.join(bridge, 'cantonese-data'), {
        recursive: true,
    });
    fs.cpSync('MusicBridge/core', path.join(bridge, 'core'), {
        recursive: true,
    });
    fs.cpSync('MusicBridge/plugins', path.join(bridge, 'plugins'), {
        recursive: true,
    });

    const dependencyHash = createHash('sha256')
        .update(fs.readFileSync(path.join(bridge, 'package.json')))
        .update(fs.readFileSync(path.join(bridge, 'package-lock.json')))
        .digest('hex');
    const stamp = path.join(bridge, 'node_modules', '.rhine-lock.sha256');
    const installedHash = fs.existsSync(stamp) ? fs.readFileSync(stamp, 'utf8') : '';
    if (installedHash !== dependencyHash) {
        npmCi(bridge);
        fs.writeFileSync(stamp, dependencyHash);
    }
    // Android/Flutter uses libnode.so and never needs a standalone Node binary.
    if (androidBuild || resourcesOnly) {
        return;
    }
    const binary =
        process.env.RHINE_NODE_BINARY ||
        (mac && process.arch === 'arm64' ? path.resolve('vendor/node-arm64/node') : process.execPath);
    // 官方独立分发包把 LICENSE 放在 bin 的上一级；两种解压布局都要能识别。
    const license =
        process.env.RHINE_NODE_LICENSE ||
        [path.join(path.dirname(binary), 'LICENSE'), path.resolve(path.dirname(binary), '../LICENSE')].find(
            (candidate) => fs.existsSync(candidate),
        );
    if (!fs.existsSync(binary) || !license) {
        throw Error(
            'Provide RHINE_NODE_BINARY and its matching RHINE_NODE_LICENSE (official standalone distribution)',
        );
    }
    if (mac) {
        const deps = spawnSync('otool', ['-L', binary], {
            encoding: 'utf8',
        });
        if (
            deps.status !== 0 ||
            /\/opt\/|\/Users\/|@rpath/.test(deps.stdout.split('\n').slice(1).join('\n'))
        ) {
            throw Error('Node must be an official standalone distribution');
        }
    }
    if (linux) {
        // 发行版自带的 node 链接了系统 ICU 与 absl，只有官方静态包能随 AppImage 分发。
        const deps = spawnSync('ldd', [binary], {
            encoding: 'utf8',
        });
        if (deps.status !== 0) {
            throw Error('Node must be an official standalone distribution');
        }
        // 官方静态包只依赖 glibc 与 GCC 运行库；出现其他动态依赖说明用的是发行版构建。
        // 部分官方构建会额外链接 libatomic（GCC 运行时自带的原子操作库）。
        const exposed = deps.stdout
            .split('\n')
            .filter((line) => line.includes('=>'))
            .map((line) => path.basename(line.split('=>')[0].trim()))
            .filter(
                (name) =>
                    !/^(?:ld-linux[\w.-]*|libc|libm|libmvec|libdl|libpthread|librt|libgcc_s|libstdc\+\+|libatomic)\.so/.test(
                        name,
                    ),
            );
        if (exposed.length) {
            throw Error(`Node must be an official standalone distribution: ${exposed.join(', ')}`);
        }
    }
    fs.copyFileSync(binary, path.join(bridge, nodeName));
    fs.copyFileSync(license, path.join(bridge, 'NODE-LICENSE'));
    fs.chmodSync(path.join(bridge, nodeName), 0o755);
    // 桥接在部署前打成单文件
    run(process.execPath, ['scripts/bundle-bridge.cjs']);
    // 同步清理旧暂存文件，开发运行与发布包使用相同的纯原生资源。
    for (const name of [
        'room-pmrem.bin',
        'dfg-lut.bin',
        'ao-kernel.bin',
        'ao-noise.bin',
        'runtime.js',
        'timeline.js',
        'qt-logic.js',
        'archive-cassette-geometry.json',
        'archive-assembly-geometry.json',
    ]) {
        fs.rmSync(path.join('output/resources', name), { force: true });
    }
}
/**
 * 验证 Qt kit 后串行配置和编译，返回部署所需的路径与构建类型。
 */
function buildQt() {
    if (win || mac) {
        run(process.execPath, ['scripts/prepare-crash-tools.cjs']);
    }
    // Linux 的 Qt 通常由发行版装在 /usr，其余平台从 kit 目录读取。
    const qtRoots = new Map([
        [true, path.join(os.homedir(), 'Qt/6.12.0/macos')],
        [false, linux ? '/usr' : ''],
    ]);
    const qt = process.env.QT_ROOT || qtRoots.get(mac);
    if (!qt || !fs.existsSync(path.join(qt, 'lib/cmake/Qt6/Qt6Config.cmake'))) {
        throw Error('Set QT_ROOT to a Qt desktop kit with Shader Tools and private headers');
    }
    const config = process.env.RHINE_BUILD_TYPE || 'Release';
    const version = buildVersion();
    const configure = [
        '-S',
        '.',
        '-B',
        'output/qt-build',
        '-G',
        'Ninja',
        `-DCMAKE_PREFIX_PATH=${qt}`,
        `-DCMAKE_BUILD_TYPE=${config}`,
        '-DRHINE_PACKAGE_APP=OFF',
        ...distributionArgs(),
        `-DRHINE_VERSION=${version.version}`,
        `-DRHINE_RELEASE_BUILD=${version.release ? 'ON' : 'OFF'}`,
    ];
    if (win || mac) {
        // CMake 生成符号时使用当前运行的 Node，避免依赖 PATH 里的系统安装。
        configure.push(`-DRHINE_CRASH_NODE=${process.execPath}`);
        configure.push(`-DRHINE_SENTRY_ENVIRONMENT=${sentryEnvironment(version)}`);
    }
    run('cmake', configure);
    run('cmake', ['--build', 'output/qt-build']);
    if (win || mac) {
        // 符号生成只在打包流程执行一次，避免每次增量链接都重跑 dsymutil/dump_syms。
        run('cmake', ['--build', 'output/qt-build', '--target', 'RhineCrashSymbols']);
    }
    return {
        qt,
        config,
    };
}
/**
 * MSVC 运行库部署
 * 仅从当前开发环境的可分发目录取 DLL；缺少运行库时禁止生成不完整的发布包。
 */
function deployWindowsRuntime(app, config) {
    let redist = process.env.VCToolsRedistDir;
    if (!redist) {
        const base = path.join(process.env.VCINSTALLDIR || '', 'Redist/MSVC');
        if (!fs.existsSync(base)) {
            throw new Error('MSVC redist directory missing; build in a Visual Studio developer shell');
        }
        const versions = fs.readdirSync(base).filter((name) => /^\d+\.\d+\.\d+$/.test(name));
        versions.sort((first, second) => second.localeCompare(first, undefined, { numeric: true }));
        if (!versions.length) {
            throw new Error('MSVC redistributable runtime missing');
        }
        redist = path.join(base, versions[0]);
    }
    const debug = config === 'Debug';
    const architecture = path.join(redist, ...(debug ? ['debug_nonredist', 'x64'] : ['x64']));
    const directory = fs
        .readdirSync(architecture)
        .find((name) => (debug ? /^Microsoft\.VC\d+\.DebugCRT$/ : /^Microsoft\.VC\d+\.CRT$/).test(name));
    if (!directory) {
        throw new Error('MSVC x64 runtime DLL directory missing');
    }
    const runtime = path.join(architecture, directory);
    const libraries = fs.readdirSync(runtime).filter((name) => name.toLowerCase().endsWith('.dll'));
    const suffix = debug ? 'd.dll' : '.dll';
    for (const name of ['msvcp140' + suffix, 'vcruntime140' + suffix, 'vcruntime140_1' + suffix]) {
        if (!libraries.includes(name)) {
            throw new Error(`MSVC runtime library missing: ${name}`);
        }
    }
    for (const name of libraries) {
        fs.copyFileSync(path.join(runtime, name), path.join(app, name));
    }
}

/** 删除 AppDir 里的开发期文件，压缩前再清一次，避免部署顺序影响结果。 */
function pruneLinuxAppDir(app) {
    for (const relative of linuxPrunedDirectories) {
        fs.rmSync(path.join(app, relative), {
            recursive: true,
            force: true,
        });
    }
    for (const file of listFiles(path.join(app, 'usr'))) {
        if (linuxPrunedSuffixes.some((suffix) => file.endsWith(suffix))) {
            fs.rmSync(file, {
                force: true,
            });
        }
    }
}

/**
 * 写入 AppImage 根目录的入口文件
 * AppRun 只补运行环境变量并转交参数，程序自身仍按 AppDir 前缀查找资源。
 */
function prepareLinuxAppDir(app) {
    const desktop = 'rhine-music-database.desktop';
    fs.writeFileSync(
        path.join(app, desktop),
        [
            '[Desktop Entry]',
            'Type=Application',
            'Name=RHINE MUSIC DATABASE',
            'GenericName=Music Library',
            'Comment=原生音乐资料库',
            'Exec=RhineMusicDatabase --import-plugin %F',
            'Icon=rhine-music-database',
            'Terminal=false',
            'MimeType=application/x-rhineplugin;',
            'Categories=AudioVideo;Audio;Player;',
            'StartupWMClass=RhineMusicDatabase',
            'X-AppImage-Name=RhineMusicDatabase',
            '',
        ].join('\n'),
    );
    const mimePackages = path.join(app, 'usr/share/mime/packages');
    fs.mkdirSync(mimePackages, { recursive: true });
    fs.copyFileSync('Resources/rhine-plugin.xml', path.join(mimePackages, 'rhine-plugin.xml'));
    fs.copyFileSync('Assets/icons/icon-256.png', path.join(app, 'rhine-music-database.png'));
    fs.copyFileSync('Assets/icons/icon-256.png', path.join(app, '.DirIcon'));
    const appRun = path.join(app, 'AppRun');
    fs.writeFileSync(
        appRun,
        [
            '#!/bin/sh',
            '# AppImage 入口：只补运行环境，参数原样转交。',
            'set -eu',
            'here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)',
            'export LD_LIBRARY_PATH="$here/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"',
            'export QT_PLUGIN_PATH="$here/usr/plugins"',
            'export QML_IMPORT_PATH="$here/usr/qml"',
            'export QT_QPA_PLATFORM_PLUGIN_PATH="$here/usr/plugins/platforms"',
            '# 没有显示服务器时提前说清楚：否则 Qt 只会甩一句 could not load the Qt platform plugin。',
            'if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then',
            '    echo "Rhine: 未检测到 DISPLAY 或 WAYLAND_DISPLAY：当前没有可用的显示服务器。" >&2',
            '    echo "Rhine: 纯 Xorg 会话请确认 DISPLAY 已导出；无头环境请用 --self-test。" >&2',
            'fi',
            '# 平台插件在启动时固定：纯 X11 / XWayland 用 RHINE_QPA_PLATFORM=xcb 强制走 X11。',
            'exit_code=0',
            '"$here/usr/bin/RhineMusicDatabase" "$@" || exit_code=$?',
            'exit "$exit_code"',
            '',
        ].join('\n'),
    );
    fs.chmodSync(appRun, 0o755);
}

/**
 * 组装独立应用并执行平台部署和签名，所有文件沿用原资源清单。
 */
function deployApp(qt, config, buildDirectory, existingBundle = '') {
    const { sentry: withSentry } = readDistribution(buildDirectory);
    const app = path.resolve(existingBundle || defaultAppPath);
    if (!existingBundle && fs.existsSync(app)) {
        fs.renameSync(app, app + '.previous-' + Date.now());
    }
    const resources = path.join(app, resourceDirectory);
    // Linux 先备好自编的 FFmpeg，再进入依赖闭包，避免把发行版的编码器库收进来。
    const ffmpegLibraries = linux ? prepareLinuxFFmpeg(qt) : new Map();
    if (mac && !existingBundle) {
        fs.cpSync('output/qt-build/RhineMusicDatabase.app', app, {
            recursive: true,
        });
    } else if (linux) {
        // AppImage 使用带前缀的 AppDir；程序与资源同目录，便于沿用现有资源查找顺序。
        // 走安装规则而非直接复制构建产物，才能带上相对 $ORIGIN 的 RPATH。
        run('cmake', ['--install', 'output/qt-build', '--prefix', path.join(app, 'usr')]);
        fs.chmodSync(path.join(app, 'usr/bin/RhineMusicDatabase'), 0o755);
    } else if (!mac) {
        fs.mkdirSync(app, {
            recursive: true,
        });
        fs.copyFileSync('output/qt-build/RhineMusicDatabase.exe', path.join(app, 'RHINE MUSIC DATABASE.exe'));
        fs.copyFileSync(
            'output/qt-build/RhinePlaybackService.exe',
            path.join(app, 'RhinePlaybackService.exe'),
        );
        for (const name of ['crashpad_handler.exe', 'RhineCrashReporter.exe', 'crashpad_wer.dll']) {
            fs.copyFileSync(path.join('output/qt-build', name), path.join(app, name));
        }
        if (withSentry) {
            for (const name of ['sentry-crash.exe', 'sentry-wer.dll', 'Sentry-LICENSE']) {
                fs.copyFileSync(path.join('output/qt-build', name), path.join(app, name));
            }
        }
        for (const name of ['crash-tools', 'crash-symbols']) {
            fs.cpSync(path.join('output/qt-build', name), path.join(app, name), { recursive: true });
        }
    }

    fs.mkdirSync(resources, { recursive: true });
    if (process.platform === 'darwin') {
        // 清理旧布局的生成 helper，避免同一个包同时包含两种应用身份。
        fs.rmSync(path.join(app, 'Contents/MacOS/RhinePlaybackService'), { force: true });
        if (!withSentry) {
            fs.rmSync(path.join(app, 'Contents/MacOS/sentry-crash'), { force: true });
            fs.rmSync(path.join(resources, 'Sentry-LICENSE'), { force: true });
        }
    }
    if (mac) {
        fs.mkdirSync('output/qt-icon', {
            recursive: true,
        });
        run(path.join(app, 'Contents/MacOS/RhineMusicDatabase'), ['--make-icon', 'output/qt-icon'], {
            QT_QPA_PLATFORM: 'offscreen',
        });
        run(python, ['scripts/package-icon.py', 'output/qt-icon', path.join(resources, 'AppIcon.icns')]);
        for (const plugin of [
            'platforms/libqcocoa.dylib',
            'platforms/libqoffscreen.dylib',
            'imageformats/libqjpeg.dylib',
            'imageformats/libqgif.dylib',
            'imageformats/libqico.dylib',
            'tls/libqsecuretransportbackend.dylib',
            'networkinformation/libqapplenetworkinformation.dylib',
            'multimedia/libdarwinmediaplugin.dylib',
            'multimedia/libffmpegmediaplugin.dylib',
        ]) {
            const dest = path.join(app, 'Contents/PlugIns', plugin);
            fs.mkdirSync(path.dirname(dest), {
                recursive: true,
            });
            fs.copyFileSync(path.join(qt, 'plugins', plugin), dest);
        }
        const sqliteDriver = path.join(qt, 'plugins/sqldrivers/libqsqlite.dylib');
        if (fs.existsSync(sqliteDriver)) {
            const destination = path.join(app, 'Contents/PlugIns/sqldrivers/libqsqlite.dylib');
            fs.mkdirSync(path.dirname(destination), { recursive: true });
            fs.copyFileSync(sqliteDriver, destination);
        }
        deployMacAudioLibraries(qt, app);
        if (config === 'Debug') {
            for (const plugin of ['local', 'server', 'preview', 'quickprofiler', 'quickeventreplay']) {
                const dest = path.join(app, 'Contents/PlugIns/qmltooling', `libqmldbg_${plugin}.dylib`);
                fs.mkdirSync(path.dirname(dest), {
                    recursive: true,
                });
                fs.copyFileSync(path.join(qt, 'plugins/qmltooling', path.basename(dest)), dest);
            }
        }
        run(path.join(qt, 'bin/macdeployqt'), [
            app,
            '-qmldir=' + path.join(root, 'Qt/qml'),
            '-always-overwrite',
            '-executable=' +
                path.join(
                    app,
                    'Contents/Helpers/RhinePlaybackService.app/Contents/MacOS/RhinePlaybackService',
                ),
            '-no-plugins',
            // 资源尚未装入，嵌套 helper 也未封装签名；部署完成后统一由下方签名流程处理。
            '-no-codesign',
        ]);
        fs.writeFileSync(
            path.join(resources, 'qt.conf'),
            '[Paths]\nPrefix=.\nPlugins=PlugIns\nQmlImports=Resources/qml\n',
        );
    } else if (win) {
        run(path.join(qt, 'bin/windeployqt.exe'), [
            '--' + config.toLowerCase(),
            '--qmldir',
            path.join(root, 'Qt/qml'),
            '--no-translations',
            '--no-system-d3d-compiler',
            '--no-compiler-runtime',
            path.join(app, 'RHINE MUSIC DATABASE.exe'),
        ]);
        deployWindowsRuntime(app, config);
        // 系统网络状态后端通过插件动态载入，不能仅依靠可执行文件依赖扫描。
        const networkPlugins = path.join(qt, 'plugins/networkinformation');
        if (fs.existsSync(networkPlugins)) {
            const destination = path.join(app, 'networkinformation');
            fs.mkdirSync(destination, { recursive: true });
            for (const file of fs.readdirSync(networkPlugins)) {
                const isDebug = file.endsWith('d.dll');
                if (file.endsWith('.dll') && isDebug === (config === 'Debug')) {
                    fs.copyFileSync(path.join(networkPlugins, file), path.join(destination, file));
                }
            }
        }
        // windeployqt 默认只带 Windows 平台插件；离线发布包测试也需要 offscreen 插件。
        const offscreen = config === 'Debug' ? 'qoffscreend.dll' : 'qoffscreen.dll';
        fs.mkdirSync(path.join(app, 'platforms'), {
            recursive: true,
        });
        fs.copyFileSync(
            path.join(qt, 'plugins/platforms', offscreen),
            path.join(app, 'platforms', offscreen),
        );
        fs.writeFileSync(path.join(app, 'qt.conf'), '[Paths]\nPlugins=.\nQmlImports=qml\n');
        const sqlDrivers = path.join(app, 'sqldrivers');
        if (fs.existsSync(sqlDrivers)) {
            for (const filename of fs.readdirSync(sqlDrivers)) {
                if (!/^qsqlited?\.dll$/i.test(filename)) {
                    fs.rmSync(path.join(sqlDrivers, filename), { force: true });
                }
            }
        }
    }
    if (linux) {
        prepareLinuxAppDir(app);
        deployLinuxRuntime(qt, app, path.join(app, 'usr/bin/RhineMusicDatabase'), ffmpegLibraries);
        reportLinuxBundle(app, ffmpegLibraries);
    }
    // 先部署 Qt，再装入大量 SDK 文件，避免部署工具逐个扫描非原生依赖。
    run(process.execPath, ['scripts/package-resources.cjs', resources]);
    fs.copyFileSync('LICENSE', path.join(resources, 'LICENSE'));
    // 只复制第三方库的许可证文件，不复制源码包。
    const thirdParty = path.join(resources, 'third-party');
    fs.mkdirSync(path.join(thirdParty, 'taglib'), { recursive: true });
    fs.mkdirSync(path.join(thirdParty, 'utfcpp'), { recursive: true });
    fs.copyFileSync(path.join('vendor/taglib/COPYING.LGPL'), path.join(thirdParty, 'taglib/COPYING.LGPL'));
    fs.copyFileSync(path.join('vendor/taglib/COPYING.MPL'), path.join(thirdParty, 'taglib/COPYING.MPL'));
    fs.copyFileSync(path.join('vendor/taglib/source.json'), path.join(thirdParty, 'taglib/source.json'));
    fs.copyFileSync(path.join('vendor/utfcpp/LICENSE'), path.join(thirdParty, 'utfcpp/LICENSE'));
    fs.copyFileSync(path.join('vendor/utfcpp/source.json'), path.join(thirdParty, 'utfcpp/source.json'));
    // 随包的 FFmpeg 以 LGPL-2.1-or-later 构建，许可全文、来源与构建参数一起进包。
    if (ffmpegLibraries.size) {
        const ffmpeg = path.join(thirdParty, 'FFmpeg');
        fs.mkdirSync(ffmpeg, { recursive: true });
        fs.cpSync('licenses/FFmpeg', ffmpeg, { recursive: true });
        fs.copyFileSync('vendor/ffmpeg/source.json', path.join(ffmpeg, 'source.json'));
        fs.copyFileSync(
            path.join('output/dependencies/ffmpeg-linux/install/build.json'),
            path.join(ffmpeg, 'build.json'),
        );
    }
    fs.copyFileSync('vendor/qrcodegen/qrcodegen.hpp', path.join(resources, 'qrcodegen-LICENSE.hpp'));
    fs.cpSync('licenses/Qt', path.join(resources, 'Qt-Licenses'), {
        recursive: true,
    });
    // Linux 的 Qt 由发行版安装，许可文件位置不固定，沿用仓库内的清单。
    const qtLicenses = linux ? '' : path.resolve(qt, '../../Licenses');
    if (qtLicenses && fs.existsSync(qtLicenses)) {
        fs.cpSync(qtLicenses, path.join(resources, 'Qt-Licenses'), {
            recursive: true,
        });
    }
    if (mac) {
        run('codesign', ['--force', '--sign', '-', path.join(resources, 'MusicBridge/node')]);
        if (withSentry) {
            run('codesign', ['--force', '--sign', '-', path.join(app, 'Contents/MacOS/sentry-crash')]);
        }
        // 先封装 helper 的资源签名，再签外层应用，避免沿用链接器留下的裸可执行文件签名。
        run('codesign', [
            '--force',
            '--sign',
            '-',
            path.join(app, 'Contents/Helpers/RhinePlaybackService.app'),
        ]);
        run('codesign', ['--force', '--deep', '--sign', '-', app]);
        run('codesign', ['--verify', '--deep', '--strict', app]);
        if (!existingBundle) {
            // 新包通过签名校验后，再清除当前和历次构建留下的备份。
            const directory = path.dirname(app);
            const prefix = path.basename(app) + '.previous-';
            for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
                if (
                    entry.isDirectory() &&
                    entry.name.startsWith(prefix) &&
                    /^\d+$/.test(entry.name.slice(prefix.length))
                ) {
                    fs.rmSync(path.join(directory, entry.name), { recursive: true, force: true });
                }
            }
        }
    }
    if (linux) {
        const image = packageAppImage(app);
        return image;
    }
    return app;
}
prepareResources();
if (process.argv[2] === '--resources-only') {
    console.log('Resources prepared');
} else if (process.argv[2] === '--cmake-package') {
    // Qt Creator 的链接产物原地打包，不再次启动 CMake 或覆盖其他构建目录。
    const [, , , bundle, qt, config] = process.argv;
    if (!mac || !bundle || !qt || !config) {
        throw new Error('CMake packaging requires a macOS bundle, Qt kit and build configuration');
    }
    // 原地打包不会经过 buildQt，仍要生成与当前二进制匹配的采集器、解析器和符号。
    let buildDirectory = path.dirname(path.resolve(bundle));
    while (!fs.existsSync(path.join(buildDirectory, 'CMakeCache.txt'))) {
        const parent = path.dirname(buildDirectory);
        if (parent === buildDirectory) {
            throw new Error('Cannot locate the CMake build directory for RhineCrashSymbols');
        }
        buildDirectory = parent;
    }
    run('cmake', ['--build', buildDirectory, '--target', 'RhineCrashSymbols']);
    console.log(deployApp(qt, config, buildDirectory, path.resolve(bundle)));
} else {
    const { qt, config } = buildQt();
    console.log(deployApp(qt, config, 'output/qt-build'));
}
