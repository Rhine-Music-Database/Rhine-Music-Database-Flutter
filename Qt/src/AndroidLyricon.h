#pragma once

#include <QElapsedTimer>
#include <QJsonObject>
#include <QString>

// One bridge owner per Full-mode player; the embedded scene never attaches.
class AndroidLyricon {
  public:
    static constexpr auto PreferenceKey = "lyricon-enabled";
    static bool isSupported();
    static QString preference();
    static bool savePreference(const QString &value);

    AndroidLyricon() = default;
    ~AndroidLyricon();
    Q_DISABLE_COPY_MOVE(AndroidLyricon)

    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    void clearSong();
    void update(const QString &id, const QString &title, const QString &artist, qint64 durationMs,
                const QJsonObject &document, double offsetMs, bool playing, qint64 positionMs);

  private:
    void resetSong();
    bool m_songUncertain = false;
    qint64 m_owner = 0;
    bool m_enabled = false;
    QString m_id, m_title, m_artist;
    qint64 m_durationMs = 0;
    QJsonObject m_document;
    double m_offsetMs = 0;
    QElapsedTimer m_playbackUpdate;
    qint64 m_positionMs = -1;
    bool m_playing = false;
};
