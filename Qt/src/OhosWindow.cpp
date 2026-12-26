#include "OhosWindow.h"
#include "Engine.h"
#include <QGuiApplication>
#include <QQuickWindow>
#include <QWindow>
#include <QPointer>

void configureOhosWindow(QWindow *window, Engine *backend) {
    if (!window) return;
    window->show();
    QObject::connect(qGuiApp, &QGuiApplication::applicationStateChanged, backend,
                     [backend, window](Qt::ApplicationState state) {
        const bool active = state == Qt::ApplicationActive;
        backend->setVisible(active);
        // Qt 的 OHOS QPA 把 QWindow::setVisible(false) 解释成
        // context.hideAbility()/minimize。模拟器与部分设备不支持 hideAbility，
        // 调用后会直接退回桌面且无法自动恢复。OHOS 后台由 Engine::setVisible(false)
        // 停止帧调度并调用 trimMemory 即可；保留主窗口表面，回前台时再显式恢复。
        if (active) {
            window->show();
            window->raise();
        } else {
            backend->trimMemory();
        }
    });
}
