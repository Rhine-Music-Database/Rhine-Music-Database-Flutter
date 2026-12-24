#include "AndroidLyricon.h"
#include <QCoreApplication>
#include <QJniObject>
#include <QJsonArray>
#include <QJsonDocument>
#include <algorithm>
#include <cmath>
#include <jni.h>

namespace {
constexpr auto BridgeClass = "rhine/music/database/lyricon/LyriconHost";
constexpr qsizetype MaxDocumentChars = 512 * 1024;
constexpr qint64 PlaybackUpdateIntervalMs = 150;
constexpr qint64 MaxMillis = 2147483647;

QString metadata(const QString &text) {
    if (text.size() <= 512) {
        return text;
    }
    return text.left(text.at(511).isHighSurrogate() ? 511 : 512);
}

// Match the Lite transport: bound complete rows before JNI, never truncate
// JSON or discard an entire document because of an oversized plainText field.
// Both hosts leave sorting, offset projection and Binder limits to LyriconDocument.
QJsonObject timedText(const QJsonObject &source, qsizetype maxChars) {
    const auto text = source.value("text");
    const auto start = source.value("startMs");
    const auto end = source.value("endMs");
    if (!start.isDouble() || !std::isfinite(start.toDouble()) || start.toDouble() < 0 ||
        start.toDouble() > MaxMillis || !text.isString() || text.toString().size() > maxChars) {
        return {};
    }
    QJsonObject row{{"startMs", start}, {"text", text}};
    if (!end.isUndefined() && !end.isNull()) {
        if (!end.isDouble() || !std::isfinite(end.toDouble()) || end.toDouble() <= start.toDouble() ||
            end.toDouble() > MaxMillis) {
            return {};
        }
        row.insert("endMs", end);
    }
    return row;
}

QString lyricDocument(const QJsonObject &document, double offsetMs) {
    const auto timing = document.value("timing").toString();
    const double offset = document.value("offsetMs").toDouble() + offsetMs;
    if (document.value("version").toInt() != 1 || (timing != "line" && timing != "word") ||
        !std::isfinite(offset)) {
        return {};
    }
    const QJsonObject header{{"version", 1}, {"timing", timing}, {"offsetMs", offset}};
    auto json = QString::fromUtf8(QJsonDocument(header).toJson(QJsonDocument::Compact));
    json.chop(1);
    json += QStringLiteral(",\"lines\":[");
    const auto lines = document.value("lines").toArray();
    bool first = true;
    for (qsizetype i = 0; i < std::min<qsizetype>(lines.size(), 5000); ++i) {
        const auto source = lines.at(i).toObject();
        auto row = timedText(source, 512);
        if (row.isEmpty()) {
            continue;
        }
        const auto translation = source.value("translation").toString();
        if (!translation.isEmpty() && translation.size() <= 512) {
            row.insert("translation", translation);
        }
        const auto tokens = source.value("words").toArray();
        if (timing == "word" && !tokens.isEmpty() && tokens.size() <= 96) {
            QJsonArray words;
            for (const auto &token : tokens) {
                const auto word = timedText(token.toObject(), 128);
                if (word.isEmpty()) {
                    break;
                }
                words.append(word);
            }
            if (words.size() == tokens.size()) {
                row.insert("words", words);
            }
        }
        const auto encoded = QString::fromUtf8(QJsonDocument(row).toJson(QJsonDocument::Compact));
        if (json.size() + (first ? 0 : 1) + encoded.size() + 2 > MaxDocumentChars) {
            break;
        }
        if (!first) {
            json += QLatin1Char(',');
        }
        json += encoded;
        first = false;
    }
    return json + QStringLiteral("]}");
}
}

bool AndroidLyricon::isSupported() {
    static const bool supported =
        QJniObject::callStaticMethod<jboolean>(BridgeClass, "isSupported", "()Z") == JNI_TRUE;
    return supported;
}

AndroidLyricon::~AndroidLyricon() {
    if (m_owner > 0) {
        QJniObject::callStaticMethod<void>(BridgeClass, "detach", "(J)V", jlong(m_owner));
    }
}

void AndroidLyricon::setEnabled(bool enabled) {
    if (!isSupported() || enabled == m_enabled) {
        return;
    }
    if (enabled && m_owner <= 0) {
        const QJniObject context(QNativeInterface::QAndroidApplication::context());
        if (!context.isValid()) {
            return;
        }
        m_owner = QJniObject::callStaticMethod<jlong>(
            BridgeClass, "attach", "(Landroid/content/Context;)J", context.object<jobject>());
    }
    if (m_owner <= 0) {
        return;
    }
    if (!enabled) {
        // Detach cancels retries and clears the current sink on its worker.
        QJniObject::callStaticMethod<void>(BridgeClass, "detach", "(J)V", jlong(m_owner));
        m_owner = 0;
        m_enabled = false;
        resetSong();
        return;
    }
    m_enabled = QJniObject::callStaticMethod<jboolean>(BridgeClass, "setEnabled", "(JZ)Z", jlong(m_owner),
                                                       jboolean(true)) == JNI_TRUE;
}

void AndroidLyricon::clearSong() {
    if (m_id.isEmpty() && !m_songUncertain) {
        return;
    }
    if (QJniObject::callStaticMethod<jboolean>(BridgeClass, "clearSong", "(J)Z", jlong(m_owner)) != JNI_TRUE) {
        m_songUncertain = true;
        return;
    }
    resetSong();
}

void AndroidLyricon::resetSong() {
    m_songUncertain = false;
    m_title.clear();
    m_artist.clear();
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
    durationMs = std::min(durationMs, MaxMillis);
    offsetMs = std::isfinite(offsetMs) ? offsetMs : 0.0;
    const bool songChanged = m_songUncertain || id != m_id || title != m_title || artist != m_artist ||
                             durationMs != m_durationMs || document != m_document || offsetMs != m_offsetMs;
    if (songChanged) {
        QJniObject lyrics;
        const auto json = lyricDocument(document, offsetMs);
        if (!json.isEmpty()) {
            lyrics = QJniObject::fromString(json);
        }
        const bool accepted = QJniObject::callStaticMethod<jboolean>(
            BridgeClass, "setSong", "(JLjava/lang/String;Ljava/lang/String;Ljava/lang/String;JLjava/lang/String;)Z",
            jlong(m_owner), QJniObject::fromString(metadata(id)).object<jstring>(),
            QJniObject::fromString(metadata(title)).object<jstring>(),
            QJniObject::fromString(metadata(artist)).object<jstring>(), jlong(durationMs),
            lyrics.object<jstring>()) == JNI_TRUE;
        if (!accepted) {
            // A missing receipt cannot suppress a later A -> B -> A correction.
            m_songUncertain = true;
            return;
        }
        m_songUncertain = false;
        m_positionMs = -1;
        m_playbackUpdate.invalidate();
        m_id = id;
        m_title = title;
        m_artist = artist;
        m_durationMs = durationMs;
        m_document = document;
        m_offsetMs = offsetMs;
    }
    positionMs = std::clamp(positionMs, qint64(0), durationMs);
    if (songChanged || m_positionMs < 0 || playing != m_playing ||
        (positionMs != m_positionMs && (!playing || m_playbackUpdate.hasExpired(PlaybackUpdateIntervalMs)))) {
        if (QJniObject::callStaticMethod<jboolean>(BridgeClass, "setPlayback", "(JZJ)Z", jlong(m_owner),
                                                  jboolean(playing), jlong(positionMs)) != JNI_TRUE) {
            m_positionMs = -1;
            m_playbackUpdate.invalidate();
            return;
        }
        m_playing = playing;
        m_positionMs = positionMs;
        m_playbackUpdate.start();
    }
}
