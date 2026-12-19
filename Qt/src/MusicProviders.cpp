#include "MusicProviders.h"
#include "PlatformFeatures.h"
#include <QJsonDocument>
#include <utility>
#ifdef Q_OS_WIN
#include "PoolTaskGuard.h"
#include "WindowsBridgeProxy.h"
#include <QFutureWatcher>
#include <QtConcurrentRun>
#endif
#include "ProviderRegistry.h"
#if RHINE_SENTRY
#include "SentryTelemetry.h"
#endif

MusicProviders::MusicProviders(const QString &root, PlaybackConnection *remote, const bool &offline,
                               const QString &provider, QNetworkAccessManager &network,
                               QCache<QString, QImage> &images)
    : plugins(root, remote, offline, provider, network, images) {
    if (PlatformFeatures::ExternalPlugins && !remote) {
        plugins.installer.recover();
    }
    loadSources(false);
}

void MusicProviders::loadSources(bool reloadService) {
    if (!PlatformFeatures::ExternalPlugins) {
        ProviderRegistry::instance().load({}, {});
        return;
    }
    const auto verified = plugins.catalog.refreshPluginCatalog(reloadService);
    ProviderRegistry::instance().load(plugins.catalog.root, verified);
#if RHINE_SENTRY
    RhineSentry::pluginVersions();
#endif
}

void MusicProviders::reload() {
    if (!PlatformFeatures::ExternalPlugins) {
        return;
    }
    loadSources(true);
    plugins.installer.updateMarketplaceComparisons();
}

QString MusicProviders::defaultProvider() const {
    auto provider = ProviderRegistry::instance().defaultId();
    if (provider.isEmpty()) {
        // core-only 时 local 也可能在 ids() 中排在最前；默认来源应优先非本地来源。
        provider = ProviderRegistry::instance().fallbackId("local");
    }
    if (provider.isEmpty()) {
        provider = ProviderRegistry::instance().fallbackId();
    }
#ifndef RHINE_APP_STORE
    if (provider.isEmpty()) {
        provider = "siren";
    }
#endif
    return provider;
}

// 按路由隔离插件的缓存、限流和账号范围；provider 由 Registry/路由段解析。
QString MusicProviders::routeProvider(const QString &route) {
    if (route.startsWith("/native/") || route.startsWith("/plugin/")) {
        const auto id = route.section('/', 2, 2);
        return id.isEmpty() ? QStringLiteral("other") : id;
    }
    const auto id = ProviderRegistry::instance().providerForRoute(route);
    return id.isEmpty() ? QStringLiteral("other") : id;
}

void MusicProviders::bind(QObject *owner, Callbacks callbacks) {
    QObject::connect(&plugins.runtime, &BridgeProcess::started, owner,
                     [this, ready = std::move(callbacks.ready)] {
#ifdef Q_OS_WIN
                         ++m_bridgeGeneration;
#endif
                         const auto keys = pending.values();
                         pending.clear();
                         for (const auto &key : keys) {
                             ready(key);
                         }
                     });
    QObject::connect(&plugins.runtime, &BridgeProcess::errorOccurred, owner,
                     [this, reply = callbacks.reply](BridgeProcess::ProcessError error) {
                         if (error != BridgeProcess::FailedToStart) {
                             return;
                         }
                         const auto keys = pending.values();
                         pending.clear();
                         for (const auto &key : keys) {
                             reply(key, {}, QStringLiteral("音乐服务组件缺失，请重新构建应用"));
                         }
                     });
    QObject::connect(&plugins.runtime, &BridgeProcess::readyReadStandardOutput, owner,
                     [this, reply = std::move(callbacks.reply)] {
                         buffer += plugins.runtime.readAllStandardOutput();
                         if (buffer.size() >= 32 * 1024 * 1024) {
                             plugins.runtime.kill();
                             buffer.clear();
                             return;
                         }
                         qsizetype end;
                         while ((end = buffer.indexOf('\n')) >= 0) {
                             const auto line = buffer.left(end);
                             buffer.remove(0, end + 1);
                             const auto response = QJsonDocument::fromJson(line).object();
#ifdef Q_OS_WIN
                             if (response["control"] == QLatin1String("systemProxy.resolve")) {
                                 resolveBridgeProxy(response);
                                 continue;
                             }
#endif
                             const auto id = response["id"].toString();
                             if (pending.contains(id)) {
                                 reply(pending.take(id), response, {});
                             }
                         }
                     });
    QObject::connect(
        &plugins.runtime, &BridgeProcess::finished, owner, [this, stopped = std::move(callbacks.stopped)] {
#ifdef Q_OS_IOS
            const bool disconnected = plugins.runtime.error() == BridgeProcess::TransportDisconnected;
#else
        constexpr bool disconnected = false;
#endif
            const auto keys = pending.values();
            pending.clear();
            buffer.clear();
            for (const auto &key : keys) {
                stopped(key, disconnected);
            }
        });
}

MusicProviders::RequestState MusicProviders::begin(const QString &id, const QString &key) {
#ifdef RHINE_APP_STORE
    // 无音源时不创建临时目录，不让失效请求进入启动队列。
    return RequestState::Failed;
#endif
    const auto state = plugins.runtime.state();
    if (state == BridgeProcess::NotRunning && !plugins.prepareRuntime()) {
        return RequestState::Failed;
    }
    pending.insert(id, key);
    if (state == BridgeProcess::NotRunning) {
        plugins.startRuntime();
        return RequestState::Waiting;
    }
    return state == BridgeProcess::Starting ? RequestState::Waiting : RequestState::Ready;
}

void MusicProviders::send(const QString &service, const QString &variant, QJsonObject envelope) {
    envelope["env"] = plugins.environment(service, variant);
    plugins.runtime.write(QJsonDocument(envelope).toJson(QJsonDocument::Compact) + '\n');
}

void MusicProviders::appendDiagnostics(QJsonObject &values) const {
    values["bridgeState"] = int(plugins.runtime.state());
    values["bridgeError"] = int(plugins.runtime.error());
}

void MusicProviders::shutdown(QObject *owner) {
    QObject::disconnect(&plugins.runtime, nullptr, owner, nullptr);
    plugins.stopRuntime();
    pending.clear();
}

#ifdef Q_OS_WIN
void MusicProviders::resolveBridgeProxy(const QJsonObject &message) {
    const auto id = message["proxyRequestId"].toInteger(-1);
    if (id < 0) {
        return;
    }
    // A PAC lookup can take seconds. Keep both GUI and playback IPC responsive while Windows resolves it.
    auto *watcher = new QFutureWatcher<QJsonObject>(&plugins.runtime);
    QObject::connect(watcher, &QFutureWatcher<QJsonObject>::finished, &plugins.runtime,
                     [this, watcher, id, generation = m_bridgeGeneration] {
                         watcher->deleteLater();
                         if (generation != m_bridgeGeneration ||
                             plugins.runtime.state() != QProcess::Running) {
                             return;
                         }
                         auto reply = watcher->result();
                         reply.insert("control", QStringLiteral("systemProxy.resolved"));
                         reply.insert("proxyRequestId", id);
                         plugins.runtime.write(QJsonDocument(reply).toJson(QJsonDocument::Compact) + '\n');
                     });
    const auto fallback = QJsonObject{{"error", QStringLiteral("proxy.resolve-failed")}};
    watcher->setFuture(QtConcurrent::run(
        [url = QUrl(message["url"].toString(), QUrl::StrictMode), fallback] {
            return Rhine::runPoolTaskValue("system-proxy-resolve",
                [&] { return WindowsBridgeProxy::resolve(url); }, fallback);
        }));
}
#endif
