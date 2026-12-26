#include "AppStorage.h"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QTemporaryFile>
#include <cstdlib>

namespace {
QString portableRoot;

bool setPathEnvironment(const char *name, const QString &value) {
    return qputenv(name, value.toUtf8());
}
}

/**
 * 在初始化 Qt 引擎前建立绿色版目录，并限定本进程的临时文件与 QML 缓存路径。
 * 目录不可写时明确失败，禁止回退到用户目录或读取旧版注册表配置。
 */
QString AppStorage::initializePortable(const QString &applicationDirectory) {
    if (applicationDirectory.isEmpty()) {
        return QStringLiteral("无法确定应用目录");
    }
    const auto directory = QDir(applicationDirectory).absoluteFilePath("data");
    for (const auto &suffix : {"", "/temp"}) {
        if (!QDir().mkpath(directory + suffix)) {
            return QStringLiteral("应用目录不可写，请将完整文件夹移到可写的位置");
        }
    }
    QTemporaryFile probe(directory + "/write-check-XXXXXX");
    if (!probe.open()) {
        return QStringLiteral("应用目录不可写，请将完整文件夹移到可写的位置");
    }
    portableRoot = directory;
    QDir().mkpath(cacheDirectory() + "/qml");
    QDir().mkpath(cacheDirectory() + "/shaders");
    const auto temporary = QDir::toNativeSeparators(temporaryDirectory());
    if (!setPathEnvironment("TEMP", temporary) || !setPathEnvironment("TMP", temporary) ||
        !setPathEnvironment("TMPDIR", temporary) ||
        !setPathEnvironment("QML_DISK_CACHE_PATH", cacheDirectory() + "/qml")) {
        return QStringLiteral("无法设置绿色版缓存目录，请重试");
    }
    // OpenGL 回退后端没有自定义缓存路径；禁用其磁盘缓存，D3D 管线缓存另存于应用目录。
    qputenv("QT_DISABLE_SHADER_DISK_CACHE", "1");
    return {};
}

QString AppStorage::executableDirectory() {
    return QCoreApplication::applicationDirPath();
}

QString AppStorage::dataDirectory() {
    if (!portableRoot.isEmpty()) {
        return portableRoot;
    }
#ifdef Q_OS_HARMONY
    // HarmonyOS 的 Flutter 侧把 resources/plugins/plugin-data 统一放在
    // Context.filesDir。Qt OHOS QPA 已把 HOME 指向同一 filesDir，因此这里
    // 不能使用落到 preferencesDir 的 AppLocalDataLocation，否则 FullMode 与
    // LiteMode 会看到两套资源、插件和凭据目录。
    const auto filesDir = qEnvironmentVariable("HOME").trimmed();
    if (!filesDir.isEmpty()) {
        return QDir(filesDir).absolutePath();
    }
    return QDir::homePath();
#endif
    return QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
}

QString AppStorage::cacheDirectory() {
    if (!portableRoot.isEmpty()) {
        return portableRoot + "/cache";
    }
    return QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
}

QString AppStorage::temporaryDirectory() {
    if (!portableRoot.isEmpty()) {
        return portableRoot + "/temp";
    }
    return QDir::tempPath();
}

QSettings AppStorage::settings() {
    if (!portableRoot.isEmpty()) {
        return QSettings(portableRoot + "/settings.ini", QSettings::IniFormat);
    }
    return QSettings();
}
