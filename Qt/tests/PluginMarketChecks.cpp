#include "PluginMarketSource.h"
#include "PluginInstaller.h"
#include <QDir>
#include <QLockFile>
#include <QTemporaryDir>
#include "PluginPackage.h"
#include <QCryptographicHash>
#include <QDebug>
#include <QJsonDocument>
#include <algorithm>

namespace {
bool check(bool ok, const char *scenario) {
    if (!ok) {
        qCritical() << scenario;
    }
    return ok;
}

bool checkInstallTransaction() {
    QTemporaryDir temporary;
    if (!temporary.isValid()) {
        return false;
    }
    const QDir root(temporary.path());
    const QString candidate = root.filePath(".staging-test/candidate");
    if (!root.mkpath("fixture/old") || !root.mkpath(candidate + "/new")) {
        return false;
    }
    int validations = 0;
    const auto install = [&](const QString &problem) {
        return PluginInstaller::commit(root.path(), "fixture", candidate, [&] {
            ++validations;
            return problem;
        });
    };
    QLockFile otherWindow(root.filePath(".install.lock"));
    if (!otherWindow.tryLock()) {
        return false;
    }
    bool ok = check(!install({}).isEmpty() && validations == 0, "Busy installer must not start validation");
    otherWindow.unlock();
    ok &= check(install("rejected") == "rejected" && validations == 1 && root.exists("fixture/old") &&
                    root.exists(".staging-test/candidate/new") && !root.exists(".backup-fixture"),
                "Rejected candidate must leave installed version intact");
    ok &= check(install({}).isEmpty() && validations == 2 && root.exists("fixture/new") &&
                    root.exists(".backup-fixture/old") && !root.exists("fixture/old") &&
                    !root.exists(".install-transaction.json") && !root.exists(".install.lock"),
                "Successful update must preserve backup and release transaction state");
    ok &= check(root.mkpath(candidate) &&
                    PluginInstaller::commit(
                        root.path(), "fixture", candidate, [] { return QString(); }, true)
                        .isEmpty() &&
                    root.exists(".official-fixture") && root.mkpath(candidate) && install({}).isEmpty() &&
                    !root.exists(".official-fixture"),
                "Local reinstall cannot inherit an official receipt");
    return ok;
}
}

int main() {
    const PluginMarketSource official{QUrl(PluginMarketSource::defaultUrl())};
    const PluginMarketSource custom{QUrl("https://market.example/api/files")};
    const QString name = "fixture-1.2.3-rc.1_build.4.rhineplugin";
    const QString tag = "v2.0.0";
    const QString hash(64, 'a');
    QJsonObject file{{"name", name}, {"size", 42}, {"digest", "sha256:" + hash}, {"download_url", name}};
    const QJsonArray files{file, file};
    const auto entries = official.packages(files, tag);
    const auto item = entries.at(0).toObject();
    const auto package = item["package"].toObject();
    const auto url = package["url"].toString();
    bool ok =
        check(entries.size() == 1 && item["id"] == "fixture" && item["version"] == "1.2.3-rc.1+build.4" &&
                  package["size"] == 42 && package["sha256"] == hash,
              "Release decoding, deduplication and build metadata");
    const auto mirrors = PluginMarketSource::downloadUrls(url);
    ok &= check(mirrors.size() > 1 &&
                    std::all_of(mirrors.begin(), mirrors.end(),
                                [&](const QUrl &mirror) {
                                    return mirror.scheme() == "https" &&
                                           mirror.path().endsWith("/releases/download/" + tag + "/" + name);
                                }),
                "All mirrors must keep the selected release and filename");
    const auto customUrl =
        custom.packages(files, tag).at(0).toObject()["package"].toObject()["url"].toString();
    ok &= check(customUrl == "https://market.example/api/" + name &&
                    PluginMarketSource::downloadUrls(customUrl) == QList<QUrl>{QUrl(customUrl)} &&
                    PluginMarketSource::releaseUrls(custom.historyUrl()) ==
                        QList<QUrl>{QUrl("https://market.example/api/releases")},
                "Custom markets must never fall back to official mirrors");
    file["download_url"] = "https://other.example/" + name;
    ok &= check(custom.packages({file}, tag).isEmpty(), "Cross-origin package rejected");
    file["size"] = PluginPackage::MaxPackageBytes + 1;
    ok &= check(official.packages({file}, tag).isEmpty(), "Oversize package rejected");

    auto registered = item;
    registered["publisher"] = "Rhine Lab";
    const auto parseOfficial = [&](const PluginMarketSource &source) {
        const auto data = QJsonDocument(QJsonObject{{"plugins", QJsonArray{registered}}}).toJson();
        return source.parseIndex(data, {}, tag).at(0).toObject()["official"].toBool();
    };
    ok &= check(parseOfficial(official), "Official index publisher");
    registered["publisher"] = "local-p1";
    registered["official"] = true;
    ok &= check(!parseOfficial(official), "Index cannot supply a trusted flag");
    registered["publisher"] = "Rhine Lab";
    auto customPackage = package;
    customPackage["url"] = customUrl;
    registered["package"] = customPackage;
    ok &= check(!parseOfficial(custom), "Custom markets cannot certify publishers");
    QJsonObject index{{"name", "index.json"}};
    const auto bytes = QJsonDocument(QJsonObject{{"plugins", entries}}).toJson();
    const auto digest = QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex();
    ok &= check(PluginMarketSource::releaseUrls(official.index).size() == 7 &&
                    PluginMarketSource::releaseUrls(official.historyUrl()).size() == 7 &&
                    official.indexAsset({index}, tag).urls.size() == 7,
                "Latest, history and legacy index must retain all seven market sources");
    index["digest"] = "sha256:broken";
    ok &= check(official.indexAsset({index}, tag).urls.isEmpty(),
                "Malformed digest must not disable verification");
    index["digest"] = "sha256:" + QString::fromLatin1(digest);
    const auto asset = official.indexAsset({index}, tag);
    ok &= check(!asset.urls.isEmpty() && asset.sha256 == digest &&
                    official.parseIndex(bytes, asset.sha256, tag).size() == 1 &&
                    official.parseIndex(bytes + " ", asset.sha256, tag).isEmpty() &&
                    official.parseIndex(bytes, asset.sha256, "v1.0.0").isEmpty(),
                "Index must match both digest and selected release");
    ok &= check(PluginPackage::validId("fixture") && !PluginPackage::validId("local") &&
                    !PluginPackage::validId("siren") && !PluginPackage::validId("con") &&
                    PluginPackage::relativePath("icons/logo.png") &&
                    !PluginPackage::relativePath("../icons/logo.png"),
                "Reserved identifiers and relative package paths");
    ok &= checkInstallTransaction();
    return ok ? 0 : 1;
}
