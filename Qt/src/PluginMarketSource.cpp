#include "PluginMarketSource.h"
#include "PluginMarketRelease.h"
#include "PluginPackage.h"
#include <QCryptographicHash>
#include <QJsonDocument>
#include <QSet>
#include <algorithm>

namespace {
const QString MarketRepository = QStringLiteral("Rhine-Music-Database/Rhine-Plugin-Market");
const QString MarketApi = QStringLiteral("https://api.github.com/repos/") + MarketRepository + "/releases";
const QString MarketDownloads =
    QStringLiteral("https://github.com/") + MarketRepository + "/releases/download/";
const QString MarketProxy = QStringLiteral("https://plugin.mikequ.top");

QList<QUrl> marketMirrors(const QUrl &upstream, const QString &proxyPath) {
    static const QStringList prefixes{
        "https://gh-proxy.org/",     "https://v4.gh-proxy.org/",      "https://v6.gh-proxy.org/",
        "https://cdn.gh-proxy.org/", "https://axisnow.gh-proxy.org/",
    };
    QList<QUrl> urls{upstream};
    for (const auto &prefix : prefixes) {
        urls.append(QUrl(prefix + upstream.toString(QUrl::FullyEncoded)));
    }
    urls.append(QUrl(MarketProxy + proxyPath));
    return urls;
}

struct MarketPackage {
    QString id;
    QString name;
    QString version;
    QString sha256;
    qint64 size;
};

QByteArray readSha256Digest(const QString &value) {
    static const QRegularExpression digest(QStringLiteral(R"(\Asha256:([0-9a-f]{64})\z)"));
    const auto match = digest.match(value);
    return match.hasMatch() ? match.captured(1).toLatin1() : QByteArray();
}

bool isSameMarketSite(const QUrl &index, const QUrl &target) {
    if (index.isLocalFile()) {
        return target.isLocalFile();
    }
    return target.scheme() == "https" && target.host() == index.host() && target.port(443) == index.port(443);
}

MarketPackage readMarketPackage(const QJsonObject &file) {
    // 发布包以 <id>-<SemVer>.rhineplugin 命名，文件名中的下划线表示构建元数据的加号。
    static const QRegularExpression filename(
        QStringLiteral(R"(\A([a-z0-9-]{1,40}?)-((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))"
                       R"((?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:_[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?))"
                       R"(\.rhineplugin\z)"));
    const auto name = file["name"].toString();
    const auto identity = filename.match(name);
    const auto hash = readSha256Digest(file["digest"].toString());
    const auto id = identity.captured(1);
    const auto size = file["size"].toInteger();
    if (!PluginPackage::validId(id) || hash.isEmpty() || size <= 0 || size > PluginPackage::MaxPackageBytes) {
        return {};
    }
    auto version = identity.captured(2);
    version.replace('_', '+');
    return {id, name, version, QString::fromLatin1(hash), size};
}
}

QString PluginMarketSource::defaultUrl() {
    static const QString url = MarketApi + "/latest";
    return url;
}

PluginMarketSource::PluginMarketSource(const QUrl &url)
    : index(url), useMirrors(index == QUrl(defaultUrl())),
      isOfficialMarket(useMirrors || index == QUrl(MarketProxy + "/api/files")) {
}

QUrl PluginMarketSource::historyUrl() const {
    return useMirrors ? QUrl(MarketApi)
                      : index.resolved(QUrl(index.isLocalFile() ? "releases.json" : "releases"));
}

QJsonObject PluginMarketSource::newestCompatible(const QJsonArray &history, const QVersionNumber &client,
                                                 const QVersionNumber &latest) const {
    return PluginMarketRelease::newestCompatible(
        history, client, latest, isOfficialMarket, [this](const QJsonObject &release) {
            return !packages(release["assets"].toArray(), release["tag_name"].toString()).isEmpty();
        });
}

QList<QUrl> PluginMarketSource::releaseUrls(const QUrl &url) {
    if (url == QUrl(defaultUrl())) {
        return marketMirrors(url, "/api/files");
    }
    return url == QUrl(MarketApi) ? marketMirrors(url, "/api/releases") : QList<QUrl>{url};
}

QList<QUrl> PluginMarketSource::downloadUrls(const QString &url) {
    if (!url.startsWith(MarketDownloads)) {
        return {QUrl(url)};
    }
    return marketMirrors(QUrl(url), "/releases/download/" + url.sliced(MarketDownloads.size()));
}

bool PluginMarketSource::hasReleasePackage(const QJsonObject &release) {
    const auto tag = PluginMarketRelease::latestTag(release);
    const auto files = PluginMarketRelease::latestAssets(release).toArray();
    return tag.startsWith('v') && !PluginMarketRelease::version(tag).isNull() &&
           std::any_of(files.begin(), files.end(), [](const QJsonValue &file) {
               return !readMarketPackage(file.toObject()).id.isEmpty();
           });
}

QJsonArray PluginMarketSource::packages(const QJsonArray &files, const QString &tag) const {
    QJsonArray plugins;
    QSet<QString> seen;
    for (const auto &entry : files) {
        const auto file = entry.toObject();
        const auto package = readMarketPackage(file);
        if (package.id.isEmpty() || seen.contains(package.id)) {
            continue;
        }
        QUrl packageUrl;
        if (useMirrors) {
            if (PluginMarketRelease::version(tag).isNull() || !tag.startsWith('v')) {
                continue;
            }
            packageUrl = QUrl(MarketDownloads + tag + "/" + package.name);
        } else {
            const auto download = file["download_url"].toString(file["browser_download_url"].toString());
            packageUrl = index.resolved(QUrl(download));
            const auto releasePath = "/releases/download/" + tag + "/" + package.name;
            if (download.isEmpty() || !packageUrl.isValid() || !isSameMarketSite(index, packageUrl) ||
                !packageUrl.userInfo().isEmpty() || packageUrl.fileName() != package.name ||
                (isOfficialMarket && packageUrl.path() != releasePath)) {
                continue;
            }
        }
        seen.insert(package.id);
        plugins.append(QJsonObject{{"id", package.id},
                                   {"version", package.version},
                                   {"package", QJsonObject{{"url", packageUrl.toString()},
                                                           {"size", package.size},
                                                           {"sha256", package.sha256}}}});
    }
    return plugins;
}

PluginMarketSource::IndexAsset PluginMarketSource::indexAsset(const QJsonArray &files,
                                                              const QString &tag) const {
    for (const auto &entry : files) {
        const auto file = entry.toObject();
        if (file["name"].toString() != "index.json") {
            continue;
        }
        const auto digest = file["digest"];
        const auto sha256 = readSha256Digest(digest.toString());
        // 兼容没有摘要的历史发布。明确提供但损坏的摘要不能降级成无校验读取。
        if (!digest.isUndefined() && !digest.isNull() && sha256.isEmpty()) {
            return {};
        }
        if (useMirrors) {
            if (PluginMarketRelease::version(tag).isNull() || !tag.startsWith('v')) {
                return {};
            }
            const auto path = QStringLiteral("/releases/download/") + tag + "/index.json";
            return {marketMirrors(QUrl(MarketDownloads + tag + "/index.json"), path), sha256};
        }
        const auto download = file["download_url"].toString(file["browser_download_url"].toString());
        const auto assetUrl = index.resolved(QUrl(download));
        const auto releasePath = QStringLiteral("/releases/download/") + tag + "/index.json";
        if (download.isEmpty() || !assetUrl.isValid() || !isSameMarketSite(index, assetUrl) ||
            !assetUrl.userInfo().isEmpty() || assetUrl.fileName() != "index.json" ||
            (isOfficialMarket && assetUrl.path() != releasePath)) {
            return {};
        }
        return {{assetUrl}, sha256};
    }
    return {};
}

QJsonArray PluginMarketSource::parseIndex(const QByteArray &bytes, const QByteArray &expectedHash,
                                          const QString &tag) const {
    if (bytes.isEmpty() ||
        (!expectedHash.isEmpty() &&
         QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex() != expectedHash)) {
        return {};
    }
    const auto document = QJsonDocument::fromJson(bytes);
    static const QRegularExpression sha256Pattern(QStringLiteral(R"(\A[0-9a-f]{64}\z)"));
    QJsonArray plugins;
    QSet<QString> seen;
    const auto releasePrefix = MarketDownloads + tag + "/";
    const auto officialPathPrefix = QStringLiteral("/releases/download/") + tag + "/";
    for (const auto &entry : document.object()["plugins"].toArray()) {
        const auto value = entry.toObject();
        const auto id = value["id"].toString();
        const auto version = value["version"].toString();
        const auto package = value["package"].toObject();
        const auto rawUrl = package["url"].toString();
        const auto size = package["size"].toInteger();
        const auto sha256 = package["sha256"].toString();
        if (!PluginPackage::validId(id) || seen.contains(id) || version.isEmpty() || size <= 0 ||
            size > PluginPackage::MaxPackageBytes || !sha256Pattern.match(sha256).hasMatch()) {
            continue;
        }
        QUrl packageUrl;
        if (useMirrors) {
            if (!rawUrl.startsWith(releasePrefix)) {
                continue;
            }
            packageUrl = QUrl(rawUrl);
            const auto fileName = rawUrl.sliced(releasePrefix.size());
            if (!packageUrl.isValid() || !packageUrl.userInfo().isEmpty() || fileName.isEmpty() ||
                fileName.contains('/') || !fileName.endsWith(".rhineplugin")) {
                continue;
            }
        } else {
            packageUrl = index.resolved(QUrl(rawUrl));
            const auto fileName = packageUrl.fileName();
            if (rawUrl.isEmpty() || !packageUrl.isValid() || !isSameMarketSite(index, packageUrl) ||
                !packageUrl.userInfo().isEmpty() || !fileName.endsWith(".rhineplugin") ||
                (isOfficialMarket && packageUrl.path() != officialPathPrefix + fileName)) {
                continue;
            }
        }
        seen.insert(id);
        const auto displayName = value["name"].toString();
        plugins.append(QJsonObject{
            {"id", id},
            {"name", displayName.isEmpty() ? id : displayName},
            {"publisher", value["publisher"].toString()},
            {"official", isOfficialMarket && value["publisher"] == "Rhine Lab"},
            {"version", version},
            {"package", QJsonObject{{"url", packageUrl.toString()}, {"size", size}, {"sha256", sha256}}}});
    }
    return plugins;
}
