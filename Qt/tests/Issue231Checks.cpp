#include "AppStorage.h"
#include "Glyphs.h"
#include "Host.h"
#include "MusicData.h"
#include "MusicLibrary.h"
#include "NativeHud.h"
#include "PluginService.h"
#include "ProviderRegistry.h"

#include <QCache>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QSaveFile>
#include <QScopedValueRollback>
#include <QSet>
#include <QStringList>
#include <QTemporaryDir>
#include <QUrl>

namespace {

bool expect(bool condition, bool &ok, const QString &message) {
    if (!condition) {
        qCritical().noquote() << message;
        ok = false;
    }
    return condition;
}

bool hasAction(const QJsonArray &hits, const QString &action) {
    for (const auto &entry : hits) {
        if (entry.toObject().value("action").toString() == action) {
            return true;
        }
    }
    return false;
}

QStringList ids(const QJsonArray &items) {
    QStringList result;
    for (const auto &value : items) {
        result.append(value.toObject().value("id").toString());
    }
    return result;
}

QStringList ids(const QJsonArray &items, const QString &kind) {
    QStringList result;
    for (const auto &value : items) {
        const auto object = value.toObject();
        if (object.value("kind").toString() == kind) {
            result.append(object.value("id").toString());
        }
    }
    return result;
}

QJsonObject playlist(const QString &id) {
    auto value = MusicData::item("playlist", id, QStringLiteral("歌单 ") + id, QStringLiteral("所有者"));
    value["virtual"] = false;
    value["special"] = false;
    return value;
}

QJsonObject album(const QString &id) {
    auto value = MusicData::item("album", id, QStringLiteral("专辑 ") + id, QStringLiteral("所有者"));
    return value;
}

QJsonObject loadHidden(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return QJsonDocument::fromJson(file.readAll()).object();
}

struct Rig {
    Rig(const QString &root, Glyphs *glyphs, const QJsonObject &content, const QString &providerId,
        const QString &account)
        : host(root, true), music(&host, content), hud(&host, glyphs, &music, {}) {
        music.provider = providerId;
        music.providerVariant.clear();
        music.uid = account;
        music.nickname = account;
        music.hasMore.fill(false);
        music.status.clear();
        hud.reduced = true;
    }
    Host host;
    MusicLibrary music;
    NativeHud hud;
};

QJsonObject fixtureContent(const QString &root) {
    QFile file(root + "/slots.json");
    if (!file.open(QIODevice::ReadOnly)) {
        return {};
    }
    return QJsonDocument::fromJson(file.readAll()).object();
}

void checkPlaylistHiding(const QString &root, Glyphs *glyphs, const QJsonObject &content, bool &ok) {
    const QString hiddenPath = AppStorage::dataDirectory() + "/hidden-playlists.json";
    const auto p1 = playlist("p1");
    const auto p2 = playlist("p2");
    const auto p3 = playlist("p3");
    const auto p4 = playlist("p4");

    {
        Rig a(root, glyphs, content, "local", "alpha");
        a.music.lists[2] = QJsonArray{p1, p2, p3, p4};
        a.music.lists[3] = QJsonArray{playlist("c1"), playlist("c2")};
        a.music.lists[4] = QJsonArray{album("a1")};
        a.music.current = p2;
        const auto staleSession = a.music.sessionState();

        a.music.hidePlaylist(a.music.current);
        expect(ids(a.music.lists[2]) == QStringList{"p1", "p3", "p4"}, ok,
               "Hide playlist did not remove the playlist from my playlists");
        expect(ids(a.music.lists[3]) == QStringList{"c1", "c2"}, ok,
               "Hiding a playlist changed an unrelated collection lane");
        expect(ids(a.music.lists[4]) == QStringList{"a1"}, ok,
               "Hiding a playlist changed the album lane");
        expect(QFile::exists(hiddenPath), ok, "Hiding a playlist did not write hidden-playlists.json");
        const auto document = loadHidden(hiddenPath);
        const auto scope = "local\nalpha";
        const auto records = document.value("scopes").toObject().value(scope).toArray();
        expect(document.value("version").toInt() == 1 && records.size() == 1 &&
                   records.first().toObject().value("id").toString() == "p2",
               ok, "Hidden playlist was not recorded under provider+account scope");

        expect(a.music.restoreSessionState(staleSession) && ids(a.music.lists[2]) == QStringList{"p1", "p3", "p4"},
               ok, "Stale session restore reintroduced a hidden playlist");
        expect(a.music.current.value("id").toString() != "p2", ok,
               "Stale session restore restored a hidden playlist as current");
        expect(a.music.playContext.isEmpty(), ok,
               "Stale session restore left a hidden playlist in play context");

        a.music.directory.reset();
        a.music.enterDirectory(p2);
        expect(!a.music.directory, ok, "Hidden playlist still opened a directory");
        expect(!a.music.openArchiveCollection(p2, false), ok,
               "Hidden playlist still opened an archive collection");
        expect(!a.music.openSearchPlaylistTrack(MusicData::item("song", "s1", "歌曲", "歌手"), "p2"), ok,
               "Hidden playlist still opened a search playlist track");
        a.music.player.current = QJsonObject{{"kind", "song"}, {"id", "sentinel"}};
        a.music.status = "sentinel";
        a.music.playCollection(p2);
        expect(a.music.player.current.value("id").toString() == "sentinel" && a.music.status == "sentinel", ok,
               "Hidden playlist still started playback");

        a.music.lists[2] = QJsonArray{p1, p3, p4};
        a.music.current = QJsonObject{};
        for (const auto &rejected : {playlist(""), playlist("virtual"), playlist("special"),
                                     MusicData::item("song", "s1", "歌曲", "歌手")}) {
            auto candidate = rejected;
            candidate["virtual"] = rejected.value("id").toString() == "virtual";
            candidate["special"] = rejected.value("id").toString() == "special";
            a.music.current = candidate;
            a.music.hidePlaylist(a.music.current);
            expect(ids(a.music.lists[2]) == QStringList{"p1", "p3", "p4"}, ok,
                   "An invalid or special item was accepted for hiding");
        }
        expect(loadHidden(hiddenPath).value("scopes").toObject().value(scope).toArray().size() == 1, ok,
               "Rejected hide attempts polluted the saved hidden-playlist scope");
    }

    {
        Rig search(root, glyphs, content, "local", "search");
        search.music.lists[0] = QJsonArray{p2, album("a1")};
        search.music.lists[2] = QJsonArray{p1, p2};
        search.music.current = p2;
        search.music.hidePlaylist(search.music.current);
        expect(ids(search.music.lists[0]) == QStringList{"a1"}, ok,
               "Hidden playlist remained in search results");
    }

    {
        Rig fresh(root, glyphs, content, "local", "alpha");
        fresh.music.lists[2] = QJsonArray{p1, p3, p4};
        fresh.music.current = p1;
        fresh.hud.action("music:restore-hidden-playlist:" + QString::fromLatin1(QUrl::toPercentEncoding("p2")));
        expect(ids(fresh.music.lists[2]) == QStringList{"p1", "p2", "p3", "p4"}, ok,
               "Persisted hidden playlist was not restored by a fresh music state");
        const auto records = loadHidden(hiddenPath)
                                 .value("scopes").toObject().value("local\nalpha").toArray();
        expect(records.isEmpty(), ok, "Restoring a playlist left its hidden record behind");
        fresh.music.directory.reset();
        fresh.music.enterDirectory(p2);
        expect(fresh.music.directory && fresh.music.directory->item.value("id").toString() == "p2", ok,
               "Restored playlist could not be opened");
        fresh.music.status = "sentinel";
        fresh.music.playCollection(p2);
        expect(fresh.music.status != "sentinel", ok,
               "Restored playlist was still rejected by the play entry");
    }

    {
        {
            Rig p(root, glyphs, content, "local", "beta");
            p.music.lists[2] = QJsonArray{p1, p2};
            p.music.current = p2;
            p.music.hidePlaylist(p.music.current);
            expect(ids(p.music.lists[2]) == QStringList{"p1"}, ok,
                   "Hiding in a second account failed");
        }
        {
            Rig other(root, glyphs, content, "local", "gamma");
            other.music.lists[2] = QJsonArray{p1, p2};
            other.music.current = p2;
            other.hud.action("music:restore-hidden-playlist:p2");
            expect(ids(other.music.lists[2]) == QStringList{"p1", "p2"}, ok,
                   "Another account's restore action changed a different account");
            other.music.hidePlaylist(other.music.current);
            expect(ids(other.music.lists[2]) == QStringList{"p1"}, ok,
                   "Hiding the same playlist in a different account failed");
        }
        {
            Rig siren(root, glyphs, content, "siren", "beta");
            siren.music.lists[2] = QJsonArray{p1, p2};
            siren.music.current = p2;
            siren.music.hidePlaylist(siren.music.current);
            expect(ids(siren.music.lists[2]) == QStringList{"p1"}, ok,
                   "Hiding the same playlist under another provider failed");
        }
        {
            Rig restored(root, glyphs, content, "local", "beta");
            restored.music.lists[2] = QJsonArray{p1};
            restored.music.current = p1;
            const auto betaRecords =
                loadHidden(hiddenPath).value("scopes").toObject().value("local\nbeta").toArray();
            expect(betaRecords.size() == 1 && betaRecords.first().toObject().value("id").toString() == "p2", ok,
                   "The hidden playlist list mixed records from other account scopes");
            restored.hud.action("music:restore-hidden-playlist:p2");
            expect(ids(restored.music.lists[2]) == QStringList{"p1", "p2"}, ok,
                   "Restoring after other scopes hid the playlist failed");
        }
        const auto scopes = loadHidden(hiddenPath).value("scopes").toObject();
        expect(scopes.value("local\nbeta").toArray().isEmpty(), ok,
               "Restoring local/beta did not clear only that scope");
        expect(scopes.value("local\ngamma").toArray().size() == 1 &&
                   scopes.value("siren\nbeta").toArray().size() == 1,
               ok, "Restoring one provider/account changed another hidden-playlist scope");
    }

    {
        Rig empty(root, glyphs, content, "local", "empty");
        empty.music.lists[2] = QJsonArray{};
        empty.music.current = QJsonObject{};
        empty.hud.action("music:restore-hidden-playlist:missing");
        expect(ids(empty.music.lists[2]).isEmpty(), ok,
               "Restoring from an empty hidden list changed the playlist list");
        empty.music.hidePlaylist(empty.music.current);
        expect(empty.music.lists[2].isEmpty(), ok,
               "Hiding with no current playlist changed the empty list");
    }

    {
        Rig order(root, glyphs, content, "local", "order");
        order.music.lists[2] = QJsonArray{p1, p2, p3, p4};
        for (const auto &item : {p1, p3, p2, p4}) {
            order.music.directory.reset();
            order.music.current = item;
            order.music.hidePlaylist(order.music.current);
        }
        expect(order.music.lists[2].isEmpty(), ok,
               "Hiding all playlists did not leave the playlist lane empty");

        order.hud.openModal("saved");
        order.hud.action("music:collection:2");
        const auto rows = order.hud.rows(2);
        QStringList savedIds;
        for (const auto &row : rows) {
            savedIds.append(row.value["id"].toString());
        }
        expect(savedIds == QStringList{"p1", "p2", "p3", "p4"}, ok,
               "My Music lost the original order after hiding every playlist");
        for (const QString &id : {QString("p2"), QString("p4"), QString("p1"), QString("p3")}) {
            order.hud.action("music:restore-hidden-playlist:" +
                             QString::fromLatin1(QUrl::toPercentEncoding(id)));
        }
        expect(ids(order.music.lists[2]) == QStringList{"p1", "p2", "p3", "p4"}, ok,
               "Restoring hidden playlists out of order returned " + ids(order.music.lists[2]).join(',') +
                   " instead of p1,p2,p3,p4");
    }

    {
        Rig single(root, glyphs, content, "local", "single");
        const auto p5 = playlist("p5");
        single.music.lists[2] = QJsonArray{p1, p2, p3, p4, p5};
        for (const auto &item : {p1, p3, p5}) {
            single.music.directory.reset();
            single.music.current = item;
            single.music.hidePlaylist(single.music.current);
        }
        expect(ids(single.music.lists[2]) == QStringList{"p2", "p4"}, ok,
               "Hiding a subset of playlists failed: " + ids(single.music.lists[2]).join(','));
        single.hud.action("music:restore-hidden-playlist:p5");
        expect(ids(single.music.lists[2]) == QStringList{"p2", "p4", "p5"}, ok,
               "Restoring one playlist was displaced by remaining hidden playlists: " +
                   ids(single.music.lists[2]).join(','));
    }

    {
        const QJsonArray staleRecords{
            QJsonObject{{"id", "gone"}, {"title", "已删除"}, {"entries", QJsonArray{}}},
            QJsonObject{{"id", "badEntry"},
                        {"title", "坏条目"},
                        {"entries", QJsonArray{QJsonObject{{"lane", 9},
                                                           {"fullPos", 0},
                                                           {"item", p1}}}}},
        };
        const QJsonObject staleDocument{
            {"version", 1},
            {"scopes", QJsonObject{{"local\nstale", staleRecords}}},
        };
        QSaveFile file(hiddenPath);
        file.open(QIODevice::WriteOnly);
        file.write(QJsonDocument(staleDocument).toJson());
        if (!file.commit()) {
            expect(false, ok, "Could not write stale hidden-playlist records");
        }
        Rig stale(root, glyphs, content, "local", "stale");
        stale.music.lists[2] = QJsonArray{p2};
        stale.music.current = p2;
        stale.hud.action("music:restore-hidden-playlist:gone");
        expect(ids(stale.music.lists[2]) == QStringList{"p2"}, ok,
               "Restoring a stale hidden playlist changed the visible list");
        stale.hud.action("music:restore-hidden-playlist:badEntry");
        expect(ids(stale.music.lists[2]) == QStringList{"p2"}, ok,
               "Restoring a hidden playlist with an invalid lane polluted the visible list");
        expect(loadHidden(hiddenPath).value("scopes").toObject().value("local\nstale").toArray().isEmpty(), ok,
               "Restoring stale hidden records did not persist the cleaned scope");
    }

    const QString malformedPath = hiddenPath + ".malformed";
    {
        QSaveFile file(malformedPath);
        file.open(QIODevice::WriteOnly);
        file.write("{not json");
        (void)file.commit();
        QFile::remove(hiddenPath);
        QFile::copy(malformedPath, hiddenPath);
        QFile::remove(malformedPath);
    }
    {
        Rig invalid(root, glyphs, content, "local", "invalid");
        invalid.music.lists[2] = QJsonArray{p1, p2};
        invalid.music.current = p2;
        invalid.music.hidePlaylist(invalid.music.current);
        expect(ids(invalid.music.lists[2]) == QStringList{"p1"}, ok,
               "Malformed hidden-playlists.json prevented hiding");
        expect(loadHidden(hiddenPath).contains("scopes"), ok,
               "Malformed hidden-playlists.json was not replaced by a valid document");
    }
}

bool checkPluginSettings(const QString &root, bool &ok) {
    QTemporaryDir settingsRoot;
    expect(settingsRoot.isValid(), ok, "Could not create a temporary settings root");
    if (!settingsRoot.isValid()) {
        return false;
    }
    const QJsonArray settings{
        QJsonObject{{"id", "enabled"}, {"type", "boolean"}, {"label", "启用"}, {"env", "FIXTURE_ENABLED"},
                    {"default", false}, {"description", "Boolean switch"}},
        QJsonObject{{"id", "mode"}, {"type", "select"}, {"label", "模式"}, {"env", "FIXTURE_MODE"},
                    {"default", "slow"}, {"options", QJsonArray{"fast", "slow"}}},
        QJsonObject{{"id", "autoName"}, {"type", "boolean"}, {"label", "自动命名"}, {"default", true}},
        QJsonObject{{"id", "enabled"}, {"type", "boolean"}, {"label", "重复项"}, {"default", true}},
        QJsonObject{{"id", "invalid"}, {"type", "number"}, {"label", "非法项"}, {"default", 1}},
    };
    const QJsonObject manifest{
        {"schemaVersion", 2},
        {"id", "fixture"},
        {"display", QJsonObject{{"name", "Fixture"}}},
        {"capabilities", QJsonObject{{"playlistManagement", QJsonObject{{"create", true}}}}},
        {"credentials", QJsonObject{{"variants", QJsonArray{QJsonObject{{"id", "a"}}, QJsonObject{{"id", "b"}}}}}},
        {"settings", settings},
    };
    const QJsonObject legacyManifest{
        {"schemaVersion", 2},
        {"id", "legacy"},
        {"display", QJsonObject{{"name", "Legacy"}}},
        {"capabilities", QJsonObject{}},
    };
    Host host(root, true);
    QScopedValueRollback<bool> online(host.offline, false);
    const QJsonArray verified{QJsonObject{{"manifest", manifest}},
                              QJsonObject{{"manifest", legacyManifest}}};
    ProviderRegistry::instance().load(settingsRoot.path(), verified);
    const auto descriptor = ProviderRegistry::instance().descriptor("fixture");
    const auto normalized = descriptor.value("settings").toArray();
    expect(!normalized.isEmpty(), ok, "Descriptor schema did not carry the manifest settings array");
    expect(!ProviderRegistry::instance().descriptor("legacy").contains("settings"), ok,
           "A plugin without settings declarations did not stay on the legacy behavior");

    MusicLibrary music(&host, fixtureContent(root));
    Glyphs glyphs(root);
    NativeHud hud(&host, &glyphs, &music, {});
    hud.reduced = true;

    bool offline = false;
    QNetworkAccessManager network;
    QCache<QString, QImage> images;
    ThirdPartyPlugins plugins(root, nullptr, offline, "fixture", network, images);
    const auto envDefaultA = plugins.environment("fixture", "a");
    const auto envDefaultB = plugins.environment("fixture", "b");
    expect(envDefaultA.value("FIXTURE_ENABLED") == "false" &&
               envDefaultB.value("FIXTURE_ENABLED") == "false" &&
               envDefaultA.value("FIXTURE_MODE") == "slow" &&
               envDefaultB.value("FIXTURE_MODE") == "slow" &&
               envDefaultA.value("RHINE_SETTING_AUTONAME") == "true" &&
               envDefaultB.value("RHINE_SETTING_AUTONAME") == "true",
           ok, "host.env() did not apply missing plugin setting defaults across credential variants");

    hud.action("plugin-setting:fixture:enabled:true");
    expect(host.preference("plugin-setting-fixture-enabled") == "true", ok,
           "Plugin boolean setting action did not persist true");
    hud.action("plugin-setting:fixture:enabled:invalid");
    expect(host.preference("plugin-setting-fixture-enabled") == "false", ok,
           "Illegal boolean setting value did not fall back to its declared default");
    hud.action("plugin-setting:fixture:mode:fast");
    expect(host.preference("plugin-setting-fixture-mode") == "fast", ok,
           "Plugin select setting action did not persist the selected option");
    hud.action("plugin-setting:fixture:mode:not-an-option");
    expect(host.preference("plugin-setting-fixture-mode") == "slow", ok,
           "Illegal select setting action did not fall back to its declared default");
    host.setPreference("plugin-setting-fixture-mode", "not-an-option");
    expect(host.preference("plugin-setting-fixture-mode") == "not-an-option", ok,
           "Raw preference write was unexpectedly normalized before environment construction");
    expect(plugins.environment("fixture", "b").value("FIXTURE_MODE") == "slow", ok,
           "host.env() did not fall back to the select default for an illegal raw preference");
    const auto beforeUnknown = host.preference("plugin-setting-fixture-enabled");
    hud.action("plugin-setting:unknown:enabled:true");
    expect(host.preference("plugin-setting-fixture-enabled") == beforeUnknown, ok,
           "Unknown provider action corrupted fixture preferences");
    hud.action("plugin-setting:fixture:enabled:false");
    hud.action("plugin-setting:fixture:mode:fast");

    const auto envA = plugins.environment("fixture", "a");
    const auto envB = plugins.environment("fixture", "b");
    expect(envA.value("FIXTURE_ENABLED") == "false" && envB.value("FIXTURE_ENABLED") == "false", ok,
           "host.env() did not receive the persisted boolean plugin setting across credential variants");
    expect(envA.value("FIXTURE_MODE") == "fast" && envB.value("FIXTURE_MODE") == "fast", ok,
           "host.env() did not receive the persisted select plugin setting across credential variants");
    expect(envA.value("RHINE_SETTING_AUTONAME") == "true" &&
               envB.value("RHINE_SETTING_AUTONAME") == "true",
           ok, "host.env() did not apply a missing plugin setting's default or generated env name");
    bool legacySettingInjected = false;
    const auto legacyEnv = plugins.environment("legacy", "a");
    for (auto key = legacyEnv.constBegin(); key != legacyEnv.constEnd(); ++key) {
        if (key.key().startsWith("RHINE_SETTING_")) {
            legacySettingInjected = true;
        }
    }
    expect(!legacySettingInjected, ok, "A plugin without settings declarations received plugin setting env");

    music.provider = "fixture";
    music.providerVariant.clear();
    music.uid = "account";
    music.nickname = "Account";
    music.hasMore.fill(false);
    music.lists[2] = QJsonArray{playlist("p1"), playlist("p2")};
    music.current = playlist("p1");
    const QJsonObject frame{{"mode", "archive"}};
    hud.openModal("saved");
    hud.action("music:collection:2");
    hud.draw(frame, 1920., 1.);
    expect(hasAction(hud.hits, "music:hide-playlist:2:p2"), ok, "Missing personal playlist hide action");
    hud.action("music:hide-playlist:2:p2");
    hud.draw(frame, 1920., 1.);
    expect(ids(music.lists[2]) == QStringList{"p1"} && hud.savedRowCount == 2 &&
               hasAction(hud.hits, "music:restore-hidden-playlist:p2"), ok,
           "Hidden playlist should remain in My Music only");
    {
        QScopedValueRollback<bool> theme(hud.dark);
        QScopedValueRollback<NativeHud::GlassBackend> backend(hud.glassBackend);
        for (const auto &mode : {QString("light"), QString("dark"), QString("glass")}) {
            hud.dark = mode != "light";
            hud.glassBackend = mode == "glass" ? NativeHud::GlassBackend::Frosted : NativeHud::GlassBackend::None;
            auto themed = frame;
            themed["glassCase"] = mode == "glass";
            hud.draw(themed, 1440., 1.);
            const auto hitRect = [&](const QString &action) {
                QRectF result;
                for (const auto &entry : hud.hits) {
                    const auto hit = entry.toObject();
                    if (hit["action"] == action) {
                        result = {hit["x"].toDouble(), hit["y"].toDouble(),
                                  hit["width"].toDouble(), hit["height"].toDouble()};
                    }
                }
                return result;
            };
            const auto hide = hitRect("music:hide-playlist:2:p1");
            const auto restore = hitRect("music:restore-hidden-playlist:p2");
            const auto open = hitRect("music:result:2:0");
            expect(hide.width() >= 44 && hide.height() >= 44 && restore.size() == hide.size() &&
                       restore.left() == hide.left() && restore.top() >= hide.bottom() &&
                       open.left() >= hide.right() && open.width() >= 44 && open.height() >= 44,
                   ok, mode + " playlist controls overlap or are too small");
            bool aligned = false;
            for (const auto &op : hud.commands) {
                const auto command = op.toArray();
                if (command[0] == "text" && command[1].toString().startsWith("ACTION")) {
                    aligned = command[2].toDouble() == hide.left();
                }
            }
            expect(aligned && hasAction(hud.hits, "music:create-playlist"), ok,
                   mode + " action header moved when creation is available");
        }
    }
    hud.query = "p2";
    hud.draw(frame, 1920., 1.);
    expect(hud.savedRowCount == 1 && hasAction(hud.hits, "music:restore-hidden-playlist:p2"), ok,
           "Personal search lost the hidden playlist");
    hud.action("music:restore-hidden-playlist:p2");
    hud.draw(frame, 1920., 1.);
    expect(hasAction(hud.hits, "music:hide-playlist:2:p2") && hasAction(hud.hits, "music:result:2:1"),
           ok, "Restoring a filtered playlist lost its original index");
    hud.query.clear();
    music.lists[3] = QJsonArray{playlist("fav:1"), playlist("fav:2")};
    hud.action("music:collection:3");
    hud.draw(frame, 1920., 1.);
    expect(hasAction(hud.hits, "music:hide-playlist:3:fav%3A1"), ok, "Missing collected playlist action");
    hud.action("music:hide-playlist:3:fav%3A1");
    hud.draw(frame, 1920., 1.);
    expect(hasAction(hud.hits, "music:restore-hidden-playlist:fav%3A1") &&
               hasAction(hud.hits, "music:result:3:0") && hud.savedRowCount == 2, ok,
           "Hidden collected playlist displaced the next playlist action");
    hud.action("music:restore-hidden-playlist:fav%3A1");
    hud.action("music:collection:2");
    hud.draw(frame, 393., 1.);
    hud.action("music:collection:2");
    hud.draw(frame, 393., 1.);
    expect(hasAction(hud.hits, "music:hide-playlist:2:p2"), ok, "Missing compact playlist hide action");
    hud.action("music:hide-playlist:2:p2");
    hud.draw(frame, 393., 1.);
    expect(hasAction(hud.hits, "music:restore-hidden-playlist:p2"), ok, "Missing compact restore action");
    hud.openModal("settings");
    hud.draw(frame, 1920., 1.);
    hud.action("settings:category:sources");
    hud.draw(frame, 1920., 1.);
    expect(hasAction(hud.hits, "plugin-setting:fixture:enabled:true"), ok,
           "Desktop settings did not render a boolean plugin setting action");
    expect(hasAction(hud.hits, "plugin-setting:fixture:mode:fast") &&
               hasAction(hud.hits, "plugin-setting:fixture:mode:slow"),
           ok, "Desktop settings did not render the select plugin setting options");
    expect(hasAction(hud.hits, "music:restore-hidden-playlist:p2"), ok,
           "Desktop settings did not render the hidden playlist restore action");
    hud.draw(frame, 393., 1.);
    expect(hasAction(hud.hits, "plugin-setting:fixture:enabled:true"), ok,
           "Responsive settings did not render a boolean plugin setting action");
    expect(hasAction(hud.hits, "plugin-setting:fixture:mode:fast") &&
               hasAction(hud.hits, "plugin-setting:fixture:mode:slow"),
           ok, "Responsive settings did not render the select plugin setting options");
    if (!hasAction(hud.hits, "music:restore-hidden-playlist:p2")) {
        hud.settingsScroll = hud.settingsScrollMaximum();
        hud.draw(frame, 393., 2.);
    }
    expect(hasAction(hud.hits, "music:restore-hidden-playlist:p2"), ok,
           "Responsive settings did not render the hidden playlist restore action");
    hud.action("music:restore-hidden-playlist:p2");
    expect(ids(music.lists[2]) == QStringList{"p1", "p2"}, ok,
           "Settings restore action did not put the hidden playlist back");
    return true;
}

} // namespace

int main(int argc, char **argv) {
    QGuiApplication application(argc, argv);
    const QString root = application.arguments().value(1);
    if (root.isEmpty()) {
        qCritical() << "Missing resources root";
        return 2;
    }
    QTemporaryDir storage;
    if (!storage.isValid()) {
        qCritical() << "Could not create temporary AppData storage";
        return 2;
    }
    AppStorage::initializePortable(storage.path());
    ProviderRegistry::instance().load(root);
    bool ok = true;
    const auto content = fixtureContent(root);
    {
        Glyphs glyphs(root);
        checkPlaylistHiding(root, &glyphs, content, ok);
    }
    checkPluginSettings(root, ok);
    if (!ok) {
        qCritical() << "Issue 231 checks failed";
        return 1;
    }
    qInfo() << "Issue 231 checks passed";
    return 0;
}
