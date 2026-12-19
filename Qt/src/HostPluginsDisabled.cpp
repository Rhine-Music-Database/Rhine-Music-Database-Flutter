#include "PluginService.h"

// 商店版保留 Host 接口，不链接插件市场、下载和安装流程。
QJsonArray PluginInstallSession::pluginManagerState() const {
    return {};
}

QJsonObject PluginInstallSession::pluginDetail(QString) const {
    return {};
}

QJsonObject PluginInstallSession::pluginMarketplaceState() const {
    return {};
}

void PluginInstallSession::checkPluginUpdates() {
}

void PluginInstallSession::refreshPluginMarketplace() {
}

QString PluginInstallSession::installMarketplacePlugin(QString) {
    return QStringLiteral("此版本不支持外部插件");
}

bool PluginInstallSession::pluginUpdateAvailable(QString) const {
    return false;
}

QString PluginInstallSession::setPluginEnabled(QString, bool) {
    return QStringLiteral("此版本不支持外部插件");
}

QString PluginInstallSession::rollbackPlugin(QString) {
    return QStringLiteral("此版本不支持外部插件");
}

QString PluginInstallSession::uninstallPlugin(QString) {
    return QStringLiteral("此版本不支持外部插件");
}

QString PluginInstallSession::importPluginPackage(const QUrl &) {
    return QStringLiteral("此版本不支持外部插件");
}

void PluginInstallSession::confirmPluginInstall() {
}

void PluginInstallSession::cancelPluginInstall() {
}

void PluginInstallSession::updateMarketplaceComparisons() {
}

void PluginInstallSession::recover() {
}
