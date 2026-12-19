#pragma once

#include <QDir>
#include <QFileInfo>
#include <QStandardPaths>
#include <QString>
#include <QtGlobal>

/**
 * Selects the Node executable shared by the desktop worker and control helper.
 * An explicit override wins, then the bundled runtime, then PATH for
 * development builds and distributions that provide Node as a dependency.
 */
inline QString rhineNodeExecutable(const QString &root) {
    const auto configured = qEnvironmentVariable("RHINE_NODE_EXECUTABLE").trimmed();
    if (!configured.isEmpty()) {
        return configured;
    }
#ifdef Q_OS_WIN
    const auto bundled = QDir(root).absoluteFilePath(QStringLiteral("MusicBridge/node.exe"));
    const auto fallback = QStringLiteral("node.exe");
#else
    const auto bundled = QDir(root).absoluteFilePath(QStringLiteral("MusicBridge/node"));
    const auto fallback = QStringLiteral("node");
#endif
    if (QFileInfo(bundled).isExecutable()) {
        return bundled;
    }
    const auto system = QStandardPaths::findExecutable(fallback);
    return system.isEmpty() ? fallback : system;
}
