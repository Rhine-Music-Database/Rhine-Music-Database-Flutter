// Flutter Linux 桌面（x86_64）的唯一构建入口：CI 与本地共用这一条链路。
//
// 与 scripts/build-flutter-android.cjs 同一结构：先把资源、桥接与 Qt staging
// 准备好，再交给 flutter build linux，最后校验 bundle 是否真的可运行。
// 直接跑裸 `flutter build linux` 会跳过资源导出、Flick 补丁与 Qt FullMode
// 暂存，出包后驻派模式找不到 bin/rhine-fullmode，行动模式还可能因 Flick
// 补丁未应用在播放时崩溃。
//
// 用法：
//   npm run build:flutter:linux                    # release
//   npm run build:flutter:linux -- --debug        # debug
//   npm run build:flutter:linux -- --no-pub       # 跳过 pub get（沿用 pubspec.lock 结果）
//   npm run build:flutter:linux -- --verbose      # flutter build 的 --verbose（本地默认开）
//   npm run build:flutter:linux -- --silent       # 关掉本地默认的 verbose
//   npm run build:flutter:linux -- --flutter-only
//                                                 # 只重打 Dart 层：复用现有 Qt staging，
//                                                 # 不导出资源、不编译 Qt native。
//   npm run build:flutter:linux -- --skip-qt      # 不产出 Qt FullMode（仅供诊断）
//
// 环境前提（脚本逐项检查并给出缺什么）：
//   * Flutter SDK（PATH / FLUTTER_ROOT / $HOME/flutter）
//   * clang、CMake、Ninja、pkg-config 与 GTK 3 / GStreamer 1.x 开发包
//   * Rust 工具链（Flick 由 cargokit 现场编译）
//   * Qt 6 桌面 kit（RHINE_QT_ROOT / QT_ROOT，缺省 /usr），用于编 Qt FullMode
//   * Node 与 npm（插件桥运行时）
//
// 输出：build/linux/<arch>/<debug|release>/bundle/
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { applyFlickPatches, restoreFlickPatches } = require('./flick-patches.cjs');
const { buildQtDesktop, stageQtDesktop } = require('./linux-qt-runtime.cjs');

const root = path.resolve(__dirname, '..');
process.chdir(root);

const args = new Set(process.argv.slice(2));
const debug = args.has('--debug');
const flutterOnly = args.has('--flutter-only');
const skipQt = args.has('--skip-qt') && !flutterOnly;
const noPub = args.has('--no-pub') || process.env.RHINE_FLUTTER_NO_PUB === '1';
const mode = debug ? 'debug' : 'release';
// 本地默认开 verbose，CI 默认关：GITHUB_ACTIONS 的日志会被截断、上传也慢。
const verbose = args.has('--silent')
    ? false
    : args.has('--verbose') || process.env.RHINE_FLUTTER_VERBOSE === '1' || !process.env.GITHUB_ACTIONS;

function executable(name) {
    const finder = process.platform === 'win32' ? 'where' : 'which';
    const result = spawnSync(finder, [name], { encoding: 'utf8' });
    return result.status === 0 ? (result.stdout || '').split(/\r?\n/).find(Boolean)?.trim() || '' : '';
}

function resolveFlutter() {
    if (process.env.FLUTTER_ROOT) {
        const rooted = path.join(process.env.FLUTTER_ROOT, 'bin/flutter');
        if (fs.existsSync(rooted)) {
            return rooted;
        }
    }
    const onPath = executable('flutter');
    if (onPath) {
        return onPath;
    }
    for (const candidate of [
        path.join(os.homedir(), 'flutter/bin/flutter'),
        path.join(os.homedir(), 'development/flutter/bin/flutter'),
        '/opt/flutter/bin/flutter',
        '/usr/local/flutter/bin/flutter',
    ]) {
        if (fs.existsSync(candidate)) {
            return candidate;
        }
    }
    throw new Error('找不到 flutter；请把 Flutter SDK 的 bin 加入 PATH，或设置 FLUTTER_ROOT。');
}

/**
 * 与 scripts/build.cjs 的桌面分支保持一致：显式用系统 node 跑资源准备。
 * 不给 RHINE_NODE_BINARY 时 build.cjs 会要求官方独立 Node；Linux Flutter bundle
 * 允许运行时使用 PATH 里的 node（scripts/prepare-linux-bridge.cjs 只告警），
 * 所以这里只做资源准备，不复制 Node 可执行文件。
 */
function prepareResources() {
    const environment = {
        ...process.env,
        // build.cjs 用 --resources-only 表示“不打包 Node”；它自己不需要 runtime 二进制。
        RHINE_ANDROID_BUILD: process.env.RHINE_ANDROID_BUILD || '0',
    };
    run(process.execPath, ['scripts/build.cjs', '--resources-only'], { env: environment });
}

function run(command, commandArgs, options = {}) {
    console.log(`\n$ ${[command, ...commandArgs].join(' ')}`);
    const result = spawnSync(command, commandArgs, { stdio: 'inherit', ...options });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(`${command} exited with ${result.status}`);
    }
}

function assertFile(file, message) {
    if (!fs.existsSync(file)) {
        throw new Error(`${message}\n  缺少：${file}`);
    }
}

function requireFile(file, label) {
    assertFile(file, `Linux bundle 不完整：缺少${label}`);
}

/**
 * Flutter 的 install 步骤会整体清空 bundle（linux/CMakeLists.txt 的
 * file(REMOVE_RECURSE)），上次暂存的 Qt FullMode 也会被一起删掉。
 * --flutter-only 要先把 bin/、resources/、plugins/、qml/ 与 Qt 运行库
 * 挪到临时目录，Flutter 完成后原样搬回。
 */
function isQtRuntimeLibrary(name) {
    return /^lib(?:Qt6|icu|node|ffmpeg|av|sw)/.test(name) || name.startsWith('librust_lib_flick_player');
}

function preserveQtStaging(bundle) {
    const keep = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-linux-qt-stage-'));
    const entries = ['bin', 'resources', 'plugins', 'qml', 'share'];
    for (const entry of entries) {
        const source = path.join(bundle, entry);
        if (fs.existsSync(source)) {
            fs.cpSync(source, path.join(keep, entry), { recursive: true });
        }
    }
    const libraries = path.join(bundle, 'lib');
    if (fs.existsSync(libraries)) {
        fs.mkdirSync(path.join(keep, 'lib'), { recursive: true });
        for (const name of fs.readdirSync(libraries)) {
            if (isQtRuntimeLibrary(name)) {
                fs.copyFileSync(path.join(libraries, name), path.join(keep, 'lib', name));
            }
        }
    }
    return keep;
}

function restoreQtStaging(bundle, keep) {
    for (const entry of ['bin', 'resources', 'plugins', 'qml', 'share']) {
        const source = path.join(keep, entry);
        if (!fs.existsSync(source)) {
            continue;
        }
        fs.rmSync(path.join(bundle, entry), { recursive: true, force: true });
        fs.cpSync(source, path.join(bundle, entry), { recursive: true });
    }
    const libraries = path.join(bundle, 'lib');
    fs.mkdirSync(libraries, { recursive: true });
    const preserved = path.join(keep, 'lib');
    if (fs.existsSync(preserved)) {
        for (const name of fs.readdirSync(preserved)) {
            fs.copyFileSync(path.join(preserved, name), path.join(libraries, name));
        }
    }
}

/** 与 scripts/linux-qt-runtime.cjs 的产物布局一致：<bundle>/bin/RhineMusicDatabase。 */
function findBundle() {
    const linuxBuild = path.resolve('build/linux');
    const preferred = path.join(linuxBuild, process.arch === 'arm64' ? 'arm64' : 'x64', mode, 'bundle');
    if (fs.existsSync(path.join(preferred, 'rhine_music_database'))) {
        return preferred;
    }
    if (!fs.existsSync(linuxBuild)) {
        return '';
    }
    for (const arch of fs.readdirSync(linuxBuild)) {
        const candidate = path.join(linuxBuild, arch, mode, 'bundle');
        if (fs.existsSync(path.join(candidate, 'rhine_music_database'))) {
            return candidate;
        }
    }
    return '';
}

const flutter = resolveFlutter();
const ninja = executable('ninja');
const cmake = executable('cmake');
const clang = executable('clang');
const pkgConfig = executable('pkg-config');
const cargo = executable('cargo');
const node = executable('node');
const qtRoot = process.env.RHINE_QT_ROOT || process.env.QT_ROOT || '/usr';

let modeLabel = '完整';
if (flutterOnly) {
    modeLabel = 'Flutter-only（复用 Qt staging）';
} else if (skipQt) {
    modeLabel = '仅 Flutter（跳过 Qt）';
}

console.log('Flutter Linux 构建（CI 与本地同一链路）');
console.log(`  build type : ${debug ? 'Debug' : 'Release'}`);
console.log(`  Flutter    : ${flutter}`);
console.log(`  Qt kit     : ${qtRoot}`);
console.log(`  mode       : ${modeLabel}`);

if (!skipQt) {
    assertFile(
        path.join(qtRoot, 'lib/cmake/Qt6/Qt6Config.cmake'),
        `Qt 6 桌面 kit 不可用（${qtRoot}）。安装 qt6-base/qt6-declarative/qt6-multimedia，或设置 RHINE_QT_ROOT。`,
    );
}
['clang', 'cmake', 'ninja', 'pkg-config'].forEach((name) => {
    const found = { clang, cmake, ninja, 'pkg-config': pkgConfig }[name];
    if (!found) {
        throw new Error(`找不到 ${name}；安装 Flutter Linux 桌面工具链后重试。`);
    }
});
// GTK/GStreamer 的 pkg-config 名称是 linux/CMakeLists.txt 的硬依赖；在这里先
// 给出可复制的安装提示，比等 CMake 在 configure 阶段报错更快。
const pkgProbe = spawnSync(
    pkgConfig,
    ['--exists', 'gtk+-3.0', 'gstreamer-1.0', 'gstreamer-app-1.0', 'gstreamer-video-1.0'],
    { encoding: 'utf8' },
);
if (pkgProbe.status !== 0) {
    throw new Error(
        '缺少 GTK 3 或 GStreamer 1.x 开发包（pkg-config: gtk+-3.0 gstreamer-1.0 gstreamer-app-1.0 gstreamer-video-1.0）。',
    );
}
if (!cargo) {
    throw new Error('找不到 Rust 工具链（cargo）；Flick 由 cargokit 现场编译。');
}
if (!node) {
    throw new Error('找不到 node；MusicBridge 运行时需要 Node 或随包的独立 Node。');
}
if (flutterOnly) {
    // staging 是上一次完整构建的 Qt 输入；只换 Dart 层时必须确认它在。
    for (const file of [
        path.join(
            'build/linux',
            process.arch === 'arm64' ? 'arm64' : 'x64',
            mode,
            'bundle/bin/RhineMusicDatabase',
        ),
        path.join(
            'build/linux',
            process.arch === 'arm64' ? 'arm64' : 'x64',
            mode,
            'bundle/bin/RhinePlaybackService',
        ),
        path.join(
            'build/linux',
            process.arch === 'arm64' ? 'arm64' : 'x64',
            mode,
            'bundle/resources/slots.json',
        ),
    ]) {
        assertFile(
            path.resolve(file),
            '--flutter-only 需要已有完整 Qt staging；改过 Qt 时先做一次完整构建。',
        );
    }
}

// cargokit 在 Flutter 构建期间编译 rust_builder，补丁只存在于构建期；
// 结束（成功或失败）都要还原，避免 Flick 子模块保持 dirty。
try {
    applyFlickPatches(root);

    if (!flutterOnly && !skipQt) {
        // 1) 资源导出与 MusicBridge 暂存。Flutter 的 pubspec 资产只覆盖部分
        //    运行时文件；Qt FullMode 还要 output/resources 里的场景与字形。
        prepareResources();

        // 2) Qt FullMode native。staging 需要 Flutter bundle 已经在磁盘上，
        //    所以先跑 Flutter，再补 Qt；顺序与 Android 相反是产物结构决定的。
    }

    // --flutter-only：先保住上次暂存的 Qt 产物，Flutter install 会清空 bundle。
    let preservedQt = '';
    if (flutterOnly) {
        const existing = findBundle();
        if (existing) {
            preservedQt = preserveQtStaging(existing);
        }
    }

    // 3) Flutter 出包。入口必须是 lib/main.dart（Linux 的 FullMode 由 GTK runner
    //    的 MethodChannel 拉起 bin/rhine-fullmode），不能用 Android 的双入口文件。
    //    跟随 npm 包装的私有 .pub-cache 时也把 HOME 钉住，避免 dart 工具写系统缓存。
    const environment = { ...process.env };
    if (process.env.RHINE_FLUTTER_HOME) {
        environment.HOME = process.env.RHINE_FLUTTER_HOME;
    }
    run(
        flutter,
        [
            'build',
            'linux',
            debug ? '--debug' : '--release',
            ...(noPub ? ['--no-pub'] : []),
            ...(verbose ? ['--verbose'] : []),
        ],
        { env: environment },
    );

    const bundle = findBundle();
    if (!bundle) {
        if (preservedQt) {
            fs.rmSync(preservedQt, { recursive: true, force: true });
        }
        throw new Error(`Flutter 构建结束但没有找到 Linux ${mode} bundle。`);
    }
    if (preservedQt) {
        restoreQtStaging(bundle, preservedQt);
        fs.rmSync(preservedQt, { recursive: true, force: true });
    }
    requireFile(path.join(bundle, 'rhine_music_database'), '应用可执行文件');
    requireFile(path.join(bundle, 'lib/libflutter_linux_gtk.so'), 'Flutter Linux 引擎');
    requireFile(path.join(bundle, 'lib/librust_lib_flick_player.so'), 'Flick Rust 音频库');
    requireFile(
        path.join(bundle, 'data/music_bridge/MusicBridge/ios-runtime.cjs'),
        'MusicBridge ios-runtime.cjs',
    );
    requireFile(path.join(bundle, 'data/music_bridge/MusicBridge/worker.cjs'), 'MusicBridge worker.cjs');

    if (!skipQt) {
        // 4) 编 Qt FullMode 并暂存进同一个 bundle。--flutter-only 复用上一次的
        //    staging：bin/ 与 resources/ 不重写，只由下面的产物校验确认完整。
        if (!flutterOnly) {
            const qt = buildQtDesktop({ root, mode, qtRoot });
            stageQtDesktop({ root, bundle, ...qt });
        }
        requireFile(path.join(bundle, 'bin/RhineMusicDatabase'), 'Qt FullMode 可执行文件');
        requireFile(path.join(bundle, 'bin/rhine-fullmode'), 'Qt FullMode 启动入口');
        requireFile(path.join(bundle, 'bin/RhinePlaybackService'), 'Qt 播放服务可执行文件');
        requireFile(path.join(bundle, 'resources/slots.json'), 'Qt 场景资源');
        requireFile(path.join(bundle, 'resources/MusicBridge/worker.cjs'), 'Qt MusicBridge worker.cjs');
        requireFile(path.join(bundle, 'plugins/platforms/libqxcb.so'), 'Qt X11 平台插件');
        requireFile(path.join(bundle, 'bin/qt.conf'), 'Qt 运行路径配置');
    }

    console.log(`\nLinux bundle: ${bundle}`);
} finally {
    const reverted = restoreFlickPatches(root);
    if (reverted.length > 0) {
        console.log(`Flick patches reverted: ${reverted.join(', ')}`);
    }
}
