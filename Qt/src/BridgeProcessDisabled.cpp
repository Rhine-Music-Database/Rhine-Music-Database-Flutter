#include "BridgeProcess.h"

// 无音源构建不链接 NodeMobile。旧请求立即失败，避免调用方等待启动超时。
BridgeProcess::BridgeProcess(QObject *parent) : QObject(parent) {
}

BridgeProcess::~BridgeProcess() = default;

void BridgeProcess::start(const QString &, const QString &, const QJsonObject &) {
    m_error = FailedToStart;
    emit errorOccurred(m_error);
}

void BridgeProcess::runPluginControl(QObject *, const QString &, const QJsonObject &, int, ControlReply reply) {
    reply({}, QStringLiteral("此版本不支持外部插件"));
}

QByteArray BridgeProcess::readAllStandardOutput() {
    return {};
}

bool BridgeProcess::waitForFinished(int) {
    return true;
}

void BridgeProcess::write(const QByteArray &) {
}

void BridgeProcess::kill() {
}

void BridgeProcess::terminate() {
}

void BridgeProcess::closeWriteChannel() {
}

void BridgeProcess::accept(const QJsonObject &) {
}
