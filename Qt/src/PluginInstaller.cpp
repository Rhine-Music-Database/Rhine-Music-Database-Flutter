#include "PluginInstaller.h"
#include "PluginPackage.h"
#include <QDateTime>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLockFile>
#include <QSaveFile>

namespace PluginInstaller {
namespace {
constexpr auto TransactionFile = ".install-transaction.json";

bool directoryExists(const QDir &root, const QString &name) {
    const QFileInfo info(root.filePath(name));
    return info.isDir() && !info.isSymLink();
}

bool removeDirectory(const QDir &root, const QString &name) {
    const QFileInfo info(root.filePath(name));
    return (!info.exists() && !info.isSymLink()) ||
           (info.isDir() && !info.isSymLink() && QDir(info.filePath()).removeRecursively());
}

/** 恢复未完成的插件替换。目录改名成功后，备份保留上一版本。 */
QString recoverTransaction(QDir root) {
    QFile file(root.filePath(TransactionFile));
    if (!file.exists()) {
        return {};
    }
    if (!file.open(QIODevice::ReadOnly) || file.size() > 4096) {
        return QStringLiteral("无法读取插件安装恢复记录");
    }
    const auto journal = QJsonDocument::fromJson(file.readAll()).object();
    file.close();
    const auto id = journal["id"].toString();
    const auto saved = ".previous-" + id;
    const auto backup = ".backup-" + id;
    const bool hadPlugin = journal["hadPlugin"].toBool();
    const bool hadBackup = journal["hadBackup"].toBool();
    if (!PluginPackage::validId(id) || !journal["hadPlugin"].isBool() || !journal["hadBackup"].isBool()) {
        return QStringLiteral("插件安装恢复记录无效");
    }
    if (hadPlugin && !directoryExists(root, id) && directoryExists(root, backup) &&
        (!hadBackup || directoryExists(root, saved)) && !root.rename(backup, id)) {
        return QStringLiteral("无法恢复上一版本插件");
    }
    if (directoryExists(root, saved)) {
        const bool restored =
            directoryExists(root, backup) ? removeDirectory(root, saved) : root.rename(saved, backup);
        if (!restored) {
            return QStringLiteral("无法恢复插件备份");
        }
    }
    return file.remove() ? QString() : QStringLiteral("无法清理插件安装恢复记录");
}
}

QString recover(const QString &pluginRoot) {
    const QDir root(pluginRoot);
    if (!root.exists() || QFileInfo(pluginRoot).isSymLink()) {
        return {};
    }
    // 上次进程异常退出后回收暂存目录，其他实例仍持有的租约继续有效。
    for (const auto &entry :
         root.entryInfoList({".staging-*"}, QDir::Dirs | QDir::Hidden | QDir::NoSymLinks)) {
        const auto lease = entry.filePath() + "/.owner.lock";
        if (!QFileInfo::exists(lease) && entry.lastModified().secsTo(QDateTime::currentDateTime()) < 86400) {
            continue;
        }
        QLockFile owner(lease);
        owner.setStaleLockTime(0);
        if (owner.tryLock()) {
            QDir(entry.filePath()).removeRecursively();
        }
    }
    if (!QFileInfo::exists(root.filePath(TransactionFile))) {
        return {};
    }
    QLockFile lock(root.filePath(".install.lock"));
    return lock.tryLock() ? recoverTransaction(root) : QStringLiteral("另一个窗口正在安装插件");
}

/** 候选目录与目标位于同一文件系统。改名失败时保留现有版本及恢复记录。 */
QString commit(const QString &pluginRoot, const QString &id, const QString &candidate,
               const std::function<QString()> &validate, bool official) {
    QDir root(pluginRoot);
    if (!PluginPackage::validId(id) || QFileInfo(pluginRoot).isSymLink()) {
        return QStringLiteral("插件安装目录无效");
    }
    QLockFile lock(root.filePath(".install.lock"));
    if (!lock.tryLock()) {
        return QStringLiteral("另一个窗口正在安装插件");
    }
    const auto recoveryError = recoverTransaction(root);
    if (!recoveryError.isEmpty()) {
        return recoveryError;
    }
    const auto target = QFileInfo(root.filePath(id));
    const auto backup = ".backup-" + id;
    const auto saved = ".previous-" + id;
    const auto backupInfo = QFileInfo(root.filePath(backup));
    if (target.isSymLink() || backupInfo.isSymLink() || (target.exists() && !target.isDir()) ||
        (backupInfo.exists() && !backupInfo.isDir())) {
        return QStringLiteral("插件安装目录无效");
    }
    const auto validationError = validate();
    if (!validationError.isEmpty()) {
        return validationError;
    }
    const bool hasPlugin = directoryExists(root, id);
    const bool hasBackup = directoryExists(root, backup);
    const auto relativeCandidate = root.relativeFilePath(candidate);
    if (!relativeCandidate.startsWith(".staging-") || !PluginPackage::relativePath(relativeCandidate) ||
        !directoryExists(root, relativeCandidate)) {
        return QStringLiteral("插件暂存目录无效");
    }
    QSaveFile journal(root.filePath(TransactionFile));
    const QJsonObject record{{"id", id}, {"hadPlugin", hasPlugin}, {"hadBackup", hasBackup}};
    const auto bytes = QJsonDocument(record).toJson(QJsonDocument::Compact);
    if (!journal.open(QIODevice::WriteOnly) || journal.write(bytes) != bytes.size() || !journal.commit()) {
        return QStringLiteral("无法记录插件安装事务");
    }
    if ((hasPlugin && hasBackup && !root.rename(backup, saved)) || (hasPlugin && !root.rename(id, backup)) ||
        !root.rename(relativeCandidate, id)) {
        const auto error = recoverTransaction(root);
        return error.isEmpty() ? QStringLiteral("无法替换插件，请关闭占用插件文件的程序后重试") : error;
    }
    // 来源记录位于包外，仅在目录替换成功后更新或清除，避免回滚时把旧官方插件降级为第三方。
    QFile receipt(root.filePath(".official-" + id));
    if (official) {
        QSaveFile recordFile(receipt.fileName());
        const QByteArray marker = QByteArrayLiteral("official");
        if (!recordFile.open(QIODevice::WriteOnly) ||
            recordFile.write(marker) != marker.size() || !recordFile.commit()) {
            qWarning() << "无法保存插件来源，按第三方处理";
            receipt.remove();
        }
    } else if (receipt.exists() && !receipt.remove()) {
        qWarning() << "无法清除旧插件来源记录，可能保留旧官方标识";
    }
    const auto cleanup = recoverTransaction(root);
    if (!cleanup.isEmpty()) {
        qWarning().noquote() << cleanup;
    }
    return {};
}
}
