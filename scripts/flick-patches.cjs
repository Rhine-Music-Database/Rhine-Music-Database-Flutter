// Flick（third_party/Flick 子模块）补丁的应用与还原。
//
// Flick 是上游子模块（.gitmodules 钉住 gitlink），Rhine 对它的定制一律走补丁：
// 改动以 `git -C third_party/Flick diff > patches/flick/NNNN-*.patch` 固化在
// 主仓库里，子模块源码保持上游原样。Android 与 Linux 构建入口都在
// cargokit/Gradle 编译 rust_builder 之前应用补丁，编译产物生成之后源码状态
// 就无关了；构建结束（成功或失败）必须在 finally 里还原——子模块不允许
// 保持 dirty，dirty 的 submodule = bug（与 scripts/qt-android-patches.cjs 同一铁律）。
//
// 应用幂等语义：
//   * 先把补丁触及文件恢复到底层 gitlink 基线，再顺序应用整套栈；
//   * 不逐补丁猜测“已应用/未应用”，因此中断留下的前缀栈、完整栈或空栈
//     都会收敛到同一个基线；
//   * 任一补丁失败直接报错，构建入口的 finally 会把子模块恢复干净。
//   * 子模块未初始化          → 跳过（初始化由文档/CI 的 submodule update 负责，
//     后续 Flutter 构建会因缺 rust_builder 自行失败并给出明确原因）。
//
// 还原用 git checkout 而不是 `git apply --reverse`：还原语义交给 git，补丁
// 文件随后怎么改锚点都不会把半新半旧的文件留在树上；还原后按补丁清单复查
// git status，确保这些文件干净。文件清单从补丁本身的 diff 头解析，新增补丁
// 不需要改这里的代码。
//
// 基线：所有补丁基于 gitlink c6cb115fcff04cad98e45165a8b9cb27aec9bb60 生成。
// 升级 Flick 时先 `git apply --reverse` 卸掉补丁再升，然后重新固化。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const FLICK_BASELINE_COMMIT = 'c6cb115fcff04cad98e45165a8b9cb27aec9bb60';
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

function patchNames(root) {
    return fs
        .readdirSync(patchDir(root))
        .filter((file) => file.endsWith('.patch'))
        .sort();
}

function assertFlickBaseline(submodule, expectedBaseline) {
    if (!expectedBaseline) {
        return;
    }
    const head = git(submodule, ['rev-parse', 'HEAD']).stdout?.trim();
    if (head !== expectedBaseline) {
        throw new Error(
            `Flick 子模块 HEAD ${head || '(未知)'} 与补丁基线 ${expectedBaseline} 不一致；` +
                '拒绝应用或还原补丁。',
        );
    }
}

function worktreeFileState(submodule, file) {
    const fullPath = path.join(submodule, file);
    let stat;
    try {
        stat = fs.lstatSync(fullPath);
    } catch (error) {
        if (error && error.code === 'ENOENT') {
            return null;
        }
        throw error;
    }
    if (!stat.isFile()) {
        return `special:${stat.mode}`;
    }
    const hash = git(submodule, ['hash-object', '--', file]);
    if (hash.status !== 0) {
        throw new Error(`读取 Flick 工作树文件 ${file} 失败：${hash.stderr}`);
    }
    const mode = (stat.mode & 0o111) !== 0 ? '100755' : '100644';
    return `${mode}:${(hash.stdout || '').trim()}`;
}

function worktreeStates(submodule, files) {
    return Object.fromEntries(
        files.map((file) => [file, worktreeFileState(submodule, file)]),
    );
}

function indexStates(submodule, files, env) {
    const result = git(submodule, ['ls-files', '--stage', '-z', '--', ...files], {
        env,
    });
    if (result.status !== 0) {
        throw new Error(`读取 Flick 临时索引失败：${result.stderr}`);
    }
    const states = Object.fromEntries(files.map((file) => [file, null]));
    for (const record of (result.stdout || '').split('\0')) {
        if (!record) {
            continue;
        }
        const tab = record.indexOf('\t');
        if (tab < 0) {
            continue;
        }
        const [mode, hash, stage] = record.slice(0, tab).split(' ');
        const file = record.slice(tab + 1);
        if (stage === '0' && Object.hasOwn(states, file)) {
            states[file] = `${mode}:${hash}`;
        }
    }
    return states;
}

function sameStates(left, right, files) {
    return files.every((file) => left[file] === right[file]);
}

/**
 * Prove the dirty worktree is exactly an empty state, a patch prefix, or the
 * complete stack before any restore is allowed. The current user diff is
 * compared with cumulative patch diffs materialized in a temporary Git index,
 * so locally edited managed files are rejected without being overwritten.
 */
function worktreeIsOwnedPatchState(root, submodule, files, patches) {
    const current = worktreeStates(submodule, files);

    const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-flick-index-'));
    const indexFile = path.join(tempDir, 'index');
    const env = { ...process.env, GIT_INDEX_FILE: indexFile };
    try {
        const readTree = git(submodule, ['read-tree', 'HEAD'], { env });
        if (readTree.status !== 0) {
            throw new Error(`初始化 Flick 临时索引失败：${readTree.stderr}`);
        }
        if (sameStates(current, indexStates(submodule, files, env), files)) {
            return true;
        }
        for (const patch of patches) {
            const file = path.join(patchDir(root), patch);
            const apply = git(submodule, ['apply', '--cached', file], { env });
            if (apply.status !== 0) {
                throw new Error(`临时索引无法应用补丁 ${patch}：${apply.stderr}`);
            }
            if (sameStates(current, indexStates(submodule, files, env), files)) {
                return true;
            }
        }
        return false;
    } finally {
        fs.rmSync(tempDir, { recursive: true, force: true });
    }
}

/**
 * 把 patches/flick/ 下的补丁应用到 third_party/Flick 工作树。
 * 返回新应用的补丁文件名列表（全部已生效则为空）；
 * 锚点失配（既不能应用也不能反向应用）直接抛错，绝不静默略过。
 */
function applyFlickPatches(
    root = path.resolve(__dirname, '..'),
    options = {},
) {
    const submodule = submoduleDir(root);
    if (!fs.existsSync(path.join(submodule, '.git'))) {
        console.log('跳过 Flick 补丁：third_party/Flick 未初始化。');
        return [];
    }
    const patches = patchNames(root);
    if (patches.length === 0) {
        console.log('没有 Flick 补丁，跳过。');
        return [];
    }

    // Later patches overlap earlier hunks, so independent reverse checks cannot
    // diagnose every interrupted prefix stack. Always restore to the pinned
    // gitlink baseline before applying the sorted stack from the beginning.
    assertFlickBaseline(
        submodule,
        'expectedBaseline' in options ? options.expectedBaseline : FLICK_BASELINE_COMMIT,
    );
    restoreFlickPatches(root, options);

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
        const head = git(submodule, ['rev-parse', '--short', 'HEAD']).stdout?.trim() || '(未知)';
        throw new Error(
            `补丁 ${patch} 无法从 Flick 基线应用——third_party/Flick 工作树状态` +
                `（HEAD ${head}）与补丁基线不符。\n` +
                '  * 若升级了 Flick：按脚本头注释重新固化补丁。',
        );
    }
    console.log(`Flick 补丁处理完成：基线恢复后应用 ${applied.length} 个。`);
    return applied;
}

/**
 * 把补丁触及的文件从 git 还原，third_party/Flick 工作树恢复干净。
 *
 * 子模块**不允许保持 dirty**：补丁只对 cargokit 编译 rust_builder 有意义
 * （按源码内容编 Rust，产物生成之后源码状态就无关了），构建结束（成功或失败）
 * 都必须还原，否则 `git status` 永远挂着 -dirty，升级 Flick 时也无法干净地
 * 重新固化补丁。用 git restore 而不是反向文本替换：还原语义交给 git，锚点
 * 再变也不会把半新半旧的文件留在树上。树上这些文件本就没有改动时同样无害。
 */
function restoreFlickPatches(
    root = path.resolve(__dirname, '..'),
    options = {},
) {
    const submodule = submoduleDir(root);
    if (!fs.existsSync(path.join(submodule, '.git'))) {
        return [];
    }
    const files = patchedFiles(root);
    if (files.length === 0) {
        return [];
    }
    const patches = patchNames(root);
    assertFlickBaseline(
        submodule,
        'expectedBaseline' in options ? options.expectedBaseline : FLICK_BASELINE_COMMIT,
    );
    if (!worktreeIsOwnedPatchState(root, submodule, files, patches)) {
        throw new Error(
            'Flick 补丁触及的文件包含非补丁栈本地修改；拒绝 git restore，先保存或移走这些修改。',
        );
    }
    const headFiles = files.filter(
        (file) => git(submodule, ['cat-file', '-e', `HEAD:${file}`]).status === 0,
    );
    const addedFiles = files.filter((file) => !headFiles.includes(file));
    if (headFiles.length > 0) {
        const result = git(submodule, [
            'restore',
            '--source=HEAD',
            '--staged',
            '--worktree',
            '--',
            ...headFiles,
        ]);
        if (result.status !== 0) {
            throw new Error(
                `git restore 还原 Flick 补丁文件失败：${(result.stderr || result.stdout || '').trim()}`,
            );
        }
    }
    if (addedFiles.length > 0) {
        const unstage = git(submodule, [
            'rm',
            '--cached',
            '--ignore-unmatch',
            '-f',
            '--',
            ...addedFiles,
        ]);
        if (unstage.status !== 0) {
            throw new Error(
                `移除 Flick 补丁新增文件索引失败：${(unstage.stderr || unstage.stdout || '').trim()}`,
            );
        }
        for (const file of addedFiles) {
            fs.rmSync(path.join(submodule, file), { force: true });
        }
    }
    const dirty = git(submodule, ['status', '--porcelain', '--', ...files]);
    if ((dirty.stdout || '').trim().length > 0) {
        throw new Error(`Flick 补丁文件还原后仍有改动：\n${dirty.stdout}`);
    }
    return files;
}

module.exports = { applyFlickPatches, restoreFlickPatches };

if (require.main === module) {
    // 独立运行仅做演练：应用后立即还原，真正的"应用 → 构建 → 还原"由
    // build-flutter-android.cjs / build-flutter-linux.cjs 的 try/finally 管理。
    const applied = applyFlickPatches();
    const reverted = restoreFlickPatches();
    console.log(
        `flick patches: applied ${applied.length} patch(es), reverted ${reverted.length} file(s)`,
    );
}
