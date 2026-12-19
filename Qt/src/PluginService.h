#pragma once
#include "BridgeProcess.h"
#include <QCache>
#include <QDeadlineTimer>
#include <QImage>
#include <QJsonArray>
#include <QJsonObject>
#include <QLockFile>
#include <QNetworkAccessManager>
#include <QTemporaryDir>
#include <functional>
#include <memory>

class PlaybackConnection;

class PluginCatalog {
  public:
    PluginCatalog(const QString &root, PlaybackConnection *remote) : root(root), remote(remote) {
    }
    const QString &root;
    bool pluginEnabled(QString id) const;
    bool pluginSupportsLogin(const QString &id) const;
    QJsonObject pluginCatalog() const;
    QString pluginRoot() const;
    QJsonObject pluginControlRequest(const QString &control) const;
    QJsonArray refreshPluginCatalog(bool reloadService = false);
    QString pluginDirectory(const QString &id) const;
    QString pluginProblem(const QString &id) const;
    QString markPluginRuntimeFailure(const QString &id, const QString &reason);
    QJsonArray installedPluginManifests() const;
    bool isOfficial(const QJsonObject &manifest) const {
        const auto id = manifest["id"].toString();
        return !id.isEmpty() && m_officialPlugins.contains(id);
    }
    QStringList disabledPlugins() const;
    bool writeDisabledPlugins(const QStringList &disabled);

  private:
    PlaybackConnection *remote;
    QSet<QString> m_officialPlugins;
    QJsonObject m_pluginCatalog;
    QJsonObject m_pluginRuntimeProblems;
};

// 每个宿主一份安装会话。网络与预览缓存由调用方持有，所有异步回调以会话为上下文。
class PluginInstallSession final : public QObject {
    Q_OBJECT
  public:
    PluginInstallSession(PluginCatalog &catalog, const bool &offline, const QString &provider,
                         QNetworkAccessManager &network, QCache<QString, QImage> &images)
        : catalog(catalog), root(catalog.root), offline(offline), provider(provider), network(network),
          images(images) {
    }
    QJsonArray pluginManagerState() const;
    QJsonObject pluginDetail(QString id) const;
    QJsonObject pluginMarketplaceState() const;
    void checkPluginUpdates();
    void refreshPluginMarketplace();
    QString installMarketplacePlugin(QString id);
    bool pluginUpdateAvailable(QString id) const;
    QString setPluginEnabled(QString id, bool enabled);
    QString rollbackPlugin(QString id);
    QString uninstallPlugin(QString id);
    QString importPluginPackage(const QUrl &url);
    void confirmPluginInstall();
    void cancelPluginInstall();
    bool pluginInstallPending() const {
        return bool(m_pluginStaging);
    }
    void updateMarketplaceComparisons();
    void recover();

  signals:
    void invalidated();
    void reloadRequested();
    void pluginInstallConfirmation(QJsonObject details);
    void pluginInstallFinished(QString error);

  private:
    using TextReply = std::function<void(QString)>;
    PluginCatalog &catalog;
    const QString &root;
    const bool &offline;
    const QString &provider;
    QNetworkAccessManager &network;
    QCache<QString, QImage> &images;
    QJsonObject m_marketComparisons;
    QJsonObject m_preparedPlugin;
    std::unique_ptr<QTemporaryDir> m_pluginStaging;
    std::unique_ptr<QLockFile> m_pluginStageLease;
    QJsonArray marketplacePlugins;
    QString marketplaceStatus;
    QString marketplaceCompatibilityNotice;
    bool marketplaceLoading = false;
    bool marketplaceInstalling = false;
    QString marketplaceInstallId;
    QString marketplaceInstallFile;
    int marketplaceInstallFilesDone = 0;
    int marketplaceInstallFilesTotal = 0;
    qint64 marketplaceInstallBytes = 0;
    qint64 marketplaceInstallFileBytes = 0;
    qint64 marketplaceInstallFileTotal = 0;
    qint64 marketplaceInstallStartedAt = 0;
    qint64 marketplaceInstallLastEmit = 0;
    double marketplaceInstallSpeed = 0;
    double marketplaceInstallProgress = 0;
    void updateMarketplaceInstallProgress(bool force = false);
    QString beginPluginInstall(const QString &id = {});
    void preparePlugin(QString source, QString kind, QString origin, const QJsonObject &expected = {});
    void finishPluginInstall(const QString &error);
    QString marketplaceUrl() const;
    void readMarketplaceJson(const QUrl &url,
                             std::function<void(const QJsonDocument &, const QString &)> done,
                             std::function<bool(const QJsonDocument &)> prefersHistory = {});
    void downloadPluginPackage(const QList<QUrl> &urls, const QString &path, qint64 size,
                               const QByteArray &sha256, bool useMirrors, QDeadlineTimer deadline,
                               TextReply done);
};

class ThirdPartyPlugins {
  public:
    ThirdPartyPlugins(const QString &root, PlaybackConnection *remote, const bool &offline,
                      const QString &provider, QNetworkAccessManager &network,
                      QCache<QString, QImage> &images)
        : catalog(root, remote), installer(catalog, offline, provider, network, images) {
    }
    PluginCatalog catalog;
    PluginInstallSession installer;
    BridgeProcess runtime;
    bool prepareRuntime();
    void startRuntime();
    void restartOnNextRequest();
    void stopRuntime();
    QJsonObject environment(const QString &service, const QString &serviceVariant) const;
    QImage qualityBadge(const QString &provider, const QString &badge) const;

  private:
    std::unique_ptr<QTemporaryDir> temporary;
};
