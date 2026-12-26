#include "Host.h"
#include "AppStorage.h"
#include "PlatformFeatures.h"
#include "AppIdentity.h"
#include <QCoreApplication>
#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QVariantMap>
#include <algorithm>
#include <functional>

#ifdef Q_OS_HARMONY
#include <multimedia/av_session/native_avsession.h>
#endif

namespace {
QString credentialPath() {
    return AppStorage::dataDirectory() + "/account.credential";
}

#ifdef Q_OS_HARMONY
struct OhosSessionState {
    OH_AVSession *session = nullptr;
    bool activated = false;
    std::function<void(QString)> commandSink;
    QString metadataKey;
};

OhosSessionState &sessionState() {
    static OhosSessionState state;
    return state;
}

AVSessionCallback_Result processCommand(AVSession_ControlCommand command) {
    auto &state = sessionState();
    const auto sink = state.commandSink;
    if (!sink) {
        return AVSESSION_CALLBACK_RESULT_FAILURE;
    }
    QString action;
    switch (command) {
    case CONTROL_CMD_PLAY:
        action = QStringLiteral("resume");
        break;
    case CONTROL_CMD_PAUSE:
        action = QStringLiteral("pause");
        break;
    case CONTROL_CMD_STOP:
        action = QStringLiteral("stop");
        break;
    case CONTROL_CMD_PLAY_NEXT:
        action = QStringLiteral("next");
        break;
    case CONTROL_CMD_PLAY_PREVIOUS:
        action = QStringLiteral("prev");
        break;
    default:
        return AVSESSION_CALLBACK_RESULT_FAILURE;
    }
    QMetaObject::invokeMethod(
        QCoreApplication::instance(), [sink, action] { sink(action); }, Qt::QueuedConnection);
    return AVSESSION_CALLBACK_RESULT_SUCCESS;
}

AVSessionCallback_Result onControlCommand(OH_AVSession *, AVSession_ControlCommand command, void *) {
    return processCommand(command);
}

AVSessionCallback_Result onSeekCommand(OH_AVSession *, uint64_t seekTimeMs, void *) {
    auto &state = sessionState();
    const auto sink = state.commandSink;
    if (!sink) {
        return AVSESSION_CALLBACK_RESULT_FAILURE;
    }
    const qint64 clamped = std::max<qint64>(0, static_cast<qint64>(seekTimeMs));
    const QString action = QStringLiteral("rhine.media.SEEK:") + QString::number(clamped);
    QMetaObject::invokeMethod(
        QCoreApplication::instance(), [sink, action] { sink(action); }, Qt::QueuedConnection);
    return AVSESSION_CALLBACK_RESULT_SUCCESS;
}

AVSessionCallback_Result onLoopModeCommand(OH_AVSession *, AVSession_LoopMode mode, void *) {
    auto &state = sessionState();
    const auto sink = state.commandSink;
    if (!sink) {
        return AVSESSION_CALLBACK_RESULT_FAILURE;
    }
    QString action = QStringLiteral("mode:all");
    if (mode == LOOP_MODE_SINGLE) {
        action = QStringLiteral("mode:one");
    } else if (mode == LOOP_MODE_SHUFFLE) {
        action = QStringLiteral("mode:shuffle");
    } else if (mode == LOOP_MODE_SEQUENCE) {
        action = QStringLiteral("mode:off");
    }
    QMetaObject::invokeMethod(
        QCoreApplication::instance(), [sink, action] { sink(action); }, Qt::QueuedConnection);
    return AVSESSION_CALLBACK_RESULT_SUCCESS;
}

bool ensureSession() {
    auto &state = sessionState();
    if (state.session != nullptr) {
        return true;
    }
    const QByteArray bundle(AppIdentity::Id);
    const QByteArray ability("QAbility");
    const auto result = OH_AVSession_Create(SESSION_TYPE_AUDIO, "rhine_media", bundle.constData(),
                                            ability.constData(), &state.session);
    if (result != AV_SESSION_ERR_SUCCESS || state.session == nullptr) {
        qWarning("HarmonyOS AVSession create failed: %d", int(result));
        state.session = nullptr;
        return false;
    }
    OH_AVSession_RegisterCommandCallback(state.session, CONTROL_CMD_PLAY, onControlCommand, nullptr);
    OH_AVSession_RegisterCommandCallback(state.session, CONTROL_CMD_PAUSE, onControlCommand, nullptr);
    OH_AVSession_RegisterCommandCallback(state.session, CONTROL_CMD_STOP, onControlCommand, nullptr);
    OH_AVSession_RegisterCommandCallback(state.session, CONTROL_CMD_PLAY_NEXT, onControlCommand, nullptr);
    OH_AVSession_RegisterCommandCallback(state.session, CONTROL_CMD_PLAY_PREVIOUS, onControlCommand, nullptr);
    OH_AVSession_RegisterSeekCallback(state.session, onSeekCommand, nullptr);
    OH_AVSession_RegisterSetLoopModeCallback(state.session, onLoopModeCommand, nullptr);
    return true;
}

bool activateSession() {
    auto &state = sessionState();
    if (!ensureSession()) {
        return false;
    }
    if (state.activated) {
        return true;
    }
    const auto result = OH_AVSession_Activate(state.session);
    if (result != AV_SESSION_ERR_SUCCESS) {
        qWarning("HarmonyOS AVSession activate failed: %d", int(result));
        return false;
    }
    state.activated = true;
    return true;
}

AVSession_LoopMode loopModeFromState(const QVariantMap &state) {
    const QString mode = state.value(QStringLiteral("mode")).toString();
    if (mode == QLatin1String("shuffle")) {
        return LOOP_MODE_SHUFFLE;
    }
    if (mode == QLatin1String("one")) {
        return LOOP_MODE_SINGLE;
    }
    if (mode == QLatin1String("off")) {
        return LOOP_MODE_SEQUENCE;
    }
    return LOOP_MODE_LIST;
}

void publishMetadata(const QString &title, const QString &artist, const QString &album,
                     const QVariantMap &state, const QString &coverPath) {
    auto &native = sessionState();
    auto &session = native.session;
    if (session == nullptr) {
        return;
    }
    const qint64 durationMs = std::max<qint64>(0, state.value(QStringLiteral("duration")).toLongLong());
    const QString metadataKey = title + QChar(0x1f) + artist + QChar(0x1f) + album +
                                QChar(0x1f) + QString::number(durationMs) + QChar(0x1f) + coverPath;
    if (metadataKey != native.metadataKey) {
        OH_AVMetadataBuilder *builder = nullptr;
        if (OH_AVMetadataBuilder_Create(&builder) != AVMETADATA_SUCCESS || builder == nullptr) {
            return;
        }
        const QByteArray titleBytes = title.toUtf8();
        const QByteArray artistBytes = artist.toUtf8();
        const QByteArray albumBytes = album.toUtf8();
        OH_AVMetadataBuilder_SetAssetId(builder, "rhine.current");
        OH_AVMetadataBuilder_SetTitle(builder, titleBytes.constData());
        OH_AVMetadataBuilder_SetArtist(builder, artistBytes.constData());
        OH_AVMetadataBuilder_SetAlbum(builder, albumBytes.constData());
        OH_AVMetadataBuilder_SetDuration(builder, durationMs);
        if (!coverPath.isEmpty()) {
            // HarmonyOS 沙箱 URI 是 file://<bundleName>/<sandboxPath>；Qt 的
            // QUrl::fromLocalFile 会产出 file:///...，系统媒体中心无法识别。
            const QString uri = coverPath.startsWith(QLatin1String("file://"))
                ? coverPath
                : QStringLiteral("file://") + QString::fromLatin1(AppIdentity::Id) + coverPath;
            const QByteArray coverUri = uri.toUtf8();
            OH_AVMetadataBuilder_SetMediaImageUri(builder, coverUri.constData());
        }
        OH_AVMetadata *metadata = nullptr;
        if (OH_AVMetadataBuilder_GenerateAVMetadata(builder, &metadata) == AVMETADATA_SUCCESS &&
            metadata != nullptr) {
            OH_AVSession_SetAVMetadata(session, metadata);
            OH_AVMetadata_Destroy(metadata);
            native.metadataKey = metadataKey;
        }
        OH_AVMetadataBuilder_Destroy(builder);
    }

    const bool hasMedia = !title.isEmpty() && durationMs > 0;
    const bool playing = state.value(QStringLiteral("playing")).toBool();
    OH_AVSession_SetPlaybackState(session, !hasMedia ? PLAYBACK_STATE_STOPPED
                                           : playing ? PLAYBACK_STATE_PLAYING
                                                     : PLAYBACK_STATE_PAUSED);
    const qint64 positionMs = std::max<qint64>(0, state.value(QStringLiteral("position")).toLongLong());
    AVSession_PlaybackPosition position{
        .elapsedTime = std::min(positionMs, durationMs),
        .updateTime = QDateTime::currentMSecsSinceEpoch(),
    };
    OH_AVSession_SetPlaybackPosition(session, &position);
    OH_AVSession_SetLoopMode(session, loopModeFromState(state));
}

void clearNativeMetadata(OH_AVSession *session) {
    if (session == nullptr) {
        return;
    }
    OH_AVMetadataBuilder *builder = nullptr;
    if (OH_AVMetadataBuilder_Create(&builder) != AVMETADATA_SUCCESS || builder == nullptr) {
        return;
    }
    OH_AVMetadataBuilder_SetAssetId(builder, "rhine.idle");
    OH_AVMetadata *metadata = nullptr;
    if (OH_AVMetadataBuilder_GenerateAVMetadata(builder, &metadata) == AVMETADATA_SUCCESS &&
        metadata != nullptr) {
        OH_AVSession_SetAVMetadata(session, metadata);
        OH_AVMetadata_Destroy(metadata);
    }
    OH_AVMetadataBuilder_Destroy(builder);
    sessionState().metadataKey.clear();
}

void destroySession() {
    auto &state = sessionState();
    if (state.session == nullptr) {
        return;
    }
    clearNativeMetadata(state.session);
    OH_AVSession_SetPlaybackState(state.session, PLAYBACK_STATE_STOPPED);
    AVSession_PlaybackPosition position{
        .elapsedTime = 0,
        .updateTime = QDateTime::currentMSecsSinceEpoch(),
    };
    OH_AVSession_SetPlaybackPosition(state.session, &position);
    if (state.activated) {
        OH_AVSession_Deactivate(state.session);
    }
    OH_AVSession_UnregisterCommandCallback(state.session, CONTROL_CMD_PLAY, onControlCommand);
    OH_AVSession_UnregisterCommandCallback(state.session, CONTROL_CMD_PAUSE, onControlCommand);
    OH_AVSession_UnregisterCommandCallback(state.session, CONTROL_CMD_STOP, onControlCommand);
    OH_AVSession_UnregisterCommandCallback(state.session, CONTROL_CMD_PLAY_NEXT, onControlCommand);
    OH_AVSession_UnregisterCommandCallback(state.session, CONTROL_CMD_PLAY_PREVIOUS, onControlCommand);
    OH_AVSession_UnregisterSeekCallback(state.session, onSeekCommand);
    OH_AVSession_UnregisterSetLoopModeCallback(state.session, onLoopModeCommand);
    OH_AVSession_Destroy(state.session);
    state.session = nullptr;
    state.activated = false;
}
#endif
} // namespace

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
    // 使用数据根下的单值握手文件：EntryAbility 启动时由 ArkTS 回填到
    // FlutterSharedPreferences，QSettings 继续只负责 Qt 自己的偏好文件。
    const auto filesDir = AppStorage::dataDirectory();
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
    return stored.open(QIODevice::ReadOnly) && stored.readAll().trimmed() == mode.toUtf8();
}

void platformMediaCommands(std::function<void(QString)> callback) {
#ifdef Q_OS_HARMONY
    auto &state = sessionState();
    if (!callback) {
        state.commandSink = {};
        destroySession();
        return;
    }
    if (state.session == nullptr) {
        ensureSession();
    }
    state.commandSink = std::move(callback);
#else
    Q_UNUSED(callback)
#endif
}

void platformMediaInfo(QString title, QString artist, QString album, QVariantMap state,
                       const QString &coverPath) {
#ifdef Q_OS_HARMONY
    const qint64 durationMs = state.value(QStringLiteral("duration")).toLongLong();
    if (title.isEmpty() || durationMs <= 0) {
        destroySession();
        return;
    }
    if (!activateSession()) {
        return;
    }
    publishMetadata(title, artist, album, state, coverPath);
#else
    Q_UNUSED(title)
    Q_UNUSED(artist)
    Q_UNUSED(album)
    Q_UNUSED(state)
    Q_UNUSED(coverPath)
#endif
}
