'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');

const root = path.resolve(__dirname, '..');
const ohosDeps = require('../scripts/ohos-deps.cjs');

function temporaryDirectory(t) {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'rhine-ohos-test-'));
    t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
    return directory;
}

test('OHOS UI dependency patch groups OHOS with Android mobile branches', (t) => {
    const directory = temporaryDirectory(t);
    const lib = path.join(directory, 'lib');
    fs.mkdirSync(lib, { recursive: true });
    fs.writeFileSync(
        path.join(lib, 'example.dart'),
        [
            'final label = switch (platform) {',
            '  case TargetPlatform.android:',
            '    yield "android";',
            '  TargetPlatform.android || TargetPlatform.iOS => "mobile",',
            '  _ => "other",',
            '};',
            'final isMobile = TargetPlatform.android || platform == TargetPlatform.fuchsia;',
            '',
        ].join('\n'),
    );

    assert.equal(ohosDeps.addOhosCases(directory), 1);
    const patched = fs.readFileSync(path.join(lib, 'example.dart'), 'utf8');
    assert.match(patched, /case TargetPlatform\.android:\n\s+case TargetPlatform\.ohos:/);
    assert.match(patched, /final isMobile = TargetPlatform\.android \|\| TargetPlatform\.ohos \|\|/);
});

test('OHOS JNI package patch is deterministic and reusable', (t) => {
    const directory = temporaryDirectory(t);
    const lib = path.join(directory, 'lib');
    fs.mkdirSync(lib, { recursive: true });
    const file = path.join(lib, '_internal.dart');
    fs.writeFileSync(
        file,
        [
            '@AbiSpecificIntegerMapping({',
            '  Abi.androidRiscv64: ffi.Int32(),',
            '  Abi.linuxArm64: ffi.Int32(),',
            '})',
            'final class Int32 extends AbiSpecificInteger {',
            '  const Int32();',
            '}',
            '',
        ].join('\n'),
    );

    const once = ohosDeps.patchJniOhosAbi(fs.readFileSync(file, 'utf8'));
    fs.writeFileSync(file, once);
    const twice = ohosDeps.patchJniOhosAbi(once);
    assert.equal(twice, once);
    assert.match(twice, /Abi\.ohosArm: ffi\.Int32\(\)/);
    assert.match(twice, /Abi\.ohosArm64: ffi\.Int32\(\)/);
    assert.match(twice, /Abi\.ohosX64: ffi\.Int32\(\)/);
});

test('OHOS build script exposes HAP verification helpers', () => {
    const source = fs.readFileSync(path.join(root, 'scripts', 'build-flutter-ohos.cjs'), 'utf8');
    assert.match(source, /if \(debug\) \{\s+required\.push\('resources\/rawfile\/flutter_assets\/kernel_blob\.bin'\);/s);
    assert.match(source, /required\.push\(`libs\/\$\{archDir\}\/libapp\.so`\);/);
    assert.match(source, /HAP unexpectedly contains signing metadata/);
    assert.match(source, /resources\/rawfile\/qml\/Main\.qml/);
});

test('OHOS Qt storage uses Context.filesDir shared with Flutter', () => {
    const appStorage = fs.readFileSync(path.join(root, 'Qt', 'src', 'AppStorage.cpp'), 'utf8');
    const platform = fs.readFileSync(path.join(root, 'Qt', 'src', 'PlatformOhos.cpp'), 'utf8');
    const engine = fs.readFileSync(path.join(root, 'Qt', 'src', 'Engine.cpp'), 'utf8');
    assert.match(appStorage, /#ifdef Q_OS_HARMONY[\s\S]*qEnvironmentVariable\("HOME"\)[\s\S]*return QDir\(filesDir\)\.absolutePath\(\);/);
    assert.match(appStorage, /#ifdef Q_OS_HARMONY[\s\S]*return QStandardPaths::writableLocation\(QStandardPaths::AppLocalDataLocation\);/);
    assert.match(platform, /const auto filesDir = AppStorage::dataDirectory\(\);/);
    assert.match(engine, /#if defined\(Q_OS_ANDROID\) \|\| defined\(Q_OS_HARMONY\)\s+case Qt::Key_Back:/);
});

test('OHOS Qt back key is intercepted in ArkUI and dispatched to the Qt window', () => {
    const page = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'pages', 'MainWindowNativeNode.ets'),
        'utf8',
    );
    const patchSource = fs.readFileSync(path.join(root, 'scripts', 'qt-ohos-patches.cjs'), 'utf8');
    assert.match(page, /onBackPress\(\): boolean[\s\S]*AppStorage\.get<Object>\('qohosAbility'\)[\s\S]*handleAbilityOnBackPressed\(ability\)/);
    assert.match(page, /import qpa from 'libqohos\.so'/);
    assert.match(patchSource, /name: 'ohos-qability-back-key-bridge'/);
    assert.match(patchSource, /handleAbilityOnBackPressed/);
    assert.match(patchSource, /QEvent::KeyPress, Qt::Key_Back/);
    assert.match(patchSource, /QEvent::KeyRelease, Qt::Key_Back/);
    assert.match(patchSource, /QGuiApplication::allWindows\(\)/);
});

test('OHOS build copy dereferences pub-cache symlinks without touching the source', (t) => {
    const directory = temporaryDirectory(t);
    const source = path.join(directory, 'cache-package');
    const destination = path.join(directory, 'build-package');
    fs.mkdirSync(path.join(source, 'lib'), { recursive: true });
    fs.writeFileSync(path.join(source, 'pubspec.yaml'), 'name: fixture\n');
    fs.writeFileSync(path.join(source, 'lib', '_internal.dart'), 'original\n');
    fs.mkdirSync(destination, { recursive: true });
    fs.rmSync(destination, { recursive: true, force: true });
    fs.symlinkSync(source, destination, 'dir');

    ohosDeps.copyPackage(source, destination);
    assert.equal(fs.lstatSync(destination).isSymbolicLink(), false);
    const copiedInternal = path.join(destination, 'lib', '_internal.dart');
    fs.writeFileSync(copiedInternal, 'patched\n');
    assert.equal(fs.readFileSync(copiedInternal, 'utf8'), 'patched\n');
    assert.equal(fs.readFileSync(path.join(source, 'lib', '_internal.dart'), 'utf8'), 'original\n');
});

test('OHOS test runner snapshots and restores pubspec files in finally', () => {
    const source = fs.readFileSync(path.join(root, 'scripts', 'test-ohos.cjs'), 'utf8');
    assert.match(
        source,
        /const pubspecBackup = fs\.readFileSync\(pubspec\);\s+const pubspecLockBackup = fs\.readFileSync\(pubspecLock\);/,
    );
    assert.match(
        source,
        /finally \{\s+fs\.writeFileSync\(generatedPluginsFile, generatedPluginsBackup\);\s+\/\/ `pub get` may refresh content-hashes[\s\S]*fs\.writeFileSync\(pubspec, pubspecBackup\);\s+fs\.writeFileSync\(pubspecLock, pubspecLockBackup\);/,
    );
});
