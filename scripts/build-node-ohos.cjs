'use strict';

// 下载并校验固定版本的 OpenHarmony shared libnode（Electerm ohos-node-shared 24.2.0）。
// 产物只缓存到 output/dependencies/node-ohos/<arch>/lib/libnode.so，不入库。
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const crypto = require('node:crypto');

const root = path.resolve(__dirname, '..');
process.chdir(root);
const release = {
    version: 'ohos-node-shared-v24.2.0',
    files: {
        x86_64: {
            name: 'libnode-x64.so',
            sha256: 'd001ec8b34db459d45ce5f1b8952b49fc55ac0b5e0a5d2b77193f6a1a3608990',
        },
        'arm64-v8a': {
            name: 'libnode-arm64.so',
            sha256: '3019bf5f9a279d98a87606fc13c53b0e797b6a50cf174f8a1243d880c71151a1',
        },
    },
};

function download(url, output) {
    const result = spawnSync(
        'curl',
        ['-L', '--fail', '--retry', '3', '--max-time', '300', url, '-o', output],
        {
            stdio: 'inherit',
        },
    );
    if (result.status !== 0) {
        throw new Error(`download failed: ${url}`);
    }
}

function sha256(file) {
    return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function ensure(arch) {
    const spec = release.files[arch];
    if (!spec) {
        throw new Error(`Unsupported OHOS Node arch: ${arch}`);
    }
    const destination = path.join(root, 'output', 'dependencies', 'node-ohos', arch, 'lib', 'libnode.so');
    fs.mkdirSync(path.dirname(destination), { recursive: true });
    if (fs.existsSync(destination) && sha256(destination) === spec.sha256) {
        console.log(`OHOS libnode ready: ${destination}`);
        return destination;
    }
    const mirror = process.env.RHINE_OHOS_NODE_MIRROR || 'https://gh-proxy.org/';
    const direct = `https://github.com/electerm/ohos-node-shared/releases/download/${release.version}/${spec.name}`;
    const url = `${mirror}${direct}`;
    const temporary = `${destination}.part`;
    download(url, temporary);
    const actual = sha256(temporary);
    if (actual !== spec.sha256) {
        fs.rmSync(temporary, { force: true });
        throw new Error(`OHOS libnode checksum mismatch: expected ${spec.sha256}, got ${actual}`);
    }
    fs.renameSync(temporary, destination);
    console.log(`OHOS libnode downloaded and verified: ${destination}`);
    return destination;
}

const requested = process.argv[2] || 'x86_64';
const arches =
    requested === 'all' ? ['x86_64', 'arm64-v8a'] : [requested === 'arm64' ? 'arm64-v8a' : requested];
for (const arch of arches) {
    ensure(arch);
}
