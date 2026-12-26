'use strict';

// 从 third_party/qt/* 的固定提交构建 Qt for HarmonyOS kit。
//
// 这一步只在搭环境或升级 Qt 时跑一次；出 HAP 仍走 scripts/build-flutter-ohos.cjs。
// Qt 6.12 的 OHOS 组件没有可直接下载的 x64/arm64 包，源码必须用 OHOS SDK 的 LLVM
// 工具链交叉构建。OpenSSL 静态库是 QtNetwork TLS 的链接依赖，先由独立脚本生成。
//
// 顺序：OpenSSL → qtbase → qtshadertools → qtdeclarative → qtsvg → qtmultimedia。
// 所有编译期源码补丁都在 finally 里还原，third_party/qt 子模块保持只读。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { applyQtOhosPatches, pendingQtOhosPatches, restoreQtOhosPatches } = require('./qt-ohos-patches.cjs');

const root = path.resolve(__dirname, '..');
process.chdir(root);

const checkOnly = process.argv.includes('--check');
const force = process.argv.includes('--force');
const jobs = process.env.RHINE_BUILD_JOBS || String(Math.max(4, Math.min(8, os.cpus().length)));
const archArg = process.argv.find((arg) => arg.startsWith('--arch='))?.slice('--arch='.length) || 'arm64';
const arch = { arm64: 'arm64-v8a', 'arm64-v8a': 'arm64-v8a', x64: 'x86_64', x86_64: 'x86_64' }[archArg];
if (!arch) {
    throw new Error(`Unsupported Qt OHOS arch: ${archArg}`);
}
const harmonyRoot =
    process.env.RHINE_HARMONY_ROOT || path.join(process.env.HOME || '', 'harmonyos', 'command-line-tools');
const sdkHome = process.env.HOS_SDK_HOME || path.join(harmonyRoot, 'sdk');
const sdkNative = path.join(sdkHome, 'default', 'openharmony', 'native');
const hostQt = process.env.RHINE_HOST_QT || '/usr';
const qtVersion = '6.12.1';
const kit = process.env.RHINE_OHOS_QT || path.join(root, 'output', 'dependencies', `qt-ohos-${arch}`);
const buildRoot = path.join(root, 'output', `qt-ohos-build-${arch}`);
const opensslPrefix = path.join(root, 'output', 'dependencies', `openssl-ohos-${arch}`);
const modules = ['qtbase', 'qtshadertools', 'qtdeclarative', 'qtsvg', 'qtmultimedia'];

function run(command, args, options = {}) {
    console.log(`\n$ ${[command, ...args].join(' ')}`);
    const result = spawnSync(command, args, { stdio: 'inherit', ...options });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(`${command} exited with ${result.status}`);
    }
}

function sourceDirectory(name) {
    return path.join(root, 'third_party', 'qt', name);
}

function modulePackageName(name) {
    if (name === 'qtbase') {
        return 'Qt6';
    }
    return `Qt6${name.replace(/^qt/, '').replace(/^./, (character) => character.toUpperCase())}`;
}

function moduleReady(name) {
    return fs.existsSync(path.join(kit, 'lib', 'cmake', modulePackageName(name)));
}

function hostQtVersion(prefix) {
    for (const file of [
        path.join(prefix, 'lib', 'cmake', 'Qt6', 'Qt6ConfigVersionImpl.cmake'),
        path.join(prefix, 'lib', 'cmake', 'Qt6HostInfo', 'Qt6HostInfoConfigVersion.cmake'),
    ]) {
        if (!fs.existsSync(file)) {
            continue;
        }
        const match = /set\(PACKAGE_VERSION\s+"([^"]+)"\)/.exec(fs.readFileSync(file, 'utf8'));
        if (match) {
            return match[1];
        }
    }
    return '';
}

function report() {
    const rows = [
        ['OS', `${os.platform()} ${os.arch()}`],
        ['OHOS SDK', sdkNative],
        ['Flutter host SDK', path.join(root, 'third_party', 'ohos', 'flutter')],
        ['Qt host', `${hostQt} (${hostQtVersion(hostQt) || 'unknown'})`],
        ['Qt kit', `${kit} (${arch})`],
        ['OpenSSL', opensslPrefix],
        [
            'Qt source',
            modules
                .map((name) => `${name}:${fs.existsSync(sourceDirectory(name)) ? 'ok' : 'missing'}`)
                .join(' '),
        ],
    ];
    for (const [label, value] of rows) {
        console.log(`  ${label}: ${value}`);
    }
}

function environment() {
    return {
        ...process.env,
        HOS_SDK_HOME: sdkHome,
        DEVECO_SDK_HOME: sdkHome,
        OHOS_SDK_HOME: path.join(sdkHome, 'default', 'openharmony'),
        OHOS_SDK_ROOT: path.join(sdkHome, 'default', 'openharmony'),
    };
}

if (checkOnly) {
    const pending = pendingQtOhosPatches(root);
    report();
    console.log(
        pending.length > 0 ? `qt-ohos patches pending: ${pending.join(', ')}` : 'qt-ohos patches: up to date',
    );
    process.exit(0);
}

for (const file of [
    path.join(hostQt, 'lib', 'cmake', 'Qt6HostInfo'),
    path.join(sdkNative, 'build', 'cmake', 'ohos.toolchain.cmake'),
    path.join(opensslPrefix, 'lib', 'libcrypto.a'),
    path.join(opensslPrefix, 'lib', 'libssl.a'),
]) {
    if (!fs.existsSync(file)) {
        throw new Error(
            `Qt OHOS configure prerequisite missing: ${file}\n` +
                '先运行 npm run build:openssl:ohos -- --arch=arm64，并确认 HOS_SDK_HOME 与宿主 Qt 可用。',
        );
    }
}
if (hostQtVersion(hostQt) !== qtVersion) {
    throw new Error(
        `Host Qt version mismatch at ${hostQt}: found ${hostQtVersion(hostQt) || 'unknown'}, require ${qtVersion}`,
    );
}
for (const name of modules) {
    if (!fs.existsSync(sourceDirectory(name))) {
        throw new Error(`Missing Qt source tree: ${sourceDirectory(name)}`);
    }
}

fs.mkdirSync(buildRoot, { recursive: true });
const env = environment();
const nodeApiCandidates = [
    process.env.RHINE_NODE_ADDON_API,
    process.env.NPM_CONFIG_PREFIX
        ? path.join(process.env.NPM_CONFIG_PREFIX, 'lib', 'node_modules', 'node-addon-api')
        : '',
    path.join(
        process.env.HOME || '',
        '.local',
        'share',
        'npm-global',
        'lib',
        'node_modules',
        'node-addon-api',
    ),
    path.join(
        process.env.HOME || '',
        '.local',
        'share',
        'npm-global',
        'lib',
        'node_modules',
        '@deepseek-ai',
        'dsh',
        'node_modules',
        'node-addon-api',
    ),
    path.join(process.env.HOME || '', '.npm', '_npx', 'ebf017b61addb8bd', 'node_modules', 'node-addon-api'),
];
const nodeApi = nodeApiCandidates.find(
    (candidate) => candidate && fs.existsSync(path.join(candidate, 'napi.h')),
);
if (!nodeApi) {
    // OHOS QPA 的 NAPI 头文件属于构建期主机工具依赖。把 npm 包固定缓存到工作区，
    // 避免脚本依赖操作者个人 npm 全局目录中的某个任意版本。
    const target = path.join(root, 'output', 'dependencies', 'node-addon-api');
    const installed = path.join(target, 'node_modules', 'node-addon-api');
    if (!fs.existsSync(path.join(installed, 'napi.h'))) {
        fs.mkdirSync(target, { recursive: true });
        run('npm', ['--prefix', target, 'install', '--no-save', 'node-addon-api@8.5.0'], { env });
    }
    nodeApiCandidates.push(installed);
}
const nodeAddonApi = nodeApiCandidates.find(
    (candidate) => candidate && fs.existsSync(path.join(candidate, 'napi.h')),
);

function buildQtBase() {
    if (moduleReady('qtbase') && !force) {
        console.log('qtbase: already installed');
        return;
    }
    const source = sourceDirectory('qtbase');
    const build = path.join(buildRoot, 'qtbase');
    fs.mkdirSync(build, { recursive: true });
    const configure = path.join(source, 'configure');
    run(
        configure,
        [
            '-prefix',
            kit,
            '-release',
            '-openssl-linked',
            '-no-icu',
            '-ohos-sdk',
            path.join(sdkHome, 'default', 'openharmony'),
            '-ohos-arch',
            arch,
            '-qt-host-path',
            hostQt,
            '-nomake',
            'examples',
            '-nomake',
            'tests',
            '--',
            `-DQT_HOST_PATH=${hostQt}`,
            `-DOPENSSL_ROOT_DIR=${opensslPrefix}`,
            '-DOPENSSL_USE_STATIC_LIBS=TRUE',
            `-DOPENSSL_INCLUDE_DIR=${path.join(opensslPrefix, 'include')}`,
            `-DOPENSSL_SSL_LIBRARY=${path.join(opensslPrefix, 'lib', 'libssl.a')}`,
            `-DOPENSSL_CRYPTO_LIBRARY=${path.join(opensslPrefix, 'lib', 'libcrypto.a')}`,
            `-DNodeAddonApi_INCLUDE_DIR=${nodeAddonApi}`,
            `-DNODE_ADDON_API_ROOT=${nodeAddonApi}`,
            '-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH',
            '-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH',
            '-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH',
            '-DQT_BUILD_TOOLS_BY_DEFAULT=ON',
        ],
        { cwd: build, env },
    );
    run('cmake', ['--build', '.', '--parallel', jobs], { cwd: build, env });
    run('cmake', ['--install', '.'], { cwd: build, env });
}

function buildModule(name) {
    if (moduleReady(name) && !force) {
        console.log(`${name}: already installed`);
        return;
    }
    const source = sourceDirectory(name);
    const build = path.join(buildRoot, name);
    fs.mkdirSync(build, { recursive: true });
    run(
        'cmake',
        [
            '-S',
            source,
            '-B',
            build,
            '-G',
            'Ninja',
            `-DCMAKE_TOOLCHAIN_FILE=${path.join(kit, 'lib', 'cmake', 'Qt6', 'qt.toolchain.cmake')}`,
            `-DOHOS_ARCH=${arch}`,
            `-DOHOS_SDK_ROOT=${path.join(sdkHome, 'default', 'openharmony')}`,
            `-DCMAKE_PREFIX_PATH=${kit}`,
            `-DQT_HOST_PATH=${hostQt}`,
            `-DCMAKE_INSTALL_PREFIX=${kit}`,
            '-DCMAKE_BUILD_TYPE=Release',
            '-DQT_BUILD_EXAMPLES=OFF',
            '-DQT_BUILD_TESTS=OFF',
        ],
        { env },
    );
    run('cmake', ['--build', build, '--parallel', jobs], { env });
    run('cmake', ['--install', build], { env });
}

try {
    const patched = applyQtOhosPatches(root);
    if (patched.length > 0) {
        console.log(`qt-ohos patches applied: ${patched.join(', ')}`);
    }
    buildQtBase();
    for (const name of modules.slice(1)) {
        buildModule(name);
    }
    for (const name of ['Qt6', 'Qt6Qml', 'Qt6ShaderTools', 'Qt6Multimedia']) {
        const directory = path.join(kit, 'lib', 'cmake', name);
        if (!fs.existsSync(directory)) {
            throw new Error(`Qt OHOS kit is incomplete: ${directory}`);
        }
    }
    console.log(`Qt for HarmonyOS kit ready: ${kit} (Qt ${qtVersion}, ${arch})`);
} finally {
    const reverted = restoreQtOhosPatches(root);
    console.log(`qt-ohos patches reverted: ${reverted.join(', ')}`);
}
