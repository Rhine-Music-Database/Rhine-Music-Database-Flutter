#include "Host.h"
#include "AppStorage.h"
#include "PlatformFeatures.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QVariantMap>
#include <functional>

namespace {
QString credentialPath() {
    return AppStorage::dataDirectory() + "/account.credential";
}
}

QByteArray platformCredential() {
    QFile file(credentialPath());
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray{};
}

QString platformSaveCredential(const QByteArray &bytes, const QString &provider) {
    Q_UNUSED(provider)
    const auto directory = QFileInfo(credentialPath()).absolutePath();
    if (!QDir().mkpath(directory)) {
        return QStringLiteral("登录成功，但 HarmonyOS 凭据当前不可写");
    }
    QFile file(credentialPath());
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        return QStringLiteral("登录成功，但 HarmonyOS 凭据当前不可写");
    }
    const auto written = file.write(bytes);
    file.close();
    QFile::setPermissions(credentialPath(), QFile::ReadOwner | QFile::WriteOwner);
    if (written != bytes.size()) {
        return QStringLiteral("登录成功，但 HarmonyOS 凭据当前不可写");
    }
    return {};
}

void platformDeleteCredential(const QString &provider) {
    Q_UNUSED(provider)
    QFile::remove(credentialPath());
}

void platformPlay(const QString &, const QJsonObject &, bool, std::function<void(QString)> done) {
    done(QStringLiteral("HarmonyOS 仅支持面板内播放"));
}

bool platformSaveAppMode(const QString &mode) {
    if (mode != QLatin1String("full") && mode != QLatin1String("lite")) {
        return false;
    }
    // Qt 的 QSettings 与 Flutter 的 data_preferences 在 HarmonyOS 上分别落到
    // preferences/ 与沙箱文件目录的两个命名空间，不能直接当同一张表写。模式切换
    // 使用 filesDir 下的单值握手文件：EntryAbility 启动时由 ArkTS 回填到
    // FlutterSharedPreferences，QSettings 继续只负责 Qt 自己的面板配置。
    // Qt's OHOS QPA sets HOME to the ability filesDir and QStandardPaths uses
    // the Unix XDG implementation. AppLocalDataLocation is
    // "$HOME/.local/share/<org>/<app>", while ArkTS exposes filesDir directly.
    // Derive filesDir from HOME so both sides address the same handshake file.
    const auto filesDir = qEnvironmentVariable("HOME");
    if (filesDir.isEmpty()) {
        return false;
    }
    const auto path = filesDir + "/rhine-mode";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)) {
        return false;
    }
    const auto bytes = mode.toUtf8() + '\n';
    if (file.write(bytes) != bytes.size() || !file.commit()) {
        return false;
    }
    QFile stored(path);
    return stored.open(QIODevice::ReadOnly) &&
           stored.readAll().trimmed() == mode.toUtf8();
}

void platformMediaCommands(std::function<void(QString)>) {
}

void platformMediaInfo(QString, QString, QString, QVariantMap, const QString &) {
}
