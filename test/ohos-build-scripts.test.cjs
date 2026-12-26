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

test('OHOS entry routes FullMode before starting the Flutter surface', () => {
    const entry = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'entryability', 'EntryAbility.ets'),
        'utf8',
    );
    const module = fs.readFileSync(path.join(root, 'ohos', 'entry', 'src', 'main', 'module.json5'), 'utf8');
    const mode = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'common', 'AppMode.ets'),
        'utf8',
    );
    const platformPlugin = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'plugins', 'RhinePlatformPlugin.ets'),
        'utf8',
    );
    assert.match(entry, /readPersistedMode\(/);
    assert.match(entry, /routeEntryToFullMode\(/);
    assert.match(entry, /onNewWant\(/);
    assert.match(entry, /applyRotationPolicy\(/);
    assert.match(mode, /readPersistedMode\(/);
    assert.match(mode, /value === 'full'/);
    assert.match(mode, /startAbility\(/);
    assert.match(mode, /abilityName: FULL_ABILITY/);
    assert.match(mode, /terminateSelf\(/);
    assert.match(mode, /setPreferredOrientation\(/);
    assert.match(module, /"orientation":\s*"auto_rotation_unspecified"/);
    assert.match(module, /"launchType":\s*"singleton"/);
    assert.match(module, /"removeMissionAfterTerminate":\s*true/);
    assert.match(platformPlugin, /terminateSelf\(/);
});

test('OHOS names use the canonical product name', () => {
    const files = [
        path.join(root, 'ohos', 'AppScope', 'resources', 'base', 'element', 'string.json'),
        path.join(root, 'ohos', 'entry', 'src', 'main', 'resources', 'base', 'element', 'string.json'),
        path.join(root, 'ohos', 'entry', 'src', 'main', 'resources', 'en_US', 'element', 'string.json'),
        path.join(root, 'ohos', 'entry', 'src', 'main', 'resources', 'zh_CN', 'element', 'string.json'),
    ];
    for (const file of files) {
        const json = JSON.parse(fs.readFileSync(file, 'utf8'));
        const values = Object.fromEntries(json.string.map((item) => [item.name, item.value]));
        assert.equal(values.app_name ?? values.EntryAbility_label, 'RHINE MUSIC DATABASE');
        assert.ok(values.module_desc === undefined || /RHINE MUSIC DATABASE/.test(values.module_desc));
        assert.ok(values.EntryAbility_desc === undefined || /RHINE MUSIC DATABASE/.test(values.EntryAbility_desc));
        assert.ok(values.QAbility_desc === undefined || /RHINE MUSIC DATABASE FullMode/.test(values.QAbility_desc));
    }
});

test('OHOS media session is wired in ArkTS and native Qt', () => {
    const platform = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'plugins', 'RhinePlatformPlugin.ets'),
        'utf8',
    );
    const mediaHost = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'plugins', 'RhineMediaSessionHost.ets'),
        'utf8',
    );
    const ohosWindow = fs.readFileSync(path.join(root, 'Qt', 'src', 'PlatformOhos.cpp'), 'utf8');
    const ohosCmake = fs.readFileSync(path.join(root, 'Qt', 'Ohos.cmake'), 'utf8');
    assert.match(mediaHost, /@ohos\.multimedia\.avsession/);
    assert.match(mediaHost, /@ohos\.multimedia\.image/);
    assert.match(mediaHost, /createAVSession/);
    assert.match(mediaHost, /setAVMetadata/);
    assert.match(mediaHost, /setAVPlaybackState/);
    assert.match(mediaHost, /createImageSource\(path\)/);
    assert.match(mediaHost, /createPixelMap\(/);
    assert.match(mediaHost, /metadata\.mediaImage = cover/);
    assert.match(mediaHost, /releaseCover\(/);
    assert.match(mediaHost, /title: '', artist: '', album: ''/);
    assert.match(platform, /media_session\/events/);
    assert.match(platform, /new RhineMediaSessionHost\(ability\.context, this\.mediaStream\)/);
    assert.match(mediaHost, /private context: common\.UIAbilityContext/);
    assert.match(mediaHost, /constructor\(context: common\.UIAbilityContext/);
    assert.match(mediaHost, /session\.on\('play'/);
    assert.match(mediaHost, /session\.on\('seek'/);
    assert.match(mediaHost, /LOOP_MODE_SEQUENCE[\s\S]*mode:off/);
    assert.match(ohosWindow, /OH_AVSession_Create/);
    assert.match(ohosWindow, /OH_AVSession_SetAVMetadata/);
    assert.match(ohosWindow, /OH_AVSession_SetPlaybackState|OH_AVSession_SetPlaybackPosition/);
    assert.match(ohosWindow, /OH_AVSession_RegisterCommandCallback/);
    assert.match(ohosWindow, /OH_AVSession_RegisterSeekCallback/);
    assert.match(ohosWindow, /OH_AVSession_UnregisterCommandCallback/);
    assert.match(ohosWindow, /OH_AVSession_Destroy/);
    assert.match(ohosWindow, /file:\/\/.*AppIdentity::Id.*coverPath/);
    assert.match(ohosCmake, /target_link_libraries\(RhineCore PRIVATE ohavsession\)/);

    const appMode = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'common', 'AppMode.ets'),
        'utf8',
    );
    const qAbility = fs.readFileSync(
        path.join(root, 'ohos', 'entry', 'src', 'main', 'ets', 'qability', 'QAbility.ets'),
        'utf8',
    );
    assert.match(appMode, /setWindowLayoutFullScreen\(true\)/);
    assert.match(appMode, /setWindowSystemBarProperties/);
    assert.match(appMode, /statusBarColor: '#00000000'/);
    assert.match(qAbility, /applyRotationPolicy\(windowStage, true\)/);
    assert.match(qAbility, /onNewWant[\s\S]*applyRotationPolicy\(this\.windowStage, true\)/);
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
