#pragma once
#include "LyricsController.h"
#include "PlaybackQueue.h"
#include "PlaybackReporter.h"
#ifdef Q_OS_ANDROID
#include "AndroidLyricon.h"
#endif
#include <QElapsedTimer>
#include <QString>
#include <memory>
#include <optional>

class MusicPlayer : public QObject {
    Q_OBJECT
  public:
    MusicPlayer(Host *host, MusicApi *api, QObject *parent = nullptr);
    bool enqueue(const QJsonObject &track, bool next = false);
    struct CollectionSource {
        QString key;
        QJsonArray ids;
        bool restart = false;
        /// 来源是一次性视图（搜索 / 发现 / 播放队列）：重启后列不存在，不能当可恢复身份。
        bool temporary = false;
    };
    void play(QJsonObject track, std::optional<QJsonArray> source = std::nullopt,
              std::optional<int> queueIndex = std::nullopt, bool preview = false,
              std::optional<QJsonObject> resume = std::nullopt,
              std::optional<CollectionSource> collection = std::nullopt,
              bool loadPaused = false);
    /// 按完整 ID 顺序补全队列；直接调用时同步补全，独立播放服务运行时交给服务。
    void loadQueue(const QJsonArray &ids, const QJsonArray &known);
    QJsonObject sessionState() const;
    void restoreSessionState(const QJsonObject &saved);
    void tick(double time, bool force = false);
#ifdef RHINE_MUSICKIT
    bool animatingWords() const;
    double lyricFramePosition() const;
#endif
    /// 播放意图：已请求播放或正在播放。缓冲时 requested=true、playing=false，
    /// 按钮图标与点击动作必须按同一意图判断，否则缓冲期间点「暂停」会发出恢复命令。
    bool playIntent() const;
    void toggle();
    void setPaused(bool paused, bool manual = false, bool toggleIntent = false);
    /// 加载中按过暂停：加载完成后要保持暂停，任务栏「暂停加载」靠它判断是否已生效。
    /// 服务模式下暂停意图由服务持有，本地字段不会随快照更新，必须读快照里的
    /// preparingPlayback，否则「暂停加载」永远算不生效。
    bool waitsForPause() const {
        return loading && !isPreparingPlayback();
    }
    void seek(double fraction);
    void volume(double value);
    bool next(int direction = 1, bool ended = false, bool paused = false);
    /// 本地退避 250ms 起翻倍至 4s，与服务端等待取较大值，再向上抖动。
    static int recoveryDelayMs(int attempts, int retryAfterMs = 0);
    /// 60 秒滑动窗口内的重连预算（防触发服务端风控）：窗口内最多 8 次。
    static bool recoveryBudgetAllows(const QVector<qint64> &stamps, qint64 now);
    static bool shouldRecoverProviderFailure(bool recoverable, bool authExpired, bool offline,
                                           const QJsonObject &track, int attempts);
    void remove(int index);
    void clearUpcoming();
    void stop();
    void setQuality(const QString &value);
    void refreshQualityPreference();
    void setMode(const QString &value);
    QString preferredMode() const {
#if RHINE_REHEARSAL
        if (!m_modeBeforeAnalysis.isEmpty()) {
            return m_modeBeforeAnalysis;
        }
#endif
        return mode;
    }
#if RHINE_REHEARSAL
    // A nonempty track arms repeat-one for this analysis job. An empty track
    // releases only that job, even when a later job analyses the same song.
    void setAnalysisRepeat(const QString &job, const QString &track);
    // 服务持有唯一播放意图。非零票据只允许为当前曲目提交一次完整混音。
    QString continuousMix = "off";
    quint64 mixTicket = 0;
    QString mixManifest; // The live service session, never persisted.
    void setContinuousMix(const QString &preset);
    void provideContinuousMix(quint64 ticket, const QString &path);
#endif
    void setAlternative(bool enabled);
    void setPauseAfterCurrentTrack(bool enabled);
    void clearHistory();
    QJsonObject clearPlayHistory();
    void registerStorageOperations(StorageCoordinator &storage);
    void flushPlaybackReport(bool waitForCompletion = false, int timeoutMs = 1500, bool finishActive = false);
    PlaybackReporter &playbackReporter() { return m_reporter; }
    QJsonObject playbackSnapshot() const;
    bool isPreparingPlayback() const;
    void applyPlaybackSnapshot();
    static QVector<QPair<QString, QString>> qualityOptions(const QString &provider);
    static QString localQuality(const QJsonObject &track);
    static QString sourceQuality(const QString &provider, const QJsonObject &audio, bool trial = false);
    QString actualQuality;
    QJsonObject localCovers;
    LyricsController lyrics;
    PlaybackQueue queue;
    QJsonArray history;
    QJsonObject current;
    QJsonObject state;
    bool loading = false;
    bool failed = false;
    bool trial = false;
    bool analysisBlocked = false;
    bool cachedPlayback = false;
    /// 服务快照里的加载意图（服务持有暂停意图时与 loading 不同，只有服务知道）。
    bool preparingPlayback = false;
    /// 是否已经收到服务快照：收到后意图以快照为准，本地 m_resumePosition 不再代表真实状态。
    bool playbackFromService = false;
    QString coverImage;
    QString mode = "all";
    QString status;
    QString quality;
    bool alternative = false;
    bool previewRequested = false;
    bool pauseAfterCurrentTrack = false;
    qint64 sleepStopSerial = 0;
    std::function<void()> onEnd;

  signals:
    void changed();
    void loadingChanged();
    void playbackStarting();
    void trackSelected(QJsonObject track, QString previousTrackIdentity);

  private:
    PlaybackReporter m_reporter;
#ifdef Q_OS_ANDROID
    AndroidLyricon m_lyricon;
    bool m_lyriconSampleReady = false;
    bool m_lyriconTrackEnded = false;
    void syncLyricon();
#endif
    Host *m_host;
    MusicApi *m_api;
    quint64 m_generation = 0;
    qint64 m_endSerial = 0;
    double m_lastPoll = -1;
#ifdef RHINE_MUSICKIT
    QElapsedTimer m_lyricSampleAge;
#endif
    std::optional<double> m_resumePosition;
    double m_pendingMixFraction = -1.;
    bool m_resumePaused = false;
#if RHINE_REHEARSAL
    QString m_analysisRepeatJob, m_modeBeforeAnalysis;
    void clearAnalysisRepeat();
    int m_mixEpoch = 0;
    void waitForContinuousMix(bool reload);
#endif
    bool m_restoringSession = false;
    int m_recoveryAttempts = 0;
    // 60 秒窗口内已花掉的重连时间戳（毫秒）：整张歌单都失败时不让客户端狂刷服务端。
    QVector<qint64> m_recoveryStamps;
    int m_selectionSerial = 0;
#ifdef Q_OS_WIN
    qint64 m_servicePid = 0;
#else
    bool m_receivedSnapshot = false;
#endif
    QString m_remoteCover;
    bool remoteCommand(const QString &method, QJsonObject arguments = {});
    void setLoading(bool value);
    bool tryRecoverPlayback(double position, bool requested, int retryAfterMs = 0);
    MusicApi::Valid valid(quint64 generation);
    void prepare(QJsonObject track, quint64 generation, bool reload = false, bool alreadyPlaying = false,
                 const QJsonObject &adoptedAudio = {}, const QString &previousTrackIdentity = {});
    QString effectivePlaybackQuality() const;
    void finishOnlinePlayback(const QJsonObject &track, const QJsonObject &audio, bool reload = false);
    enum class FailureReason { LocalAccess, LocalLoad, OnlineLoad, Provider, MissingSource, Backend };
    void fail(QString error, FailureReason reason, const QJsonObject &details = {});
#if RHINE_SENTRY
    QString m_playAttemptId;
    QElapsedTimer m_playAttemptClock;
    void reportFailure(FailureReason reason, const QJsonObject &details) const;
#endif
#if defined(Q_OS_MACOS) || defined(Q_OS_IOS) || defined(Q_OS_WIN)
    bool m_appleTransitionsEnabled = false;
    bool m_appleTransitionAttempted = false;
    int m_appleNextIndex = -1;
    quint64 m_appleTransitionRevision = 0;
    int m_appleTransitionEpoch = -1;
    QJsonObject m_appleNextAudio;
    QString m_appleOutgoingKey;
    QString m_appleIncomingKey;
#ifdef RHINE_MUSICKIT
    QJsonArray appleQueue() const;
#endif
    void prepareAppleTransition();
    void invalidateAppleTransition(bool keepSelection = false);
    void commitAppleTransition();
#endif
};
