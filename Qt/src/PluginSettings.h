#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
#include <QStringList>

namespace PluginSettings {
inline QJsonArray normalize(const QJsonArray &raw) {
    QJsonArray result;
    QStringList ids;
    for (const auto &value : raw) {
        const auto source = value.toObject();
        const auto id = source.value("id").toString().trimmed();
        const auto type = source.value("type").toString();
        if (id.isEmpty() || ids.contains(id) || (type != "boolean" && type != "select")) {
            continue;
        }
        ids.append(id);
        QJsonObject definition{{"id", id}, {"type", type},
                               {"label", source.value("label").toString(id)},
                               {"description", source.value("description").toString()}};
        if (!source.value("env").toString().trimmed().isEmpty()) {
            definition["env"] = source.value("env").toString().trimmed();
        }
        if (type == "boolean") {
            bool enabled = false;
            const auto stored = source.value("default");
            if (stored.isBool()) {
                enabled = stored.toBool();
            } else if (stored.isString()) {
                enabled = stored.toString() == "true" || stored.toString() == "1";
            }
            definition["default"] = enabled;
        } else {
            QJsonArray options;
            for (const auto &entry : source.value("options").toArray()) {
                const auto object = entry.toObject();
                const auto optionValue = entry.isString() ? entry.toString() : object.value("value").toString();
                if (optionValue.isEmpty()) {
                    continue;
                }
                options.append(QJsonObject{{"value", optionValue},
                                           {"label", entry.isString() ? optionValue
                                                                      : object.value("label").toString(optionValue)},
                                           {"description", object.value("description").toString()}});
            }
            if (options.isEmpty()) {
                continue;
            }
            const auto wanted = source.value("default").toString();
            QString selected = options.first().toObject().value("value").toString();
            for (const auto &option : options) {
                if (option.toObject().value("value").toString() == wanted) {
                    selected = wanted;
                    break;
                }
            }
            definition["options"] = options;
            definition["default"] = selected;
        }
        result.append(definition);
    }
    return result;
}

inline QString preferenceKey(const QString &provider, const QString &id) {
    return QStringLiteral("plugin-setting-") + provider + '-' + id;
}

inline QString envName(const QJsonObject &definition) {
    const auto explicitName = definition.value("env").toString().trimmed();
    if (!explicitName.isEmpty()) {
        return explicitName;
    }
    auto id = definition.value("id").toString().toUpper();
    for (int index = 0; index < id.size(); ++index) {
        const auto character = id.at(index);
        if (!character.isLetterOrNumber()) {
            id[index] = QChar('_');
        }
    }
    return QStringLiteral("RHINE_SETTING_") + id;
}

inline QString effectiveValue(const QJsonObject &definition, const QString &stored) {
    if (definition.value("type").toString() == "boolean") {
        if (stored == "true" || stored == "1") {
            return QStringLiteral("true");
        }
        if (stored == "false" || stored == "0") {
            return QStringLiteral("false");
        }
        return definition.value("default").toBool() ? QStringLiteral("true") : QStringLiteral("false");
    }
    const auto options = definition.value("options").toArray();
    for (const auto &option : options) {
        if (option.toObject().value("value").toString() == stored) {
            return stored;
        }
    }
    return definition.value("default").toString();
}
}
