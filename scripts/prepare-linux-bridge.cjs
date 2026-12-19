'use strict';

// 把 MusicBridge 的桌面运行时暂存到 Flutter Linux 构建目录。
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '..');
process.chdir(root);
const target = path.resolve(process.argv[2] || 'output/linux-bridge');
const source = path.resolve('MusicBridge');
const bundleRoot = path.resolve('output/linux-bridge-bundle');

function run(command, args) {
    const result = spawnSync(command, args, { stdio: 'inherit' });
    if (result.error) {
        throw result.error;
    }
    if (result.status !== 0) {
        throw new Error(`${command} exited with ${result.status}`);
    }
}

function ensureDependencies() {
    if (!fs.existsSync(path.join(source, 'node_modules'))) {
        run('npm', [
            'ci',
            '--prefix',
            'MusicBridge',
            '--omit=dev',
            '--ignore-scripts',
            '--no-audit',
            '--no-fund',
        ]);
    }
}

function assertStandaloneNode(binary) {
    const result = spawnSync('ldd', [binary], { encoding: 'utf8' });
    if (result.status !== 0) {
        throw new Error('RHINE_NODE_BINARY must be a runnable standalone Node distribution');
    }
    const exposed = result.stdout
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
        throw new Error(
            `RHINE_NODE_BINARY must be a standalone Node distribution: ${exposed.join(', ')}`,
        );
    }
}

function copyOptionalNode(bridge) {
    const candidates = [process.env.RHINE_NODE_BINARY, path.resolve('output/resources/MusicBridge/node')]
        .map((value) => (value ? path.resolve(value) : ''))
        .filter((value) => value && fs.existsSync(value));
    const binary = candidates[0];
    if (!binary) {
        console.warn('Linux bridge: no standalone Node staged; runtime will use node from PATH.');
        return;
    }
    if (binary === path.resolve(process.env.RHINE_NODE_BINARY || '')) {
        assertStandaloneNode(binary);
    }
    const destination = path.join(bridge, 'node');
    fs.copyFileSync(binary, destination);
    fs.chmodSync(destination, 0o755);
}

ensureDependencies();
fs.rmSync(bundleRoot, { recursive: true, force: true });
run(process.execPath, ['scripts/bundle-bridge.cjs', source, bundleRoot]);
const bridge = path.join(bundleRoot, 'MusicBridge');
for (const name of [
    'ios-runtime.cjs',
    'ios-system-trust.cjs',
    'ios-web-apis.cjs',
    'android-web-apis.cjs',
    'package.json',
    'package-lock.json',
    'LyricsKit-LICENSE',
]) {
    fs.copyFileSync(path.join(source, name), path.join(bridge, name));
}
copyOptionalNode(bridge);

fs.rmSync(target, { recursive: true, force: true });
fs.mkdirSync(target, { recursive: true });
fs.cpSync(bundleRoot, target, { recursive: true });
fs.rmSync(bundleRoot, { recursive: true, force: true });
console.log(`Linux bridge staged: ${path.relative(root, target)}`);
