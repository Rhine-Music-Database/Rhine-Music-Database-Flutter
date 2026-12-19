#pragma once

#include <QString>
#include <QJsonObject>

// 市场列表、本地导入和安装事务共享的包格式约束。
namespace PluginPackage {
inline constexpr qint64 MaxExtractedBytes = 256LL * 1024 * 1024;
inline constexpr qint64 MaxPackageBytes = MaxExtractedBytes + 8LL * 1024 * 1024;
inline constexpr qint64 MaxFileBytes = 64LL * 1024 * 1024;

inline QString badge(const QJsonObject &plugin) {
    return plugin["official"].toBool() ? QStringLiteral("【官方】") : QStringLiteral("【第三方】");
}

bool validId(const QString &id);
bool relativePath(const QString &path);
}
