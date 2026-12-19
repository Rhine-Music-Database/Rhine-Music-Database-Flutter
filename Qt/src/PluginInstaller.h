#pragma once

#include <QString>
#include <functional>

namespace PluginInstaller {
QString recover(const QString &pluginRoot);
QString commit(const QString &pluginRoot, const QString &id, const QString &candidate,
               const std::function<QString()> &validate, bool official = false);
}
