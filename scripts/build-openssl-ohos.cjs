'use strict';

// 构建 Qt for HarmonyOS kit 所需的静态 OpenSSL。
//
// OpenSSL 用固定版本的发布包而不是子模块；源码和产物都只落在 output/ 下。
// 配置走 OpenSSL 的 linux-generic64 + OHOS LLVM 交叉编译器：Qt OHOS 的
// 平台配置不依赖 Linux 系统头，静态库也不带 SONAME，打包时只把结果链接进
// QtNetwork/QtCore，不在 HAP 里多放一份 .so。
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '..');
process.chdir(root);

const version = '3.5.9';
const archive = path.join(root, 'output', 'dependencies', `openssl-${version}.tar.gz`);
const sourceRoot = path.join(root, 'output', 'dependencies', 'openssl-ohos-src');
const source = path.join(sourceRoot, `openssl-${version}`);
const archArg =
    process.argv.find((arg) => arg.startsWith('--arch='))?.slice('--arch='.length) ||
    process.argv[2] ||
    'arm64';
const arch = { arm64: 'arm64-v8a', 'arm64-v8a': 'arm64-v8a', x64: 'x86_64', x86_64: 'x86_64' }[archArg];
if (!arch) {
    throw new Error(`Unsupported OpenSSL OHOS arch: ${archArg}`);
}

const harmonyRoot =
    process.env.RHINE_HARMONY_ROOT || path.join(process.env.HOME || '', 'harmonyos', 'command-line-tools');
const sdkHome = process.env.HOS_SDK_HOME || path.join(harmonyRoot, 'sdk');
const sdkNative = path.join(sdkHome, 'default', 'openharmony', 'native');
const llvmBin = path.join(sdkNative, 'llvm', 'bin');
const toolchain = {
    'arm64-v8a': {
        cc: path.join(llvmBin, 'aarch64-unknown-linux-ohos-clang'),
        cxx: path.join(llvmBin, 'aarch64-unknown-linux-ohos-clang++'),
    },
    x86_64: {
        cc: path.join(llvmBin, 'x86_64-unknown-linux-ohos-clang'),
        cxx: path.join(llvmBin, 'x86_64-unknown-linux-ohos-clang++'),
    },
}[arch];
const prefix = path.join(root, 'output', 'dependencies', `openssl-ohos-${arch}`);
const installMarker = path.join(prefix, '.installed-version');
const ar = path.join(llvmBin, 'llvm-ar');
const ranlib = path.join(llvmBin, 'llvm-ranlib');

function run(command, args, options = {}) {
    console.log(`\n$ ${[command, ...args].join(' ')}`);
    const result = spawnSync(command, args, { stdio: 'inherit', cwd: options.cwd || root, ...options });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(`${command} exited with ${result.status}`);
    }
}

function requireFile(file, hint) {
    if (!fs.existsSync(file)) {
        throw new Error(`${hint}: ${file}`);
    }
}

function sha256(file) {
    return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function ensureSource() {
    const marker = path.join(source, '.extracted');
    if (fs.existsSync(marker)) {
        return;
    }
    fs.mkdirSync(path.dirname(archive), { recursive: true });
    if (!fs.existsSync(archive)) {
        run('curl', [
            '-L',
            '--fail',
            '--retry',
            '3',
            `https://github.com/openssl/openssl/releases/download/openssl-${version}/openssl-${version}.tar.gz`,
            '-o',
            archive,
        ]);
    }
    // 发布包没有额外锁文件；哈希来自 vendor/openssl/source.json 的同一版本。
    const sourceInfo = path.join(root, 'vendor', 'openssl', 'source.json');
    if (fs.existsSync(sourceInfo)) {
        const expected = JSON.parse(fs.readFileSync(sourceInfo, 'utf8')).sha256;
        if (expected && sha256(archive) !== expected) {
            throw new Error(`OpenSSL archive checksum mismatch: expected ${expected}`);
        }
    }
    fs.rmSync(source, { recursive: true, force: true });
    fs.mkdirSync(sourceRoot, { recursive: true });
    run('tar', ['-xzf', archive, '-C', sourceRoot]);
    fs.writeFileSync(marker, `${version}\n`);
}

function configuredForArch() {
    const config = path.join(source, 'configdata.pm');
    if (!fs.existsSync(config)) {
        return false;
    }
    const text = fs.readFileSync(config, 'utf8');
    return text.includes(toolchain.cc) && text.includes(`--prefix=${prefix}`);
}

function main() {
    for (const file of [toolchain.cc, toolchain.cxx, ar, ranlib]) {
        requireFile(file, 'OHOS LLVM toolchain missing');
    }
    ensureSource();
    const libraries = ['libcrypto.a', 'libssl.a'].map((library) => path.join(prefix, 'lib', library));
    if (
        fs.existsSync(installMarker) &&
        fs.readFileSync(installMarker, 'utf8').trim() === version &&
        libraries.every((library) => fs.existsSync(library))
    ) {
        console.log(`OHOS OpenSSL ${arch} ready: ${prefix}`);
        return;
    }
    if (!configuredForArch()) {
        // OpenSSL 的 Makefile 自身会把多个小静态库合并进 libcrypto.a；并行进入
        // 顶层时可能先读到尚未生成的 provider .a。必须先 clean 配置，再按
        // build_libs 的依赖顺序完整构建，不能把并行 make 的偶发失败当成功。
        if (fs.existsSync(path.join(source, 'Makefile'))) {
            run('make', ['clean'], { cwd: source });
        }
        for (const generated of ['Makefile', 'Makefile.in', 'configdata.pm', 'builddata.pm']) {
            fs.rmSync(path.join(source, generated), { force: true });
        }
        run(
            'perl',
            [
                'Configure',
                'linux-generic64',
                'no-shared',
                'no-tests',
                'no-docs',
                'no-asm',
                `CC=${toolchain.cc}`,
                `CXX=${toolchain.cxx}`,
                `AR=${ar}`,
                `RANLIB=${ranlib}`,
                `--prefix=${prefix}`,
                `--openssldir=${prefix}/ssl`,
            ],
            { cwd: source },
        );
    }
    run('make', ['-j8', 'build_libs'], { cwd: source });
    run('make', ['install_sw'], { cwd: source });
    for (const library of libraries) {
        requireFile(library, 'OHOS OpenSSL static library missing');
    }
    fs.writeFileSync(installMarker, `${version}\n`);
    console.log(`OHOS OpenSSL ${arch} ready: ${prefix}`);
}

main();
