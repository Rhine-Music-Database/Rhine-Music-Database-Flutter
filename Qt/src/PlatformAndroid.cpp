#include "AndroidLyricon.h"
#include "AndroidMediaSession.h"
#include "AppStorage.h"
#include "Host.h"
#include "ProviderRegistry.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJniObject>
#include <QVariantMap>
#include <QtCore/private/qandroidextras_p.h>
#include <functional>
#include <jni.h>

namespace {
/** 凭据落在应用私有目录。Android 的 per-app 沙箱已经隔离了其它应用，
 *  0600 只是把同一 uid 下的其它进程（理论上存在的）也挡在外面。 */
QString credentialPath() {
    return AppStorage::dataDirectory() + "/account.credential";
}

// Flutter 的 legacy shared_preferences 插件把值写在 app 私有的
// FlutterSharedPreferences.xml。Qt 与行动模式都运行在同一 uid 下，直接通过
// Android API 读写这组键即可，不需要再复制一份凭据格式。
QJniObject flutterPreferences() {
    const QJniObject context(QNativeInterface::QAndroidApplication::context());
    if (!context.isValid()) {
        return {};
    }
    const QJniObject name = QJniObject::fromString(QStringLiteral("FlutterSharedPreferences"));
    return context.callObjectMethod(
        "getSharedPreferences",
        "(Ljava/lang/String;I)Landroid/content/SharedPreferences;",
        name.object<jstring>(),
        jint(0));
}

QString flutterPreference(const QString &key) {
    const QJniObject prefs = flutterPreferences();
    if (!prefs.isValid()) {
        return {};
    }
    const QJniObject name = QJniObject::fromString(key);
    return prefs
        .callObjectMethod("getString",
                          "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
                          name.object<jstring>(), static_cast<jstring>(nullptr))
        .toString();
}

bool flutterPreferenceExists(const QString &key) {
    const QJniObject prefs = flutterPreferences();
    if (!prefs.isValid()) {
        return false;
    }
    const QJniObject name = QJniObject::fromString(key);
    return prefs.callMethod<jboolean>(
        "contains", "(Ljava/lang/String;)Z", name.object<jstring>());
}

bool writeFlutterPreference(const QString &key, const QString &value) {
    const QJniObject prefs = flutterPreferences();
    if (!prefs.isValid()) {
        return false;
    }
    const QJniObject editor =
        prefs.callObjectMethod("edit", "()Landroid/content/SharedPreferences$Editor;");
    if (!editor.isValid()) {
        return false;
    }
    const QJniObject name = QJniObject::fromString(key);
    const QJniObject text = QJniObject::fromString(value);
    editor.callObjectMethod(
        "putString",
        "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;",
        name.object<jstring>(), text.object<jstring>());
    return editor.callMethod<jboolean>("commit", "()Z");
}

const auto LyriconFlutterKey = QStringLiteral("flutter.panel/lyricon-enabled");

QJsonObject flutterCookies(const QString &provider) {
    const auto raw =
        flutterPreference(QStringLiteral("flutter.panel/plugin-cookies-") + provider);
    return raw.isEmpty() ? QJsonObject{} : QJsonDocument::fromJson(raw.toUtf8()).object();
}

QJsonObject mergeFlutterCredentials(QJsonObject stored) {
    auto merged = Host::migrateCredential(stored);
    auto providers = merged["providers"].toObject();
    auto settings = AppStorage::settings();
    bool settingsChanged = false;
    for (const auto &provider : ProviderRegistry::instance().ids()) {
        const auto cookieKey =
            QStringLiteral("flutter.panel/plugin-cookies-") + provider;
        if (!flutterPreferenceExists(cookieKey)) {
            continue;
        }
        const auto cookies = flutterCookies(provider);
        if (cookies.isEmpty()) {
            providers.remove(provider);
            settings.remove(QStringLiteral("panel/account-id-") + provider);
            settings.remove(QStringLiteral("panel/welcome-name-") + provider);
            settingsChanged = true;
            continue;
        }
        auto entry = providers.value(provider).toObject();
        entry["cookies"] = cookies;
        providers[provider] = entry;

        const auto account =
            flutterPreference(QStringLiteral("flutter.panel/account-id-") + provider);
        const auto welcome =
            flutterPreference(QStringLiteral("flutter.panel/welcome-name-") + provider);
        if (!account.isEmpty()) {
            settings.setValue(QStringLiteral("panel/account-id-") + provider, account);
            settingsChanged = true;
        }
        if (!welcome.isEmpty()) {
            settings.setValue(QStringLiteral("panel/welcome-name-") + provider, welcome);
            settingsChanged = true;
        }
    }
    merged["version"] = 2;
    merged["providers"] = providers;
    if (settingsChanged) {
        settings.sync();
    }
    return merged;
}

bool mirrorCredentialToFlutter(const QByteArray &bytes, const QString &changedProvider) {
    const auto credentials = Host::storageCredential(QJsonDocument::fromJson(bytes).object());
    const auto providers = credentials["providers"].toObject();
    const auto settings = AppStorage::settings();
    bool ok = true;
    for (const auto &provider : ProviderRegistry::instance().ids()) {
        const auto entry = providers.value(provider).toObject();
        const auto cookies = entry["cookies"].toObject();
        const auto encoded =
            cookies.isEmpty() ? QString()
                              : QString::fromUtf8(QJsonDocument(cookies).toJson(QJsonDocument::Compact));
        ok &= writeFlutterPreference(QStringLiteral("flutter.panel/plugin-cookies-") + provider,
                                     encoded);
        ok &= writeFlutterPreference(
            QStringLiteral("flutter.panel/account-id-") + provider,
            settings.value(QStringLiteral("panel/account-id-") + provider).toString());
        ok &= writeFlutterPreference(
            QStringLiteral("flutter.panel/welcome-name-") + provider,
            settings.value(QStringLiteral("panel/welcome-name-") + provider).toString());
    }
    if (!changedProvider.isEmpty() && !providers.contains(changedProvider)) {
        ok &= writeFlutterPreference(
            QStringLiteral("flutter.panel/plugin-cookies-") + changedProvider, {});
        ok &= writeFlutterPreference(
            QStringLiteral("flutter.panel/account-id-") + changedProvider, {});
        ok &= writeFlutterPreference(
            QStringLiteral("flutter.panel/welcome-name-") + changedProvider, {});
    }
    return ok;
}
}

QString AndroidLyricon::preference() {
    return flutterPreference(LyriconFlutterKey) == QLatin1String("on") ? QStringLiteral("on")
                                                                       : QStringLiteral("off");
}

bool AndroidLyricon::savePreference(const QString &value) {
    return (value == QLatin1String("on") || value == QLatin1String("off")) &&
           writeFlutterPreference(LyriconFlutterKey, value);
}

QByteArray platformCredential() {
    QFile file(credentialPath());
    const auto stored = file.open(QIODevice::ReadOnly)
                            ? QJsonDocument::fromJson(file.readAll()).object()
                            : QJsonObject{};
    return QJsonDocument(mergeFlutterCredentials(stored)).toJson(QJsonDocument::Compact);
}

QString platformSaveCredential(const QByteArray &bytes, const QString &provider) {
    const auto note = QStringLiteral("登录成功，但 Android 凭据当前不可写");
    const auto directory = QFileInfo(credentialPath()).absolutePath();
    if (!QDir().mkpath(directory)) {
        return note;
    }
    QFile file(credentialPath());
    // QFile 在 Android 上等价于 fopen(..., 0666 & ~umask)，umask 通常是 077，
    // 但这里不依赖默认值：写完之后显式收紧一次权限。
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        return note;
    }
    const auto written = file.write(bytes);
    file.close();
    QFile::setPermissions(credentialPath(), QFile::ReadOwner | QFile::WriteOwner);
    if (written != bytes.size()) {
        return note;
    }
    return mirrorCredentialToFlutter(bytes, provider)
               ? QString()
               : QStringLiteral("登录已保存，但行动模式凭据同步失败");
}

void platformDeleteCredential(const QString &provider) {
    QFile::remove(credentialPath());
    if (!mirrorCredentialToFlutter(QByteArrayLiteral(R"({"version":2,"providers":{}})"), provider)) {
        qWarning() << "Android Flutter credential logout sync failed";
    }
}

void platformPlay(const QString &, const QJsonObject &, bool, std::function<void(QString)> done) {
    done(QStringLiteral("Android 仅支持面板内播放"));
}

/**
 * 系统媒体控件（通知栏/锁屏/耳机按键）由 AndroidMediaSession 驱动：
 * Host 注册动作回调，mediaState 每秒上报一次状态，Java 侧的 MediaSession
 * 把耳机/通知栏的命令经同一条通路送回 Host::mediaAction。
 * 动作字符串与 iOS 的 MPRemoteCommandCenter 完全一致（resume/pause/toggle/next/prev）。
 */
void platformMediaCommands(std::function<void(QString)> callback) {
    AndroidMediaSession::setCommandCallback(std::move(callback));
}

void platformMediaInfo(QString title, QString artist, QString album, QVariantMap state,
                       const QString &coverPath) {
    if (title.isEmpty() || state.value("duration").toLongLong() <= 0) {
        // 转待机而非撤岗：前台服务保持运行，防止系统在无播放时回收进程（可随时续播）。
        AndroidMediaSession::stop();
        return;
    }
    AndroidMediaSession::ensureStarted();
    AndroidMediaSession::update(state.value("playing").toBool(), state.value("position").toLongLong(),
                                state.value("duration").toLongLong(), title, artist, album, coverPath);
}
