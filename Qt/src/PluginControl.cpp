#include "PluginControl.h"
#include "BridgeProcess.h"
#include "NodeExecutable.h"
#include <QCoreApplication>
#include <QDir>
#include <QEventLoop>
#include <QJsonDocument>
#include <QThread>
#include <QTimer>
#include <QVector>
#include <algorithm>
#include <memory>
#include <utility>

namespace PluginControl {
QString clientVersion() {
#if RHINE_RELEASE_BUILD
    return QStringLiteral(RHINE_VERSION);
#else
    // 开发版不做客户端版本识别，避免未知版本被误判为不兼容。
    return {};
#endif
}

QString platform() {
#if defined(Q_OS_IOS)
    return QStringLiteral("ios");
#elif defined(Q_OS_HARMONY)
    return QStringLiteral("ohos");
#elif defined(Q_OS_MACOS)
    return QStringLiteral("macos");
#elif defined(Q_OS_WIN)
    return QStringLiteral("windows");
#else
    return QStringLiteral("linux");
#endif
}

/** 调用随应用交付的校验器，使用与账号、音乐请求分开的控制通道。 */
void run(QObject *context, const QString &root, QJsonObject request, Reply reply) {
    request.insert("clientVersion", clientVersion());
    request.insert("platform", platform());
    const auto control = request["control"].toString();
    int timeout = 5000;
    if (control == "plugins.validate") {
        timeout = 30000;
    } else if (control == "plugins.initialize") {
        timeout = 8000;
    }
#if RHINE_MOBILE
    BridgeProcess::runPluginControl(context, root, request, timeout, std::move(reply));
#else
    const auto bridge = QDir(root).absoluteFilePath("MusicBridge");
    const auto node = rhineNodeExecutable(root);
    auto *process = new QProcess(context);
    auto *timer = new QTimer(process);
    timer->setSingleShot(true);
    QProcessEnvironment environment;
#ifdef Q_OS_WIN
    const auto system = QProcessEnvironment::systemEnvironment();
    environment.insert("SystemRoot", system.value("SystemRoot"));
    environment.insert("WINDIR", system.value("WINDIR"));
#endif
    process->setProcessEnvironment(environment);
    process->setWorkingDirectory(bridge);
    process->setStandardErrorFile(QProcess::nullDevice());
    auto output = std::make_shared<QByteArray>();
    auto stopReason = std::make_shared<QString>();
    auto callback = std::make_shared<Reply>(std::move(reply));
    const auto finish = [process, timer, callback](QJsonObject result, QString error) {
        if (!*callback) {
            return;
        }
        timer->stop();
        auto done = std::exchange(*callback, {});
        process->deleteLater();
        done(std::move(result), std::move(error));
    };
    QObject::connect(process, &QProcess::started, process, [process, request] {
        process->write(QJsonDocument(request).toJson(QJsonDocument::Compact) + '\n');
        process->closeWriteChannel();
    });
    QObject::connect(process, &QProcess::readyReadStandardOutput, process, [process, output, stopReason] {
        *output += process->readAllStandardOutput();
        if (output->size() > 16 * 1024 * 1024) {
            *stopReason = QStringLiteral("插件校验结果超出大小限制");
            process->kill();
        }
    });
    QObject::connect(process, &QProcess::errorOccurred, process, [finish](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            finish({}, QStringLiteral("无法启动本地插件校验器，请重新安装客户端"));
        }
    });
    QObject::connect(
        process, &QProcess::finished, process,
        [process, output, stopReason, finish](int code, QProcess::ExitStatus status) {
            *output += process->readAllStandardOutput();
            if (!stopReason->isEmpty() || output->size() > 16 * 1024 * 1024) {
                finish({}, stopReason->isEmpty() ? QStringLiteral("插件校验结果超出大小限制") : *stopReason);
                return;
            }
            const auto response = QJsonDocument::fromJson(*output).object();
            if (response["error"].isObject()) {
                finish({}, response["error"].toObject()["message"].toString(QStringLiteral("插件校验失败")));
            } else if (code == 0 && status == QProcess::NormalExit && response["result"].isObject()) {
                finish(response["result"].toObject(), {});
            } else {
                finish({}, QStringLiteral("本地插件校验进程意外退出"));
            }
        });
    QObject::connect(timer, &QTimer::timeout, process, [process, stopReason, finish] {
        *stopReason = QStringLiteral("插件校验超时");
        process->kill();
        finish({}, *stopReason);
    });
    timer->start(timeout);
    process->start(node, {bridge + "/plugin-control-cli.cjs"});
#endif
}

namespace {
int blockingDepth = 0;
quint64 nextBlockingListenerId = 0;
struct BlockingListener {
    quint64 id = 0;
    std::function<void()> callback;
};
QVector<BlockingListener> blockingListeners;

bool isMainThread() {
    const auto *app = QCoreApplication::instance();
    return !app || QThread::currentThread() == app->thread();
}
}

int synchronousBlockingDepth() {
    return blockingDepth;
}

std::function<void()> onSynchronousBlockingCleared(std::function<void()> callback) {
    const auto id = ++nextBlockingListenerId;
    blockingListeners.push_back({id, std::move(callback)});
    return [id] {
        blockingListeners.erase(
            std::remove_if(blockingListeners.begin(), blockingListeners.end(),
                           [id](const BlockingListener &item) { return item.id == id; }),
            blockingListeners.end());
    };
}

BlockingScope::BlockingScope() {
    if (isMainThread()) {
        m_counted = true;
        ++blockingDepth;
    }
}

BlockingScope::~BlockingScope() {
    if (!m_counted) {
        return;
    }
    --blockingDepth;
    if (blockingDepth == 0) {
        const auto snapshot = blockingListeners;
        for (const auto &listener : snapshot) {
            if (listener.callback) {
                listener.callback();
            }
        }
    }
}

QJsonObject runSynchronously(const QString &root, QJsonObject request, QString &error) {
    BlockingScope blocking;
    QEventLoop wait;
    QJsonObject result;
    bool completed = false;
    run(&wait, root, std::move(request), [&](QJsonObject response, QString problem) {
        result = std::move(response);
        error = std::move(problem);
        completed = true;
        wait.quit();
    });
    if (!completed) {
        wait.exec(QEventLoop::ExcludeUserInputEvents);
    }
    return result;
}
}
