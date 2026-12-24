// Android 构建脚本（构建 kit、准备资源、打包 APK）共用的工具链定位。
//
// 这里集中环境约定，避免各写一份后走偏：
//   1. SDK 优先取 ANDROID_SDK_ROOT / ANDROID_HOME，否则 ~/Android/Sdk；
//   2. NDK 必须在 SDK 的 ndk/ 目录下——AGP 是按版本号去那里找的，
//      指向 /opt 之类的外部路径会在 Gradle 阶段报 "NDK not configured"；
//   3. build-tools 取版本号最大的一套；
//   4. APK 需要的编译平台按模块区分，不能只检查最新一套。
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

function sdkRoot() {
    return process.env.ANDROID_SDK_ROOT || process.env.ANDROID_HOME || path.join(os.homedir(), 'Android/Sdk');
}

/** 仅用于 APK 构建；单独编 Qt kit 时仍只需要 API 36。 */
function checkApkPlatforms(sdk) {
    const required = [
        ['android-36', 'Qt kit / media-kit-core'],
        ['android-37.0', '应用 / Lyricon'],
    ];
    const platforms = required.map(([name, target]) => {
        const jar = path.join(sdk, 'platforms', name, 'android.jar');
        const ok = fs.statSync(jar, { throwIfNoEntry: false })?.isFile() ?? false;
        return { name, target, jar, ok };
    });
    const missing = platforms.filter((platform) => !platform.ok);
    const packages = missing.map(({ name }) => `"platforms;${name}"`);
    const installCommand = missing.length ? `sdkmanager --install ${packages.join(' ')}` : '';
    return { platforms, missing, installCommand };
}

function assertApkPlatforms(sdk) {
    const { missing, installCommand } = checkApkPlatforms(sdk);
    if (missing.length) {
        const files = missing.map(({ target, jar }) => `  ${target}：${jar}`).join('\n');
        throw new Error(`缺少 Android SDK 编译平台：\n${files}\n请运行：${installCommand}`);
    }
}

/** 返回 SDK 内可用的最高版本 NDK；一个都没有时退回 $ANDROID_NDK_ROOT（可能为空串）。 */
function ndkRoot(sdk) {
    if (process.env.RHINE_ANDROID_NDK) {
        return process.env.RHINE_ANDROID_NDK;
    }
    const base = path.join(sdk, 'ndk');
    const installed = fs.existsSync(base)
        ? fs.readdirSync(base).filter((name) => fs.existsSync(path.join(base, name, 'source.properties')))
        : [];
    if (installed.length > 0) {
        installed.sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
        return path.join(base, installed[installed.length - 1]);
    }
    return process.env.ANDROID_NDK_ROOT || '';
}

/** 版本号最大的一套 build-tools；目录名形如 36.0.0。 */
function buildToolsRoot(sdk) {
    const base = path.join(sdk, 'build-tools');
    if (!fs.existsSync(base)) {
        return '';
    }
    const versions = fs
        .readdirSync(base)
        .filter((name) => /^\d+\.\d+\.\d+$/.test(name))
        .sort((a, b) => Number(a.split('.')[0]) - Number(b.split('.')[0]) || a.localeCompare(b));
    return versions.length === 0 ? '' : path.join(base, versions[versions.length - 1]);
}

/** 读 `java -version` 的 major，拿不到或无法执行时返回 0。 */
function javaMajor(home) {
    const binary = path.join(home, 'bin', process.platform === 'win32' ? 'java.exe' : 'java');
    if (!fs.existsSync(binary)) {
        return 0;
    }
    const result = spawnSync(binary, ['-version'], { encoding: 'utf8', timeout: 5000 });
    const match = /version "(\d+)/.exec(`${result.stderr || ''}${result.stdout || ''}`);
    return match ? Number(match[1]) : 0;
}

/** 常见系统 JDK 安装根目录；只扫描这些目录的直接子项，不递归用户主目录。 */
function systemJdkRoots() {
    const home = os.homedir();
    if (process.platform === 'win32') {
        const programFiles = process.env.ProgramFiles || process.env['ProgramFiles(x86)'];
        const localAppData = process.env.LOCALAPPDATA;
        return [
            programFiles && path.join(programFiles, 'Java'),
            programFiles && path.join(programFiles, 'Eclipse Adoptium'),
            programFiles && path.join(programFiles, 'Microsoft'),
            localAppData && path.join(localAppData, 'Programs', 'Eclipse Adoptium'),
        ].filter(Boolean);
    }
    if (process.platform === 'darwin') {
        return ['/Library/Java/JavaVirtualMachines', path.join(home, 'Library/Java/JavaVirtualMachines')];
    }
    return ['/usr/lib/jvm', '/usr/java', '/opt/java', '/opt/jdk', '/opt/android-studio/jbr'];
}

/** 返回按 Java major 从高到低排序的系统 JDK 候选。 */
function systemJdkHomes() {
    const homes = [];
    for (const root of systemJdkRoots()) {
        if (!fs.existsSync(root)) {
            continue;
        }
        homes.push(root);
        if (!fs.statSync(root).isDirectory()) {
            continue;
        }
        for (const entry of fs.readdirSync(root).sort()) {
            const directory = path.join(root, entry);
            homes.push(directory);
            const macBundleHome = path.join(directory, 'Contents', 'Home');
            if (fs.existsSync(macBundleHome)) {
                homes.push(macBundleHome);
            }
        }
    }
    return [...new Set(homes)]
        .filter((home) => javaMajor(home) > 0)
        .sort((a, b) => javaMajor(b) - javaMajor(a));
}

/**
 * Java 构建需要 JDK 17–25；Qt kit 交叉编译进一步限制到 17–21。
 * JAVA_HOME 优先，其次是工作区里解压好的 jdk-*，最后扫描常见系统 JDK 目录。
 */
function jdkHome(workDirectory, { minMajor = 17, maxMajor = 25, systemHomes } = {}) {
    const candidates = [];
    if (process.env.JAVA_HOME) {
        candidates.push(process.env.JAVA_HOME);
    }
    const base = path.join(workDirectory, 'jdk');
    if (fs.existsSync(base)) {
        for (const name of fs.readdirSync(base)) {
            candidates.push(path.join(base, name));
        }
        candidates.push(base);
    }
    candidates.push(...(systemHomes || systemJdkHomes()));
    return (
        candidates.find((item) => {
            const major = javaMajor(item);
            return major >= minMajor && major <= maxMajor;
        }) || path.join(workDirectory, 'jdk')
    );
}

module.exports = {
    sdkRoot,
    checkApkPlatforms,
    assertApkPlatforms,
    ndkRoot,
    buildToolsRoot,
    javaMajor,
    systemJdkHomes,
    jdkHome,
};
