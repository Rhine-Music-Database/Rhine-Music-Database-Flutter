#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <functional>

// 仅链接到 Echo 本地测试包。目录在当前会话复用，播放直链逐次获取。
class EchoSiren : public QObject {
  public:
    using Reply = std::function<void(QJsonValue, QString)>;
    void request(QString operation, QJsonArray args, Reply reply);

  private:
    void get(QUrl url, Reply reply, bool lyrics = false);
    void loadCatalog();
    void finishCatalog(QString error);
    QJsonArray songs, albums;
    QHash<QString, QJsonObject> byId;
    QList<std::function<void(QString)>> pending;
    QNetworkAccessManager network;
};
