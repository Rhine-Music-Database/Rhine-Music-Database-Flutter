#include "AndroidLyricon.h"
#include <QCoreApplication>
#include <QJniObject>
#include <QJsonDocument>
#include <algorithm>
#include <cmath>
#include <jni.h>

namespace {
constexpr auto BridgeClass = "rhine/music/database/lyricon/QtLyriconBridge";
constexpr qsizetype MaxDocumentChars = 512 * 1024;
constexpr qint64 PlaybackUpdateIntervalMs = 150;
}

AndroidLyricon::~AndroidLyricon() {
    if (m_owner > 0) {
        QJniObject::callStaticMethod<void>(BridgeClass, "detach", "(J)V", jlong(m_owner));
    }
}

void AndroidLyricon::setEnabled(bool enabled) {
    if (m_owner <= 0) {
        const QJniObject context(QNativeInterface::QAndroidApplication::context());
        if (!context.isValid()) {
            return;
        }
        m_owner = QJniObject::callStaticMethod<jlong>(
            BridgeClass, "attach", "(Landroid/content/Context;)J", context.object<jobject>());
        if (m_owner <= 0) {
            return;
        }
    }
    if (enabled == m_enabled) {
        return;
    }
    if (!enabled) {
        clearSong();
    }
    QJniObject::callStaticMethod<void>(BridgeClass, "setEnabled", "(JZ)V", jlong(m_owner),
                                       jboolean(enabled));
    m_enabled = enabled;
}

void AndroidLyricon::clearSong() {
    if (m_id.isEmpty()) {
        return;
    }
    QJniObject::callStaticMethod<void>(BridgeClass, "clearSong", "(J)V", jlong(m_owner));
    m_id.clear();
    m_document = {};
    m_positionMs = -1;
    m_playbackUpdate.invalidate();
}

void AndroidLyricon::update(const QString &id, const QString &title, const QString &artist,
                            qint64 durationMs, const QJsonObject &document, double offsetMs,
                            bool playing, qint64 positionMs) {
    if (!m_enabled) {
        return;
    }
    if (id.isEmpty() || durationMs <= 0) {
        clearSong();
        return;
    }
    const bool songChanged = id != m_id || title != m_title || artist != m_artist ||
                             durationMs != m_durationMs || document != m_document || offsetMs != m_offsetMs;
    if (songChanged) {
        QJniObject lyrics;
        if (!document.isEmpty()) {
            auto adjusted = document;
            // Match LyricsController: the bridge shifts line/word times, not the audio clock.
            const double combinedOffsetMs = document["offsetMs"].toDouble() + offsetMs;
            if (std::isfinite(combinedOffsetMs)) {
                adjusted["offsetMs"] = combinedOffsetMs;
                const auto json = QString::fromUtf8(QJsonDocument(adjusted).toJson(QJsonDocument::Compact));
                if (json.size() <= MaxDocumentChars) {
                    lyrics = QJniObject::fromString(json);
                }
            }
        }
        QJniObject::callStaticMethod<void>(
            BridgeClass, "setSong", "(JLjava/lang/String;Ljava/lang/String;Ljava/lang/String;JLjava/lang/String;)V",
            jlong(m_owner), QJniObject::fromString(id).object<jstring>(),
            QJniObject::fromString(title).object<jstring>(), QJniObject::fromString(artist).object<jstring>(),
            jlong(durationMs), lyrics.object<jstring>());
        m_id = id;
        m_title = title;
        m_artist = artist;
        m_durationMs = durationMs;
        m_document = document;
        m_offsetMs = offsetMs;
    }
    positionMs = std::clamp(positionMs, qint64(0), durationMs);
    if (songChanged || playing != m_playing ||
        (positionMs != m_positionMs && (!playing || m_playbackUpdate.hasExpired(PlaybackUpdateIntervalMs)))) {
        QJniObject::callStaticMethod<void>(BridgeClass, "setPlayback", "(JZJ)V", jlong(m_owner),
                                           jboolean(playing), jlong(positionMs));
        m_playing = playing;
        m_positionMs = positionMs;
        m_playbackUpdate.start();
    }
}
