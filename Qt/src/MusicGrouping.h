#pragma once
#include <QString>
#include <QVector>

namespace MusicGrouping {
struct Mode {
    QString key;
    QString label;
    QString compactLabel;
    bool localOnly = false;
};

inline const QVector<Mode> &allModes() {
    static const QVector<Mode> values{
        {QStringLiteral("none"), QStringLiteral("原序"), QStringLiteral("原序"), false},
        {QStringLiteral("artist"), QStringLiteral("歌手分组"), QStringLiteral("歌手"), false},
        {QStringLiteral("album"), QStringLiteral("专辑分组"), QStringLiteral("专辑"), false},
        {QStringLiteral("year"), QStringLiteral("年份分组"), QStringLiteral("年份"), true},
        {QStringLiteral("genre"), QStringLiteral("流派分组"), QStringLiteral("流派"), true},
        {QStringLiteral("track"), QStringLiteral("音轨号分组"), QStringLiteral("音轨"), true},
        {QStringLiteral("disc"), QStringLiteral("碟号分组"), QStringLiteral("碟号"), true},
    };
    return values;
}

inline QVector<Mode> modes(bool local) {
    if (local) {
        return allModes();
    }
    QVector<Mode> values;
    for (const auto &mode : allModes()) {
        if (!mode.localOnly) {
            values.append(mode);
        }
    }
    return values;
}

inline QString normalize(const QString &key, bool local) {
    for (const auto &mode : modes(local)) {
        if (mode.key == key) {
            return key;
        }
    }
    return QStringLiteral("none");
}

inline QString keyAt(int index, bool local) {
    const auto values = modes(local);
    return index >= 0 && index < values.size() ? values.at(index).key : QStringLiteral("none");
}
}
