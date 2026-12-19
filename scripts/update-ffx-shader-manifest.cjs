#!/usr/bin/env node
'use strict';

// 刷新 generated/ffx_shaders/vk/SHA256SUMS。
//
// FidelityFX 的 Vulkan 置换头（364 个约 25MB）入库，以便没有 dxc/glslang 的环境
// 也能直接配置；但副本只对应 .gitmodules 里钉住的 FidelityFX-SDK 提交。CMake 配置期
// 用同一份清单核对，SDK pin 变了就会出现明确警告，而不是静默用旧副本。
//
// 用法：
//   node scripts/update-ffx-shader-manifest.cjs
//   node scripts/update-ffx-shader-manifest.cjs --check   # 只比对，不写文件（CI 用）

const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const shaderDir = path.join(root, 'generated/ffx_shaders/vk');
const manifest = path.join(shaderDir, 'SHA256SUMS');
const gitmodules = path.join(root, '.gitmodules');

function readSdkPin() {
    const text = fs.readFileSync(gitmodules, 'utf8');
    const block = /\[submodule "FidelityFX-SDK"\]([\s\S]*?)(?=\n\[|$)/.exec(text);
    const pin = block && /pinned-commit\s*=\s*([0-9a-f]{40})/.exec(block[1]);
    if (!pin) {
        throw new Error('无法从 .gitmodules 读取 FidelityFX-SDK 的 pinned-commit');
    }
    return pin[1];
}

function shaderFiles() {
    return fs
        .readdirSync(shaderDir)
        .filter((name) => name.endsWith('.h'))
        .sort();
}

function sha256(file) {
    return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function render() {
    const pin = readSdkPin();
    const lines = [
        `# FidelityFX-SDK pin ${pin}`,
        '# 由 cmake/FidelityFX.cmake 在配置期核对；SDK pin 变化后需重新生成 shader 头并刷新本清单。',
        '# 刷新：node scripts/update-ffx-shader-manifest.cjs',
    ];
    for (const name of shaderFiles()) {
        const relative = path.posix.join('generated/ffx_shaders/vk', name);
        lines.push(`${sha256(path.join(shaderDir, name))}  ${relative}`);
    }
    return lines.join('\n') + '\n';
}

function main() {
    const check = process.argv.includes('--check');
    const next = render();
    if (check) {
        const current = fs.existsSync(manifest) ? fs.readFileSync(manifest, 'utf8') : '';
        if (current !== next) {
            console.error(
                'generated/ffx_shaders/vk/SHA256SUMS 与仓库里的头文件不一致；' +
                    '运行 node scripts/update-ffx-shader-manifest.cjs 刷新。',
            );
            process.exit(1);
        }
        console.log('FidelityFX shader manifest: up to date');
        return;
    }
    fs.writeFileSync(manifest, next);
    const count = shaderFiles().length;
    console.log(`FidelityFX shader manifest: ${count} headers -> ${path.relative(root, manifest)}`);
}

main();
