'use strict';

// 自建 Qt for HarmonyOS kit 的源码补丁。
//
// Qt 6.12.1 的 OHOS QPA 插件把桌面 fontconfig 当作硬依赖；OpenHarmony SDK
// 不提供 fontconfig，而该插件只需要登记系统字体路径并让 Qt 做回退匹配。
// 这里在编译期把它切到 Qt 已内置的 QFreeTypeFontDatabase，保持手机构建
// 不携带桌面 fontconfig/expat。子模块本体不修改：补丁只在构建期应用，
// 成功或失败都在 finally 中恢复。
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const patches = [
    {
        name: 'ohos-disable-fontconfig',
        file: 'src/gui/configure.cmake',
        edits: [
            {
                find: 'CONDITION NOT APPLE AND NOT WIN32 AND QT_FEATURE_freetype AND WrapFontconfig_FOUND',
                replace:
                    'CONDITION NOT APPLE AND NOT WIN32 AND NOT OHOS AND QT_FEATURE_freetype AND WrapFontconfig_FOUND',
            },
        ],
    },
    {
        name: 'ohos-qpa-without-fontconfig',
        file: 'src/plugins/platforms/ohos/CMakeLists.txt',
        edits: [
            {
                find: '        WrapFontconfig::WrapFontconfig\n',
                replace: '',
            },
        ],
    },
    {
        name: 'ohos-font-database-header',
        file: 'src/plugins/platforms/ohos/qohosplatformfontdatabase_p.h',
        edits: [
            {
                find: '#include <QtGui/private/qfontconfigdatabase_p.h>',
                replace: '#include <QtGui/private/qfreetypefontdatabase_p.h>',
            },
            {
                find: 'class QOhosPlatformFontDatabase: public QFontconfigDatabase',
                replace: 'class QOhosPlatformFontDatabase: public QFreeTypeFontDatabase',
            },
        ],
    },
    {
        name: 'ohos-font-database-source',
        file: 'src/plugins/platforms/ohos/qohosplatformfontdatabase.cpp',
        edits: [
            {
                find: '#include <QtCore/qfileinfo.h>\n\n#include "qohosplatformfontdatabase_p.h"\n',
                replace:
                    '#include <QtCore/qfileinfo.h>\n#include <QtCore/qfile.h>\n#include <QtCore/qdir.h>\n\n#include "qohosplatformfontdatabase_p.h"\n',
            },
            {
                find: '#include <fontconfig/fontconfig.h>\n',
                replace: '',
            },
            {
                find: `void registerSystemFonts()
{
    QStringList fontPaths = getAllFontPaths();
    fontPaths.removeDuplicates();

    QSet<QString> uniqueFontDirs;
    for (const QString &fontPath : fontPaths)
        uniqueFontDirs.insert(QFileInfo(fontPath).absolutePath());

    FcConfig *config = FcConfigGetCurrent();
    if (config != nullptr) {
        for (const QString &dir : uniqueFontDirs)
            FcConfigAppFontAddDir(config, reinterpret_cast<const FcChar8 *>(dir.toUtf8().constData()));
        FcConfigBuildFonts(config);
    } else {
        qOhosPrintfError("Failed to get fontconfig current configuration.");
        std::abort();
    }
}`,
                replace: `void registerSystemFonts()
{
    QStringList fontPaths = getAllFontPaths();
    fontPaths.removeDuplicates();
    for (const QString &fontPath : fontPaths) {
        if (QFileInfo(fontPath).isFile())
            QFreeTypeFontDatabase::addTTFile(QByteArray(), QFile::encodeName(fontPath));
    }
}`,
            },
            {
                find: `void QOhosPlatformFontDatabase::populateFontDatabase()
{
    FcInit();

    registerSystemFonts();

    QFontconfigDatabase::populateFontDatabase();
}`,
                replace: `void QOhosPlatformFontDatabase::populateFontDatabase()
{
    if (!ohosNoUiChildMode)
        registerSystemFonts();
    // QOhos 的 QPA 插件在没有 fontconfig 时也要显式扫描系统字体目录。
    // getAllFontPaths() 依赖 OHOS ArkTS 字体服务，模拟器/裁剪设备上可能
    // 返回空列表；直接枚举 /system/fonts 作为稳定回退，保证 QML 默认
    // 字体和 CJK 字形都能注册到 FreeType 字体库。
    if (!ohosNoUiChildMode) {
        const QDir systemFonts(QStringLiteral("/system/fonts"));
        if (systemFonts.exists()) {
            const auto files = systemFonts.entryInfoList(
                {QStringLiteral("*.ttf"), QStringLiteral("*.otf"), QStringLiteral("*.ttc")},
                QDir::Files, QDir::Name);
            for (const auto &info : files) {
                QFreeTypeFontDatabase::addTTFile(
                    QByteArray(), QFile::encodeName(info.absoluteFilePath()));
            }
        }
    }
}`,
            },
            {
                find: '    result.append(QFontconfigDatabase::fallbacksForFamily(family, style, styleHint, script));',
                replace:
                    '    result.append(QFreeTypeFontDatabase::fallbacksForFamily(family, style, styleHint, script));',
            },
        ],
    },
    {
        // Qt 6.12 的 GLES RHI 仍把单通道字形纹理固定成 legacy GL_ALPHA，
        // shader 也继续取 .a。OHOS 的 GLES 3 实现把 GL_ALPHA 当作 GL_RED
        // 上传，默认 swizzle 下 .a 恒为 1，抗锯齿字形会退化成整块实心矩形。
        // 在能使用 sized RG 格式的 GLES 3 上下文改走 GL_R8/GL_RED，并让
        // RedOrAlpha8IsRed 与纹理格式保持一致，Qt Quick 才会选 .r 的着色器。
        name: 'ohos-gles3-red-or-alpha8-uses-r8',
        file: 'src/gui/rhi/qrhigles2.cpp',
        edits: [
            {
                find: `    case QRhiTexture::RED_OR_ALPHA8:
        *glintformat = caps.coreProfile ? GL_R8 : GL_ALPHA;
        *glsizedintformat = *glintformat;
        *glformat = caps.coreProfile ? GL_RED : GL_ALPHA;`,
                replace: `    case QRhiTexture::RED_OR_ALPHA8:
        *glintformat = caps.coreProfile || (caps.gles && caps.ctxMajor >= 3 && caps.r8Format)
                ? GL_R8
                : GL_ALPHA;
        *glsizedintformat = *glintformat;
        *glformat = caps.coreProfile || (caps.gles && caps.ctxMajor >= 3 && caps.r8Format)
                ? GL_RED
                : GL_ALPHA;`,
            },
            {
                find: `    case QRhi::RedOrAlpha8IsRed:
        return caps.coreProfile;`,
                replace: `    case QRhi::RedOrAlpha8IsRed:
        return caps.coreProfile || (caps.gles && caps.ctxMajor >= 3 && caps.r8Format);`,
            },
        ],
    },
    {
        // OHOS 的系统返回键先由 ArkUI 页面接收；Qt 的 QAbility 页面不在
        // XComponent 内注册 onBackPress 时，系统会直接将该 Ability 退到后台，
        // Qt 根本收不到 Qt::Key_Back。这里受控地桥接一次页面返回事件：
        // ArkUI 调用导出的 handleAbilityOnBackPressed，QPA 在 Qt 线程给当前
        // 活动窗口投递 Key_Back 按下/抬起，让项目原有的 Escape/返回逻辑消费。
        name: 'ohos-qability-back-key-bridge',
        file: 'src/plugins/platforms/ohos/qohosjsmain.cpp',
        edits: [
            {
                find: '#include "qohosqabilityinstancesmanager.h"\n',
                replace:
                    '#include "qohosqabilityinstancesmanager.h"\n' +
                    '#include "qohosinputmethodeventhandler.h"\n' +
                    '#include "qohoskeyevent.h"\n',
            },
            {
                find:
                    'QNapi::Value handleAbilityOnContinue(const CallbackInfo &cbInfo)\n' +
                    '{\n' +
                    '    QNapi::Object qAbility;\n',
                replace:
                    'class QOhosSyntheticBackKeyEvent final : public QOhosKeyEvent\n' +
                    '{\n' +
                    'public:\n' +
                    '    QOhosSyntheticBackKeyEvent(QEvent::Type action, Qt::Key key)\n' +
                    '        : m_action(action), m_key(key) {}\n' +
                    '    ~QOhosSyntheticBackKeyEvent() override = default;\n' +
                    '\n' +
                    '    std::optional<QOhosQtKeyEvent> tryConvertToQOhosQtKeyEvent() const override\n' +
                    '    {\n' +
                    '        return QOhosQtKeyEvent{m_action, m_key, QString(), Qt::NoModifier, Qt::NoModifier, 0};\n' +
                    '    }\n' +
                    '\n' +
                    '    bool equals(const QOhosKeyEvent &other) const override\n' +
                    '    {\n' +
                    '        if (typeid(other) != typeid(QOhosSyntheticBackKeyEvent))\n' +
                    '            return false;\n' +
                    '        const auto &synthetic = static_cast<const QOhosSyntheticBackKeyEvent &>(other);\n' +
                    '        return synthetic.m_action == m_action && synthetic.m_key == m_key;\n' +
                    '    }\n' +
                    '\n' +
                    'private:\n' +
                    '    QEvent::Type m_action;\n' +
                    '    Qt::Key m_key;\n' +
                    '};\n' +
                    '\n' +
                    'void dispatchSyntheticBackKeyInQtThread()\n' +
                    '{\n' +
                    '    auto *integration = QOhosPlatformIntegration::instance();\n' +
                    '    if (integration == nullptr)\n' +
                    '        return;\n' +
                    '    auto *inputMethodEventHandler = integration->inputMethodEventHandler();\n' +
                    '    auto *targetWindow = QGuiApplication::focusWindow();\n' +
                    '    if (targetWindow == nullptr)\n' +
                    '        targetWindow = QGuiApplication::allWindows().isEmpty()\n' +
                    '            ? nullptr\n' +
                    '            : QGuiApplication::allWindows().first();\n' +
                    '    if (inputMethodEventHandler == nullptr || targetWindow == nullptr)\n' +
                    '        return;\n' +
                    '    const QOhosSyntheticBackKeyEvent press(QEvent::KeyPress, Qt::Key_Back);\n' +
                    '    const QOhosSyntheticBackKeyEvent release(QEvent::KeyRelease, Qt::Key_Back);\n' +
                    '    inputMethodEventHandler->onKeyEvent(press, targetWindow);\n' +
                    '    inputMethodEventHandler->onKeyEvent(release, targetWindow);\n' +
                    '}\n' +
                    '\n' +
                    'QNapi::Value handleAbilityOnBackPressed(const CallbackInfo &cbInfo)\n' +
                    '{\n' +
                    '    Q_UNUSED(cbInfo);\n' +
                    '    QtOhos::invokeInQtThread([]() { dispatchSyntheticBackKeyInQtThread(); });\n' +
                    '    // 页面已经消费这次返回，避免 ArkUI 直接把 QAbility 退到后台。\n' +
                    '    return QNapi::Boolean::New(cbInfo.Env(), true);\n' +
                    '}\n' +
                    '\n' +
                    'QNapi::Value handleAbilityOnContinue(const CallbackInfo &cbInfo)\n' +
                    '{\n' +
                    '    QNapi::Object qAbility;\n',
            },
            {
                find:
                    '            Napi::PropertyDescriptor::Function("handleAbilityOnContinue", QtOhos::handleAbilityOnContinue),\n',
                replace:
                    '            Napi::PropertyDescriptor::Function("handleAbilityOnContinue", QtOhos::handleAbilityOnContinue),\n' +
                    '            Napi::PropertyDescriptor::Function("handleAbilityOnBackPressed", QtOhos::handleAbilityOnBackPressed),\n',
            },
        ],
    },
];

// Qt 6.12 的 OHOS 插件源码仍在快速演进：缺锚点要显式失败，不偷偷跳过。
function walkQtOhosPatches(root, write) {
    const touched = [];
    for (const patch of patches) {
        const file = path.join(root, 'third_party', 'qt', 'qtbase', patch.file);
        let text = fs.readFileSync(file, 'utf8');
        let changed = false;
        for (const edit of patch.edits) {
            const expect = edit.expect ?? 1;
            const pending = text.split(edit.find).length - 1;
            const settled = text.split(edit.replace).length - 1;
            if (pending === 0 && settled >= expect) {
                continue;
            }
            if (pending !== expect) {
                throw new Error(
                    `qt-ohos patch "${patch.name}" anchor mismatch in ${patch.file}: ` +
                        `expected ${expect} occurrence(s), found ${pending}.`,
                );
            }
            text = text.split(edit.find).join(edit.replace);
            changed = true;
        }
        if (changed) {
            if (write) {
                fs.writeFileSync(file, text);
            }
            touched.push(patch.file);
        }
    }
    return touched;
}

function applyQtOhosPatches(root = path.resolve(__dirname, '..')) {
    return walkQtOhosPatches(root, true);
}

function pendingQtOhosPatches(root = path.resolve(__dirname, '..')) {
    return walkQtOhosPatches(root, false);
}

function restoreQtOhosPatches(root = path.resolve(__dirname, '..')) {
    const files = [...new Set(patches.map((patch) => patch.file))];
    if (files.length === 0) {
        return [];
    }
    const submodule = path.join(root, 'third_party', 'qt', 'qtbase');
    if (!fs.existsSync(path.join(submodule, '.git'))) {
        throw new Error('third_party/qt/qtbase 不是 git 工作树，无法自动还原补丁');
    }
    const result = spawnSync('git', ['-C', submodule, 'checkout', '--', ...files], {
        encoding: 'utf8',
    });
    if (result.status !== 0) {
        throw new Error(
            `git checkout 还原 OHOS Qt 补丁失败：${(result.stderr || result.stdout || '').trim()}`,
        );
    }
    return files;
}

module.exports = {
    applyQtOhosPatches,
    pendingQtOhosPatches,
    restoreQtOhosPatches,
};

if (require.main === module) {
    const action = process.argv[2] || 'check';
    if (action === 'apply') {
        console.log(`qt-ohos patches applied: ${applyQtOhosPatches().join(', ') || 'none'}`);
    } else if (action === 'restore') {
        console.log(`qt-ohos patches restored: ${restoreQtOhosPatches().join(', ') || 'none'}`);
    } else {
        const pending = pendingQtOhosPatches();
        console.log(pending.length ? `pending: ${pending.join(', ')}` : 'up to date');
    }
}
