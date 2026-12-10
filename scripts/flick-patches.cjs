// Flick（third_party/Flick 子模块）补丁的应用与还原。
//
// Flick 是上游子模块（.gitmodules 钉住 gitlink），Rhine 对它的定制一律走补丁：
// 改动以 `git -C third_party/Flick diff > patches/flick/NNNN-*.patch` 固化在
// 主仓库里，子模块源码保持上游原样。构建入口（scripts/build-flutter-android.cjs）
// 在 Gradle/cargokit 编译 rust_builder 之前应用补丁，编译产物进 APK 之后源码
// 状态就无关了；构建结束（成功或失败）必须在 finally 里还原——子模块不允许
// 保持 dirty，dirty 的 submodule = bug（与 scripts/qt-android-patches.cjs 同一铁律）。
//
// 应用幂等语义：
//   * 补丁可干净应用          → 应用；
//   * 已经应用过（反向可应用）→ 跳过；
//   * 都不行                  → 报错退出，绝不半套应用或静默跳过。
//   * 子模块未初始化          → 跳过（初始化由文档/CI 的 submodule update 负责，
//     后续 Flutter 构建会因缺 rust_builder 自行失败并给出明确原因）。
//
// 还原用 git checkout 而不是 `git apply --reverse`：还原语义交给 git，补丁
// 文件随后怎么改锚点都不会把半新半旧的文件留在树上；还原后按补丁清单复查
// git status，确保这些文件干净。文件清单从补丁本身的 diff 头解析，新增补丁
// 不需要改这里的代码。
//
// 基线：所有补丁基于 gitlink cb2b505e75e45194a501892e058cc025b2cc8b28 生成。
// 升级 Flick 时先 `git apply --reverse` 卸掉补丁再升，然后重新固化。
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const patchDir = (root) => path.join(root, 'patches', 'flick');
const submoduleDir = (root) => path.join(root, 'third_party', 'Flick');

function git(submodule, args, options = {}) {
    return spawnSync('git', ['-C', submodule, ...args], {
        encoding: 'utf8',
        maxBuffer: 8 << 20,
        ...options,
    });
}

/** 从 patches/flick/*.patch 的 diff 头解析补丁触及的文件清单（a/ 与 b/ 两侧去重）。 */
function patchedFiles(root) {
    const directory = patchDir(root);
    if (!fs.existsSync(directory)) {
        return [];
    }
    const files = new Set();
    for (const patch of fs
        .readdirSync(directory)
        .filter((file) => file.endsWith('.patch'))
        .sort()) {
        const text = fs.readFileSync(path.join(directory, patch), 'utf8');
        for (const match of text.matchAll(/^diff --git a\/(.+?) b\/(.+)$/gm)) {
            files.add(match[1]);
            files.add(match[2]);
        }
    }
    return [...files];
}

/**
 * 把 patches/flick/ 下的补丁应用到 third_party/Flick 工作树。
 * 返回新应用的补丁文件名列表（全部已生效则为空）；
 * 锚点失配（既不能应用也不能反向应用）直接抛错，绝不静默略过。
 */
function applyFlickPatches(root = path.resolve(__dirname, '..')) {
    const submodule = submoduleDir(root);
    if (!fs.existsSync(path.join(submodule, '.git'))) {
        console.log('跳过 Flick 补丁：third_party/Flick 未初始化。');
        return [];
    }
    const patches = fs
        .readdirSync(patchDir(root))
        .filter((file) => file.endsWith('.patch'))
        .sort();
    if (patches.length === 0) {
        console.log('没有 Flick 补丁，跳过。');
        return [];
    }

    const applied = [];
    for (const patch of patches) {
        const file = path.join(patchDir(root), patch);
        const check = git(submodule, ['apply', '--check', file]);
        if (check.status === 0) {
            const result = git(submodule, ['apply', file]);
            if (result.status !== 0) {
                throw new Error(`应用补丁 ${patch} 失败：\n${result.stderr}`);
            }
            console.log(`已应用 Flick 补丁：${patch}`);
            applied.push(patch);
            continue;
        }
        const reverseCheck = git(submodule, ['apply', '--reverse', '--check', file]);
        if (reverseCheck.status === 0) {
            console.log(`Flick 补丁已生效，跳过：${patch}`);
            continue;
        }
        const head = git(submodule, ['rev-parse', '--short', 'HEAD']).stdout?.trim() || '(未知)';
        throw new Error(
            `补丁 ${patch} 既不能应用也不能反向应用——third_party/Flick 工作树状态` +
                `（HEAD ${head}）与补丁基线不符。\n` +
                '  * 若子模块被手动改过：先还原（git -C third_party/Flick checkout -- rust/src）；\n' +
                '  * 若升级了 Flick：按脚本头注释重新固化补丁。',
        );
    }
    console.log(`Flick 补丁处理完成：新应用 ${applied.length}，已生效 ${patches.length - applied.length}。`);
    return applied;
}

/**
 * 把补丁触及的文件从 git 还原，third_party/Flick 工作树恢复干净。
 *
 * 子模块**不允许保持 dirty**：补丁只对 Gradle 里的 cargokit 编译有意义（按
 * 源码内容编 Rust，产物进 APK 之后源码状态就无关了），构建结束（成功或失败）
 * 都必须还原，否则 `git status` 永远挂着 -dirty，升级 Flick 时也无法干净地
 * 重新固化补丁。用 git checkout 而不是反向文本替换：还原语义交给 git，锚点
 * 再变也不会把半新半旧的文件留在树上。树上这些文件本就没有改动时同样无害。
 */
function restoreFlickPatches(root = path.resolve(__dirname, '..')) {
    const submodule = submoduleDir(root);
    if (!fs.existsSync(path.join(submodule, '.git'))) {
        return [];
    }
    const files = patchedFiles(root);
    if (files.length === 0) {
        return [];
    }
    const result = git(submodule, ['checkout', '--', ...files]);
    if (result.status !== 0) {
        throw new Error(
            `git checkout 还原 Flick 补丁文件失败：${(result.stderr || result.stdout || '').trim()}`,
        );
    }
    const dirty = git(submodule, ['status', '--porcelain', '--', ...files]);
    if ((dirty.stdout || '').trim().length > 0) {
        throw new Error(`Flick 补丁文件还原后仍有改动：\n${dirty.stdout}`);
    }
    return files;
}

module.exports = { applyFlickPatches, restoreFlickPatches };

if (require.main === module) {
    // 独立运行仅做演练：应用后立即还原，真正的"应用 → Gradle → 还原"由
    // build-flutter-android.cjs 的 try/finally 管理。
    const applied = applyFlickPatches();
    const reverted = restoreFlickPatches();
    console.log(
        `flick patches: applied ${applied.length} patch(es), reverted ${reverted.length} file(s)`,
    );
}
