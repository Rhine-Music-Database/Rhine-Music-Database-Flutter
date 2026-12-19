#include "EchoSiren.h"
#include <QCryptographicHash>
#include <QJsonDocument>
#include <QNetworkReply>
#include <QPointer>
#include <QRegularExpression>
#include <QTimer>
#include <algorithm>
#include <utility>

namespace {
const QString api = QStringLiteral("https://monster-siren.hypergryph.com/api/");

bool mediaUrl(const QUrl &url) {
    return url.scheme() == "https" && url.userInfo().isEmpty() && url.port(443) == 443 &&
           (url.host().endsWith(".hycdn.cn") || url.host() == "monster-siren.hypergryph.com");
}

QJsonObject item(const QJsonObject &raw, const QJsonObject &album, const QString &kind) {
    const auto id = raw["cid"].toString();
    auto names = raw["artists"].toArray();
    if (names.isEmpty()) {
        names = album["artistes"].toArray();
    }
    if (names.isEmpty()) {
        names.append("塞壬唱片-MSR");
    }
    QJsonArray artists;
    QStringList labels;
    for (const auto &v : names) {
        const auto name = v.toString().trimmed();
        const auto hash = QCryptographicHash::hash(name.toUtf8(), QCryptographicHash::Sha1).toHex().left(16);
        artists.append(QJsonObject{{"name", name}, {"id", "a" + QString::fromLatin1(hash)}});
        labels.append(name);
    }
    const QUrl cover(album["coverUrl"].toString());
    return {{"provider", "siren"},
            {"kind", kind},
            {"id", id},
            {"key", "siren:" + kind + ":" + id},
            {"title", raw["name"]},
            {"artist", labels.join(" / ")},
            {"artists", artists},
            {"albumID", album["cid"]},
            {"album", album["name"]},
            {"description", raw["intro"].toString()},
            {"cover", mediaUrl(cover) ? cover.toString() : QString()}};
}

QJsonObject lyricDocument(const QString &text) {
    static const QRegularExpression stamp(R"(\[(\d+):(\d{2})(?:\.(\d{1,3}))?\])");
    QList<QJsonObject> lines;
    for (const auto &line : text.split('\n')) {
        auto matches = stamp.globalMatch(line);
        auto words = QString(line).remove(stamp).trimmed();
        while (matches.hasNext() && lines.size() < 5000) {
            const auto m = matches.next();
            const auto ms = (m.captured(1).toDouble() * 60 + m.captured(2).toInt()) * 1000 +
                            m.captured(3).leftJustified(3, '0').toInt();
            lines.append({{"startMs", ms}, {"text", words}});
        }
    }
    std::stable_sort(lines.begin(), lines.end(), [](const auto &a, const auto &b) {
        return a["startMs"].toDouble() < b["startMs"].toDouble();
    });
    QJsonArray result;
    for (const auto &line : lines) {
        result.append(line);
    }
    return {{"version", 1},  {"source", "siren"}, {"timing", lines.isEmpty() ? "none" : "line"},
            {"offsetMs", 0}, {"plainText", text}, {"lines", result}};
}
}

void EchoSiren::get(QUrl url, Reply reply, bool lyrics) {
    QNetworkRequest request(url);
    request.setTransferTimeout(20000);
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::SameOriginRedirectPolicy);
    auto *job = network.get(request);
    connect(job, &QNetworkReply::finished, this, [job, reply = std::move(reply), lyrics] {
        job->deleteLater();
        if (job->error() != QNetworkReply::NoError) {
            return reply({}, job->errorString());
        }
        const auto data = job->readAll();
        if (lyrics) {
            return reply(lyricDocument(QString::fromUtf8(data.left(1000000))), {});
        }
        const auto body = QJsonDocument::fromJson(data).object();
        if (body["code"].toInt(-1) != 0 || body["data"].isUndefined()) {
            return reply({}, QStringLiteral("塞壬唱片返回数据无效"));
        }
        reply(body["data"], {});
    });
}

void EchoSiren::finishCatalog(QString error) {
    QPointer<EchoSiren> owner(this);
    const auto waiting = std::exchange(pending, {});
    for (const auto &done : waiting) {
        if (!owner) {
            return;
        }
        done(error);
    }
}

void EchoSiren::loadCatalog() {
    get(QUrl(api + "albums"), [this](QJsonValue data, QString error) {
        if (!error.isEmpty()) {
            return finishCatalog(error);
        }
        const auto records = data.isArray() ? data.toArray() : data["list"].toArray();
        get(QUrl(api + "songs"), [this, records](QJsonValue data, QString error) {
            if (!error.isEmpty()) {
                return finishCatalog(error);
            }
            QHash<QString, QJsonObject> releases;
            QHash<QString, int> counts;
            for (const auto &record : records) {
                releases.insert(record["cid"].toString(), record.toObject());
            }
            const auto tracks = data.isArray() ? data.toArray() : data["list"].toArray();
            for (const auto &track : tracks) {
                const auto id = track["cid"].toString();
                const auto album = track["albumCid"].toString();
                if (id.isEmpty()) {
                    continue;
                }
                const auto song = item(track.toObject(), releases.value(album), "song");
                songs.append(song);
                byId.insert(id, song);
                ++counts[album];
            }
            if (songs.isEmpty() || records.isEmpty()) {
                songs = {};
                byId.clear();
                return finishCatalog(QStringLiteral("塞壬唱片目录为空"));
            }
            for (const auto &record : records) {
                auto album = item(record.toObject(), record.toObject(), "album");
                album["trackCount"] = counts.value(record["cid"].toString());
                albums.append(album);
            }
            finishCatalog({});
        });
    });
}

void EchoSiren::request(QString operation, QJsonArray args, Reply reply) {
    const auto track = args.at(0).toObject();
    const auto id = track["id"].toString();
    if (operation == "playback" || operation == "lyrics") {
        static const QRegularExpression validId("^[0-9]{1,24}$");
        if (!validId.match(id).hasMatch()) {
            return reply({}, QStringLiteral("无效的曲目编号"));
        }
        get(QUrl(api + "song/" + id),
            [this, operation, reply = std::move(reply)](QJsonValue detail, QString error) {
                if (!error.isEmpty()) {
                    return reply({}, error);
                }
                const bool lyrics = operation == "lyrics";
                const QUrl url(detail[lyrics ? "lyricUrl" : "sourceUrl"].toString());
                if (lyrics && url.isEmpty()) {
                    return reply(QJsonValue::Null, {});
                }
                if (!mediaUrl(url)) {
                    return reply({}, QStringLiteral("塞壬唱片没有可用的资源地址"));
                }
                if (lyrics) {
                    return get(url, reply, true);
                }
                const auto format = url.path().section('.', -1).toLower();
                const bool lossless = QStringList{"wav", "flac", "ape", "alac"}.contains(format);
                reply(QJsonObject{{"url", url.toString(QUrl::FullyEncoded)},
                                  {"format", format},
                                  {"type", format},
                                  {"extName", format},
                                  {"tier", lossless ? "sq" : "hq"},
                                  {"quality", format == "wav" ? "flac" : ""}},
                      {});
            });
        return;
    }
    if (operation != "catalog" && operation != "detail" && operation != "songs") {
        return reply({}, QStringLiteral("测试音源不支持该操作"));
    }
    if (songs.isEmpty()) {
        pending.append([this, operation, args, reply = std::move(reply)](QString error) {
            if (!error.isEmpty()) {
                return reply({}, error);
            }
            request(operation, args, reply);
        });
        if (pending.size() == 1) {
            loadCatalog();
        }
        return;
    }
    QTimer::singleShot(0, this, [this, operation, args, track, id, reply = std::move(reply)] {
        if (operation == "catalog") {
            return reply(QJsonObject{{"songs", songs}, {"albums", albums}}, {});
        }
        QJsonArray tracks, ids;
        if (operation == "songs") {
            for (const auto &value : args.at(0).toArray()) {
                if (byId.contains(value.toString())) {
                    tracks.append(byId.value(value.toString()));
                }
            }
            return reply(tracks, {});
        }
        for (const auto &song : songs) {
            bool match = track["kind"] == "album" && song["albumID"] == id;
            if (track["kind"] == "artist") {
                for (const auto &artist : song["artists"].toArray()) {
                    match |= artist["id"] == id;
                }
            }
            if (match) {
                tracks.append(song);
                ids.append(song["id"]);
            }
        }
        reply(QJsonArray{track["kind"] == "song" ? byId.value(id, track) : track, tracks, ids}, {});
    });
}
