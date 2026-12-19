#include "PluginService.h"
#include "PluginSettings.h"
#include "AppStorage.h"
#include "PluginControl.h"
#include "PluginPackage.h"
#include "PlaybackConnection.h"
#include "ProviderRegistry.h"
#include "NodeExecutable.h"
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSaveFile>
#ifdef Q_OS_ANDROID
#include <QJniObject>
#include <QtCore/private/qandroidextras_p.h>
#include <jni.h>
#endif

#ifdef Q_OS_ANDROID
namespace {
QString androidExternalPluginRoot() {
    const QJniObject context(QNativeInterface::QAndroidApplication::context());
    if (!context.isValid()) {
        return {};
    }
    const QJniObject external = context.callObjectMethod(
        "getExternalFilesDir", "(Ljava/lang/String;)Ljava/io/File;", static_cast<jstring>(nullptr));
    if (!external.isValid()) {
        return {};
    }
    const QJniObject parent = external.callObjectMethod("getParentFile", "()Ljava/io/File;");
    if (!parent.isValid()) {
        return {};
    }
    const auto parentPath = parent.callMethod<jstring>("getAbsolutePath").toString();
    return parentPath.isEmpty() ? QString() : parentPath + "/file/plugin";
}
}
#endif

QString PluginCatalog::pluginRoot() const {
#ifdef Q_OS_ANDROID
    // Lite and FullMode must share the same external plugin root.
    const auto external = androidExternalPluginRoot();
    if (!external.isEmpty()) {
        return external;
    }
#endif
    return AppStorage::dataDirectory() + "/plugins";
}

QJsonObject PluginCatalog::pluginControlRequest(const QString &control) const {
    const auto userRoot = pluginRoot();
    return {{"control", control},
            {"root", QDir(root).absolutePath()},
            {"userRoot", QFileInfo(userRoot).isSymLink() ? QString() : userRoot},
            {"disabled", QJsonArray::fromStringList(disabledPlugins())}};
}

QJsonArray PluginCatalog::refreshPluginCatalog(bool reloadService) {
    m_pluginCatalog = {};
    m_officialPlugins.clear();
    m_pluginRuntimeProblems = {};
    QString error;
    const auto installed = installedPluginManifests();
    for (const auto &value : installed) {
        const auto id = value.toObject()["id"].toString();
        if (!PluginPackage::validId(id)) {
            continue;
        }
        const auto receiptPath = pluginRoot() + "/.official-" + id;
        const QFileInfo info(receiptPath);
        if (!info.isSymLink() && info.isFile()) {
            m_officialPlugins.insert(id);
        }
    }
    if (remote) {
        const auto method =
            reloadService ? QStringLiteral("host.reloadPlugins") : QStringLiteral("host.pluginCatalog");
        m_pluginCatalog = remote->call(method, {}, 10000);
        m_pluginRuntimeProblems = m_pluginCatalog.take("runtimeProblems").toObject();
        error = remote->error();
    } else if (!installed.isEmpty()) {
        m_pluginCatalog =
            PluginControl::runSynchronously(root, pluginControlRequest("plugins.discover"), error);
    }
    if (!error.isEmpty()) {
        m_pluginCatalog["error"] = error;
    }
    return m_pluginCatalog["accepted"].toArray();
}

QJsonObject PluginCatalog::pluginCatalog() const {
    auto result = m_pluginCatalog;
    result["runtimeProblems"] = m_pluginRuntimeProblems;
    return result;
}

QString PluginCatalog::markPluginRuntimeFailure(const QString &id, const QString &reason) {
    if (!PluginPackage::validId(id) || m_pluginRuntimeProblems.contains(id)) {
        return {};
    }
    const auto message = reason.isEmpty() ? QStringLiteral("插件初始化失败") : reason.left(250);
    m_pluginRuntimeProblems[id] = message;
    return message;
}

QString PluginCatalog::pluginProblem(const QString &id) const {
    if (m_pluginRuntimeProblems.contains(id)) {
        return m_pluginRuntimeProblems[id].toString();
    }
    for (const auto &value : m_pluginCatalog["problems"].toArray()) {
        const auto problem = value.toObject();
        const auto problemId = problem["id"].toString(problem["directory"].toString());
        if (problemId == id && problem["code"].toString() != "plugin.disabled") {
            return problem["message"].toString();
        }
    }
    return m_pluginCatalog["error"].toString();
}

QString PluginCatalog::pluginDirectory(const QString &id) const {
    if (!PluginPackage::validId(id)) {
        return {};
    }
    const auto user = pluginRoot() + "/" + id;
    if (QFileInfo(user).isDir() && !QFileInfo(user).isSymLink()) {
        return user;
    }
    const auto bundled = QDir(root).absoluteFilePath("MusicBridge/local-plugins/" + id);
    return QFileInfo(bundled).isDir() && !QFileInfo(bundled).isSymLink() ? bundled : QString();
}

QJsonArray PluginCatalog::installedPluginManifests() const {
#ifdef RHINE_APP_STORE
    return {};
#endif
    QMap<QString, QJsonObject> byId;
    const QStringList roots{pluginRoot(), QDir(root).absoluteFilePath("MusicBridge/local-plugins")};
    for (const auto &directory : roots) {
        QDir plugins(directory);
        if (!plugins.exists() || QFileInfo(directory).isSymLink()) {
            continue;
        }
        for (const auto &entry : plugins.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
            if (entry.fileName().startsWith('.') || entry.isSymLink()) {
                continue;
            }
            QFile manifestFile(entry.absoluteFilePath() + "/manifest.json");
            if (QFileInfo(manifestFile).isSymLink() || !manifestFile.open(QIODevice::ReadOnly) ||
                manifestFile.size() > 1024 * 1024) {
                continue;
            }
            auto manifest = QJsonDocument::fromJson(manifestFile.readAll()).object();
            const auto id = manifest["id"].toString(entry.fileName());
            if (!PluginPackage::validId(id) || byId.contains(id)) {
                continue;
            }
            manifest["id"] = id;
            byId.insert(id, manifest);
        }
    }
    QJsonArray values;
    for (const auto &manifest : byId) {
        values.append(manifest);
    }
    return values;
}

QStringList PluginCatalog::disabledPlugins() const {
    QFile file(pluginRoot() + "/plugins-state.json");
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    const auto document = QJsonDocument::fromJson(file.readAll()).object();
    const auto disabled = document["disabled"].toArray();
    QStringList values;
    for (const auto &value : disabled) {
        if (value.isString()) {
            values.append(value.toString());
        }
    }
    return values;
}

bool PluginCatalog::writeDisabledPlugins(const QStringList &disabled) {
    const auto directory = pluginRoot();
    if (!QDir().mkpath(directory)) {
        return false;
    }
    QSaveFile file(directory + "/plugins-state.json");
    if (!file.open(QIODevice::WriteOnly) || !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner)) {
        return false;
    }
    const auto bytes = QJsonDocument(QJsonObject{{"disabled", QJsonArray::fromStringList(disabled)}})
                           .toJson(QJsonDocument::Compact);
    return file.write(bytes) == bytes.size() && file.commit();
}

bool PluginCatalog::pluginSupportsLogin(const QString &id) const {
    return !ProviderRegistry::instance().loginMethods(id).isEmpty() && pluginEnabled(id);
}

bool PluginCatalog::pluginEnabled(QString id) const {
    if (m_pluginRuntimeProblems.contains(id)) {
        return false;
    }
    for (const auto &value : m_pluginCatalog["accepted"].toArray()) {
        if (value.toObject()["manifest"].toObject()["id"] == id) {
            return true;
        }
    }
    return false;
}

bool ThirdPartyPlugins::prepareRuntime() {
    temporary = std::make_unique<QTemporaryDir>(AppStorage::temporaryDirectory() + "/rhine-music-XXXXXX");
    return temporary->isValid();
}

void ThirdPartyPlugins::startRuntime() {
    const auto &root = catalog.root;
    const auto installedPlugins = catalog.pluginRoot();
    const auto userPlugins = QFileInfo(installedPlugins).isSymLink() ? QString() : installedPlugins;
#if RHINE_MOBILE
    // 移动端由进程内的 Node 运行时执行同一个 worker，路径必须是真实文件系统路径。
    runtime.start(root, temporary->path(),
                  {{"RHINE_USER_PLUGINS", userPlugins},
                   {"RHINE_DISABLED_PLUGINS", catalog.disabledPlugins().join(',')},
                   {"RHINE_CLIENT_VERSION", PluginControl::clientVersion()},
                   {"RHINE_PLATFORM", PluginControl::platform()}});
    return;
#else
    QProcessEnvironment env;
#ifdef Q_OS_WIN
    const auto system = QProcessEnvironment::systemEnvironment();
    for (const auto &name : {"SystemRoot", "WINDIR"}) {
        if (system.contains(name)) {
            env.insert(name, system.value(name));
        }
    }
    env.insert("PATH", system.value("SystemRoot") + "/System32");
    // 上游运行时的用户目录和临时目录也限定在绿色版目录，不继承旧版缓存位置。
    env.insert("RHINE_WINDOWS_SYSTEM_PROXY", "1");
    env.insert("USERPROFILE", AppStorage::dataDirectory());
    env.insert("APPDATA", AppStorage::dataDirectory());
    env.insert("LOCALAPPDATA", AppStorage::dataDirectory());
    env.insert("TEMP", temporary->path());
    env.insert("TMP", temporary->path());
#else
    env.insert("PATH", "/usr/bin:/bin");
#endif
    env.insert("TMPDIR", temporary->path());
    env.insert("LANG", "en_US.UTF-8");
    env.insert("RHINE_USER_PLUGINS", userPlugins);
    env.insert("RHINE_DISABLED_PLUGINS", catalog.disabledPlugins().join(','));
    env.insert("RHINE_CLIENT_VERSION", PluginControl::clientVersion());
    env.insert("RHINE_PLATFORM", PluginControl::platform());
    runtime.setProcessEnvironment(env);
    // 子进程的工作目录改到应用自己的系统临时目录
    runtime.setWorkingDirectory(temporary->path());
    runtime.setStandardErrorFile(BridgeProcess::nullDevice());
    runtime.start(rhineNodeExecutable(root), {root + "/MusicBridge/worker.cjs"});
#endif
}

void ThirdPartyPlugins::restartOnNextRequest() {
    if (runtime.state() != BridgeProcess::NotRunning) {
        runtime.kill();
        runtime.waitForFinished(1000);
    }
}

void ThirdPartyPlugins::stopRuntime() {
    runtime.closeWriteChannel();
    if (runtime.state() != BridgeProcess::NotRunning) {
        runtime.terminate();
        if (!runtime.waitForFinished(2000)) {
            runtime.kill();
            runtime.waitForFinished(2000);
        }
    }
    temporary.reset();
}

QJsonObject ThirdPartyPlugins::environment(const QString &service, const QString &serviceVariant) const {
    const auto dataDir = AppStorage::dataDirectory() + "/plugin-data/" + service;
    QDir().mkpath(dataDir);
    QJsonObject env;
    const auto runtimeEnv = ProviderRegistry::instance().runtimeConfig(service)["env"].toObject();
    for (auto it = runtimeEnv.begin(); it != runtimeEnv.end(); ++it) {
        auto value = it.value().toString();
        value.replace("$variant", serviceVariant);
        value.replace("$dataDir", dataDir);
        env.insert(it.key(), value);
    }
    const auto stored = AppStorage::settings();
    for (const auto &value : ProviderRegistry::instance().pluginSettings(service)) {
        const auto definition = value.toObject();
        const auto id = definition.value("id").toString();
        const auto saved = stored.value("panel/" + PluginSettings::preferenceKey(service, id)).toString();
        env.insert(PluginSettings::envName(definition), PluginSettings::effectiveValue(definition, saved));
    }
    return env;
}

QImage ThirdPartyPlugins::qualityBadge(const QString &provider, const QString &badge) const {
    const auto &root = catalog.root;
    const auto quality = ProviderRegistry::instance().descriptor(provider)["quality"].toObject();
    auto relative = quality["badges"].toObject()[badge].toString();
    if (relative.isEmpty()) {
        relative = "assets/quality/" + badge + ".png";
    }
    if (!PluginPackage::relativePath(relative)) {
        return {};
    }
    const QStringList roots{catalog.pluginRoot() + "/" + provider,
                            root + "/MusicBridge/local-plugins/" + provider};
    QImage image;
    for (const auto &base : roots) {
        image = QImage(base + "/" + relative);
        if (!image.isNull()) {
            break;
        }
    }
    if (image.isNull()) {
        image = QImage(root + "/quality/" + provider + "-" + badge + ".png");
    }
    return image;
}
