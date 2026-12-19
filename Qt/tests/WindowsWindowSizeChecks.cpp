#include "AppStorage.h"
#include "WindowsWindowSize.h"

#include <QDebug>
#include <QEventLoop>
#include <QTimer>
#include <QGuiApplication>
#include <QScreen>
#include <QTemporaryDir>
#include <QWindow>
#include <algorithm>
#include <windows.h>

namespace {

// 模拟用户手势的排队路径：PostMessageW 把 WM_* 放进消息队列，
// processEvents 再派发给 Qt 的事件过滤器与窗口过程。
void postMessage(HWND handle, UINT message) {
    PostMessageW(handle, message, 0, 0);
    QCoreApplication::processEvents();
}

// 生产路径：用户拖边缩放走 WindowChrome.qml 的 startSystemResize()，它会进入 Win32
// 模态尺寸循环，系统在循环首尾发 WM_ENTERSIZEMOVE / WM_EXITSIZEMOVE。程序自己调的
// resize()/setGeometry() 不会触发这对消息，这正是被测代码区分两者的依据。
void userResize(QWindow &window, QSize size) {
    const auto handle = reinterpret_cast<HWND>(window.winId());
    postMessage(handle, WM_ENTERSIZEMOVE);
    window.resize(size);
    QCoreApplication::processEvents();
    postMessage(handle, WM_EXITSIZEMOVE);
    QCoreApplication::processEvents();
}

QSize savedSize() {
    return AppStorage::settings().value(QStringLiteral("window/normal-size")).toSize();
}

QPoint savedOffset() {
    return AppStorage::settings().value(QStringLiteral("window/normal-offset")).toPoint();
}

void writePlacement(QSize size, QPoint offset, const QString &screenName) {
    auto settings = AppStorage::settings();
    settings.setValue(QStringLiteral("window/normal-size"), size);
    settings.setValue(QStringLiteral("window/normal-offset"), offset);
    settings.setValue(QStringLiteral("window/normal-screen"), screenName);
    settings.setValue(QStringLiteral("window/maximized"), false);
    settings.sync();
}

// 关窗即落盘；不依赖两次 processEvents() 恰好跑过 300ms 防抖。
void flush(QWindow &window) {
    window.hide();
    window.show();
    QCoreApplication::processEvents();
}

// 复刻 WindowsTaskbar.cpp:173-180：绑定任务栏后给无边框窗补标准边框样式。
void applyTaskbarWindowStyle(QWindow &window) {
    const auto handle = reinterpret_cast<HWND>(window.winId());
    SetWindowLongPtrW(handle, GWL_STYLE,
                      GetWindowLongPtrW(handle, GWL_STYLE) |
                          WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX);
    SetWindowPos(handle, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

bool checkImmediateExitSavesNativeSize(QWindow &prototype) {
    QScreen *screen = prototype.screen();
    if (!screen) {
        qCritical() << "Immediate exit check has no screen";
        return false;
    }
    const auto workArea = screen->availableGeometry();
    const auto startSize = QSize(520, 600);
    writePlacement(startSize, QPoint(0, 0), screen->name());
    QWindow styled;
    styled.setFlags(prototype.flags());
    styled.setMinimumSize(QSize(320, 540));
    styled.setGeometry(QRect(workArea.topLeft() + QPoint(10, 10), startSize));
    styled.show();
    QCoreApplication::processEvents();
    applyTaskbarWindowStyle(styled);
    QCoreApplication::processEvents();
    WindowsWindowSize::track(&styled);
    const auto handle = reinterpret_cast<HWND>(styled.winId());
    const auto gestureStart = WindowsWindowSize::logicalClientSize(styled);
    if (gestureStart != startSize) {
        qCritical() << "Styled test window did not start at the requested logical size:" << gestureStart
                    << startSize << styled.devicePixelRatio();
        styled.hide();
        return false;
    }
    RECT outer{};
    if (!GetWindowRect(handle, &outer)) {
        qCritical() << "Could not read the styled window rect";
        styled.hide();
        return false;
    }
    // 不在 ENTER / SetWindowPos / EXIT 之间处理事件：让 Qt 的 Resize 晚于 EXITSIZEMOVE。
    SendMessageW(handle, WM_ENTERSIZEMOVE, 0, 0);
    SetWindowPos(handle, nullptr, 0, 0, outer.right - outer.left + 80, outer.bottom - outer.top,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    SendMessageW(handle, WM_EXITSIZEMOVE, 0, 0);
    const auto finalSize = WindowsWindowSize::logicalClientSize(styled);
    RECT client{};
    if (!GetClientRect(handle, &client)) {
        qCritical() << "Could not read the client rect after the native resize";
        return false;
    }
    const qreal dpr = styled.devicePixelRatio();
    const QSize expectedSize(qRound((client.right - client.left) / dpr),
                             qRound((client.bottom - client.top) / dpr));
    if (finalSize != expectedSize || finalSize.width() <= gestureStart.width() ||
        finalSize.height() != gestureStart.height()) {
        qCritical() << "Native SetWindowPos did not grow the client width without processing events:"
                    << finalSize << "expected" << expectedSize << "before" << gestureStart << "DPR" << dpr;
        styled.hide();
        return false;
    }
    {
        QEventLoop loop;
        QTimer::singleShot(430, &loop, &QEventLoop::quit);
        loop.exec();
    }
    styled.hide();
    QCoreApplication::processEvents();
    const auto saved = savedSize();
    if (saved != finalSize) {
        qCritical() << "WM_EXITSIZEMOVE without an intervening Qt resize saved the stale size:" << saved
                    << finalSize << "expected" << expectedSize << "before" << gestureStart << "DPR" << dpr;
        return false;
    }
    return true;
}

bool checkCancelledResizeKeepsStoredSize(QWindow &prototype) {
    QScreen *screen = prototype.screen();
    if (!screen) {
        qCritical() << "Cancelled resize check has no screen";
        return false;
    }
    const auto workArea = screen->availableGeometry();
    const auto bigSize = QSize(540, workArea.height() + 200);
    writePlacement(bigSize, QPoint(0, 0), screen->name());
    const auto clamped = WindowsWindowSize::restore(QSize(1280, 720));
    QWindow cancelled;
    cancelled.setFlags(prototype.flags());
    cancelled.setMinimumSize(QSize(320, 540));
    cancelled.setGeometry(QRect(clamped.position.value_or(workArea.topLeft()), clamped.size));
    cancelled.show();
    QCoreApplication::processEvents();
    applyTaskbarWindowStyle(cancelled);
    QCoreApplication::processEvents();
    WindowsWindowSize::track(&cancelled);
    const auto handle = reinterpret_cast<HWND>(cancelled.winId());
    const auto gestureStart = WindowsWindowSize::logicalClientSize(cancelled);
    if (gestureStart != clamped.size) {
        qCritical() << "Clamped styled window did not start at the restored logical size:" << gestureStart
                    << clamped.size << cancelled.devicePixelRatio();
        cancelled.hide();
        return false;
    }
    const auto temporary = QSize(gestureStart.width() + 44, gestureStart.height());
    bool ok = true;
    postMessage(handle, WM_ENTERSIZEMOVE);
    cancelled.resize(temporary);
    QCoreApplication::processEvents();
    {
        QEventLoop loop;
        QTimer::singleShot(400, &loop, &QEventLoop::quit);
        loop.exec();
    }
    if (savedSize() != bigSize) {
        qCritical() << "A temporary resize during a gesture was persisted after the debounce:" << savedSize()
                    << bigSize << temporary;
        ok = false;
    }
    // Esc 取消后系统回到手势开始时的几何，再发 WM_EXITSIZEMOVE。
    cancelled.resize(gestureStart);
    QCoreApplication::processEvents();
    postMessage(handle, WM_EXITSIZEMOVE);
    const auto afterCancel = savedSize();
    if (afterCancel != bigSize) {
        qCritical() << "Cancelling a resize gesture overwrote the saved size:" << afterCancel << bigSize;
        ok = false;
    }
    cancelled.hide();
    return ok;
}

bool checkFreshCancelledResizeKeepsNoSize(QWindow &prototype) {
    QTemporaryDir freshDirectory;
    if (!freshDirectory.isValid() || !AppStorage::initializePortable(freshDirectory.path()).isEmpty()) {
        qCritical() << "Could not isolate the fresh cancelled-resize settings";
        return false;
    }
    QScreen *screen = prototype.screen();
    if (!screen) {
        qCritical() << "Fresh cancelled resize check has no screen";
        return false;
    }
    const auto workArea = screen->availableGeometry();
    const auto startSize = QSize(520, 600).boundedTo(workArea.size()).expandedTo(QSize(320, 540));
    QWindow cancelled;
    cancelled.setFlags(prototype.flags());
    cancelled.setMinimumSize(QSize(320, 540));
    cancelled.setGeometry(QRect(workArea.topLeft() + QPoint(20, 20), startSize));
    cancelled.show();
    QCoreApplication::processEvents();
    applyTaskbarWindowStyle(cancelled);
    QCoreApplication::processEvents();
    WindowsWindowSize::track(&cancelled);
    const auto handle = reinterpret_cast<HWND>(cancelled.winId());
    const auto gestureStart = WindowsWindowSize::logicalClientSize(cancelled);
    if (gestureStart != startSize) {
        qCritical() << "Fresh styled window did not start at the requested logical size:" << gestureStart
                    << startSize << cancelled.devicePixelRatio();
        cancelled.hide();
        return false;
    }
    const auto temporary = QSize(gestureStart.width() + 44, gestureStart.height());
    bool ok = true;
    postMessage(handle, WM_ENTERSIZEMOVE);
    cancelled.resize(temporary);
    QCoreApplication::processEvents();
    {
        QEventLoop loop;
        QTimer::singleShot(400, &loop, &QEventLoop::quit);
        loop.exec();
    }
    if (AppStorage::settings().contains(QStringLiteral("window/normal-size")) || !savedSize().isEmpty()) {
        qCritical() << "A temporary resize on a fresh profile created a saved size before cancel:"
                    << savedSize();
        ok = false;
    }
    cancelled.resize(gestureStart);
    QCoreApplication::processEvents();
    postMessage(handle, WM_EXITSIZEMOVE);
    if (AppStorage::settings().contains(QStringLiteral("window/normal-size")) || !savedSize().isEmpty()) {
        qCritical() << "Cancelling the first resize gesture invented a saved size:" << savedSize();
        ok = false;
    }
    cancelled.hide();
    return ok;
}

} // namespace

bool checkMovedPlacement(QWindow &window, QScreen &target, bool maximized) {
    const auto expected = WindowsWindowSize::fitToWorkArea(window.size(), target.availableGeometry());
    if (maximized) {
        window.showMaximized();
    }
    WindowsWindowSize::moveToScreen(window, target);
    if (!maximized) {
        // Engine restores fullscreen before Qt has delivered the queued move.
        window.showFullScreen();
    }
    QCoreApplication::processEvents();
    window.hide();
    const auto saved = WindowsWindowSize::restore(QSize(1280, 720));
    if (saved.maximized != maximized || saved.size != expected.size() ||
        saved.position != expected.topLeft() ||
        AppStorage::settings().value("window/normal-screen").toString() != target.name()) {
        qCritical() << "Screen switch saved stale placement" << expected << saved.maximized
                    << saved.position.value_or(QPoint()) << saved.size;
        return false;
    }
    return true;
}

int checkScreenSwitch() {
    const auto screens = QGuiApplication::screens();
    if (screens.size() != 2) {
        qCritical() << "Expected two simulated displays";
        return 1;
    }
    QWindow window;
    window.setFlags(Qt::Window | Qt::FramelessWindowHint);
    window.setScreen(screens.first());
    window.setGeometry(QRect(screens.first()->availableGeometry().topLeft(), QSize(1280, 720)));
    window.show();
    QCoreApplication::processEvents();
    for (const bool maximized : {false, true}) {
        for (auto *target : {screens.last(), screens.first()}) {
            if (maximized) {
                window.showMaximized();
            }
            WindowsWindowSize::moveToScreen(window, *target);
            QCoreApplication::processEvents();
            if (window.screen() != target || (window.visibility() == QWindow::Maximized) != maximized) {
                qCritical() << "Screen switch lost the requested state" << target << window.visibility();
                return 1;
            }
            window.showNormal();
            QCoreApplication::processEvents();
            if (window.screen() != target || !target->availableGeometry().contains(window.geometry())) {
                qCritical() << "Restored geometry escaped the target screen" << target << window.geometry();
                return 1;
            }
        }
    }
    if (!AppStorage::settings().allKeys().isEmpty()) {
        qCritical() << "Moving an untracked window changed the saved placement";
        return 1;
    }
    WindowsWindowSize::track(&window);
    return checkMovedPlacement(window, *screens.last(), true) ? 0 : 1;
}
int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    QTemporaryDir directory;
    QTemporaryDir freshDirectory;
    if (!directory.isValid() || !AppStorage::initializePortable(directory.path()).isEmpty()) {
        qCritical() << "Could not isolate window placement settings";
        return 1;
    }
    // 启动尺寸保险：舞台永不超出客户区，不可信的 Qt 几何取保守一侧。
    using namespace WindowsWindowSize;
    bool sizing = true;
    const auto expect = [&sizing](const char *name, const QSize &actual, const QSize &expected) {
        if (actual != expected) {
            qCritical().noquote() << "FAIL: startup sizing" << name << "expected" << expected << "actual"
                                  << actual;
            sizing = false;
        } else {
            qInfo().noquote() << "PASS: startup sizing" << name << expected;
        }
    };
    const auto clamp = [&expect](const char *name, QSize stage, QSize client, QSize expected) {
        expect(name, clampStageToClient(stage, client), expected);
    };
    const auto resolve = [&expect](const char *name, QSize qt, QSize client, qreal dpr, QSize expected) {
        expect(name, resolvedWindowSize(qt, client, dpr), expected);
    };
    clamp("clamp: width overflow", {1920, 1080}, {1600, 900}, {1600, 900});
    clamp("clamp: height overflow", {1600, 1300}, {1600, 900}, {1600, 900});
    clamp("clamp: both overflow", {2000, 1200}, {1600, 900}, {1600, 900});
    clamp("clamp: already fits", {1600, 900}, {1600, 900}, {1600, 900});
    clamp("clamp: client width zero", {1920, 1080}, {0, 900}, {1920, 1080});
    clamp("clamp: client height negative", {1920, 1080}, {1600, -5}, {1920, 1080});
    clamp("clamp: stage zero", {0, 0}, {1600, 900}, {0, 0});
    clamp("clamp: stage negative", {-1, 1080}, {1600, 900}, {-1, 1080});
    clamp("clamp: 3d stage 2880x1620", {2880, 1620}, {1920, 1080}, {1920, 1080});
    resolve("resolve: stale dpr=1.0", {860, 507}, {1290, 760}, 1.0, {860, 507});
    resolve("resolve: consistent dpr=1.5", {860, 507}, {1290, 760}, 1.5, {860, 507});
    resolve("resolve: client lags 3px", {1293, 763}, {1290, 760}, 1.0, {1290, 760});
    resolve("resolve: client empty", {860, 507}, {}, 1.0, {860, 507});
    resolve("resolve: one axis consistent", {1293, 763}, {1293, 760}, 1.0, {1293, 760});
    const auto grownClient = logicalClientSizeFromPixels({1080, 840}, {800, 600}, 1.2, 1.5, 0.8);
    expect("native client: Qt geometry lags at effective DPR 1.2", grownClient, {900, 700});
    resolve("resolve: growing native client must not shrink the stage", {800, 600}, grownClient, 1.2, {800, 600});
    expect("native client: startup Qt DPR has not caught up",
           logicalClientSizeFromPixels({1080, 840}, {800, 600}, 1., 1.5, 0.8), {900, 700});
    expect("native client: startup without scale override",
           logicalClientSizeFromPixels({1350, 1050}, {800, 600}, 1., 1.5, 0.), {900, 700});
    if (!sizing) {
        return 1;
    }
    if (app.arguments().contains("--screen-switch")) {
        return checkScreenSwitch();
    }

    QWindow window;
    if (WindowsWindowSize::fitToWorkArea({1280, 720}, {1920, -420, 1080, 1872}) !=
            QRect(1920, 156, 1080, 720) ||
        WindowsWindowSize::fitToWorkArea({720, 1280}, {-1707, 0, 1707, 912}) != QRect(-1214, 0, 720, 912) ||
        WindowsWindowSize::fitToWorkArea({360, 600}, {1920, -420, 1080, 1872}, QPoint(950, -12)) !=
            QRect(2640, -420, 360, 600)) {
        qCritical() << "Cross-screen bounds must account for negative origins and the taskbar";
        return 1;
    }
    // 与 Main.qml:20 一致：产品主窗是无边框的，没有 WS_THICKFRAME。
    window.setFlags(Qt::Window | Qt::FramelessWindowHint | Qt::WindowTitleHint |
                    Qt::WindowSystemMenuHint | Qt::WindowMinMaxButtonsHint |
                    Qt::WindowCloseButtonHint | Qt::WindowFullscreenButtonHint);
    window.setMinimumSize(QSize(320, 540));
    const auto workArea = window.screen()->availableGeometry();
    const auto testSize = QSize(440, 560).boundedTo(workArea.size()).expandedTo(QSize(320, 540));
    const auto space = workArea.size() - testSize;
    const QPoint offset(std::clamp(space.width(), 0, 24), std::clamp(space.height(), 0, 24));
    window.setGeometry(QRect(workArea.topLeft() + offset, testSize));
    window.show();
    QCoreApplication::processEvents();
    const auto normalSize = window.size();
    const auto normalPosition = window.position();
    const auto handle = reinterpret_cast<HWND>(window.winId());
    if (WindowsWindowSize::logicalClientSize(window) != normalSize) {
        qCritical() << "Native client size disagrees with Qt logical size at DPR"
                    << window.devicePixelRatio() << WindowsWindowSize::logicalClientSize(window) << normalSize;
        return 1;
    }
    WindowsWindowSize::track(&window);

    // 核心保证：程序自己调 resize()（无用户手势）不得写进持久层。
    // restore() 的 boundedTo() 钳制值就属于这一类，若被当成用户尺寸存盘，
    // 会把「唤醒后窗口被系统改动」变成永久生效的错误尺寸。
    {
        window.resize(QSize(500, 620));
        QCoreApplication::processEvents();
        window.resize(normalSize);
        QCoreApplication::processEvents();
        if (!savedSize().isEmpty()) {
            qCritical() << "A programmatic resize was persisted as a user size:" << savedSize();
            return 1;
        }
    }

    // 用户手势改尺寸必须被记住。
    {
        const auto userSize = QSize(520, 600).boundedTo(workArea.size()).expandedTo(QSize(320, 540));
        userResize(window, userSize);
        flush(window);
        const auto remembered = savedSize();
        if (remembered != userSize) {
            qCritical() << "A user resize was not remembered: expected" << userSize << "got" << remembered;
            return 1;
        }
        userResize(window, normalSize);
        flush(window);
        if (savedSize() != normalSize) {
            qCritical() << "Restoring the original size via gesture was not remembered" << savedSize();
            return 1;
        }
    }

    auto check = [&](const char *action, Qt::WindowState state, bool maximized) {
        QCoreApplication::processEvents();
        if (window.windowState() != state) {
            qCritical() << action << "did not set the window state:" << window.windowState();
            return false;
        }
        window.hide();
        const auto placement = WindowsWindowSize::restore(QSize(1280, 720));
        window.setVisible(true);
        if (placement.maximized != maximized || placement.size != normalSize ||
            placement.position != normalPosition) {
            qCritical() << action << "saved the wrong placement:" << placement.maximized << placement.size
                        << placement.position.value_or(QPoint());
            return false;
        }
        return true;
    };

    window.showMaximized();
    if (!check("Qt maximize", Qt::WindowMaximized, true)) {
        return 1;
    }
    window.showFullScreen();
    if (!check("Fullscreen from maximized", Qt::WindowFullScreen, true)) {
        return 1;
    }
    window.showNormal();
    if (!check("Qt restore", Qt::WindowNoState, false)) {
        return 1;
    }
    PostMessageW(handle, WM_NCLBUTTONDBLCLK, HTCAPTION, 0);
    QCoreApplication::processEvents();
    if (!check("Title bar double-click", Qt::WindowMaximized, true)) {
        return 1;
    }
    PostMessageW(handle, WM_SYSCOMMAND, SC_RESTORE, 0);
    QCoreApplication::processEvents();
    if (!check("Windows restore", Qt::WindowNoState, false)) {
        return 1;
    }
    PostMessageW(handle, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
    QCoreApplication::processEvents();
    window.showMinimized();
    if (!check("Minimize after Windows maximize", Qt::WindowMinimized, true)) {
        return 1;
    }
    window.hide();

    const auto saved = WindowsWindowSize::restore(QSize(1280, 720));
    QWindow reopened;
    reopened.setFlags(window.flags());
    reopened.setGeometry(QRect(saved.position.value_or(workArea.topLeft()), saved.size));
    reopened.show();
    WindowsWindowSize::track(&reopened, saved.maximized);
    QCoreApplication::processEvents();
    if (reopened.windowState() != Qt::WindowMaximized ||
        !IsZoomed(reinterpret_cast<HWND>(reopened.winId()))) {
        qCritical() << "A saved maximized window did not reopen maximized";
        return 1;
    }
    reopened.hide();
    const auto placement = WindowsWindowSize::restore(QSize(1280, 720));
    if (!placement.maximized || placement.size != normalSize || placement.position != normalPosition) {
        qCritical() << "Reopening maximized overwrote the saved normal geometry";
        return 1;
    }
    // Recenter on the same display so even single-monitor Windows runs exercise a pending Move.
    for (const bool maximized : {false, true}) {
        reopened.showNormal();
        reopened.setGeometry(QRect(normalPosition, normalSize));
        QCoreApplication::processEvents();
        if (!checkMovedPlacement(reopened, *reopened.screen(), maximized)) {
            return 1;
        }
    }

    // 首次运行：只移动窗口也必须保存位置，且不能凭空写出尺寸。
    {
        if (!freshDirectory.isValid() || !AppStorage::initializePortable(freshDirectory.path()).isEmpty()) {
            qCritical() << "Could not isolate the fresh window placement settings";
            return 1;
        }
        QWindow fresh;
        fresh.setFlags(window.flags());
        fresh.setMinimumSize(QSize(320, 540));
        fresh.resize(QSize(520, 600).boundedTo(workArea.size()).expandedTo(QSize(320, 540)));
        fresh.setPosition(workArea.topLeft() + QPoint(20, 20));
        fresh.show();
        QCoreApplication::processEvents();
        WindowsWindowSize::track(&fresh);
        const auto freshHandle = reinterpret_cast<HWND>(fresh.winId());
        postMessage(freshHandle, WM_ENTERSIZEMOVE);
        fresh.setPosition(fresh.position() + QPoint(40, 0));
        QCoreApplication::processEvents();
        postMessage(freshHandle, WM_EXITSIZEMOVE);
        flush(fresh);
        if (!savedSize().isEmpty()) {
            qCritical() << "A move-only gesture invented a window size:" << savedSize();
            return 1;
        }
        const auto expectedFreshOffset =
            fresh.geometry().topLeft() - fresh.screen()->availableGeometry().topLeft();
        if (savedOffset() != expectedFreshOffset) {
            qCritical() << "A move-only gesture on a fresh profile saved no position:" << savedOffset()
                        << expectedFreshOffset;
            return 1;
        }
        const auto savedScreen =
            AppStorage::settings().value(QStringLiteral("window/normal-screen")).toString();
        if (savedScreen != fresh.screen()->name()) {
            qCritical() << "A move-only gesture on a fresh profile saved no screen:" << savedScreen
                        << fresh.screen()->name();
            return 1;
        }
        fresh.hide();
    }

    // 评审 P2#1：只移动窗口不得覆盖已保存尺寸（复刻评审步骤）。
    {
        const auto bigSize = QSize(540, workArea.height() + 200);
        writePlacement(bigSize, QPoint(0, 0), window.screen()->name());
        const auto clamped = WindowsWindowSize::restore(QSize(1280, 720));
        QWindow moved;
        moved.setFlags(window.flags());
        moved.setMinimumSize(QSize(320, 540));
        moved.setGeometry(QRect(clamped.position.value_or(workArea.topLeft()), clamped.size));
        moved.show();
        QCoreApplication::processEvents();
        WindowsWindowSize::track(&moved);
        const auto handleMoved = reinterpret_cast<HWND>(moved.winId());
        postMessage(handleMoved, WM_ENTERSIZEMOVE);
        moved.setPosition(moved.position() + QPoint(40, 0));
        QCoreApplication::processEvents();
        postMessage(handleMoved, WM_EXITSIZEMOVE);
        flush(moved);
        if (savedSize() != bigSize) {
            qCritical() << "Moving a window overwrote the saved size:" << savedSize() << bigSize;
            return 1;
        }
        const auto expectedOffset =
            moved.geometry().topLeft() - moved.screen()->availableGeometry().topLeft();
        if (savedOffset() != expectedOffset) {
            qCritical() << "Moving a window did not update the saved offset:" << savedOffset() << expectedOffset;
            return 1;
        }

        // 评审 P2#2：手势中 300ms 防抖到期也不得把被钳制的尺寸写回。
        postMessage(handleMoved, WM_ENTERSIZEMOVE);
        moved.setPosition(moved.position() + QPoint(40, 0));
        QCoreApplication::processEvents();
        {
            QEventLoop loop;
            QTimer::singleShot(400, &loop, &QEventLoop::quit);
            loop.exec();
        }
        if (savedSize() != bigSize) {
            qCritical() << "A move-only gesture saved a clamped size after the debounce timer:" << savedSize();
            return 1;
        }
        postMessage(handleMoved, WM_EXITSIZEMOVE);
        flush(moved);
        moved.hide();
    }

    // 评审 P3：补齐任务栏样式（生产主窗）后，用户缩放必须被保存。
    {
        QWindow styled;
        styled.setFlags(window.flags());
        styled.setMinimumSize(QSize(320, 540));
        styled.resize(QSize(520, 600).boundedTo(workArea.size()).expandedTo(QSize(320, 540)));
        styled.setPosition(workArea.topLeft() + QPoint(10, 10));
        styled.show();
        QCoreApplication::processEvents();
        applyTaskbarWindowStyle(styled);
        WindowsWindowSize::track(&styled);
        const auto styledSize = QSize(560, 640).boundedTo(workArea.size()).expandedTo(QSize(320, 540));
        userResize(styled, styledSize);
        flush(styled);
        if (savedSize() != styledSize) {
            qCritical() << "A resized production-style window was not remembered:" << savedSize() << styledSize;
            return 1;
        }
        styled.hide();
    }

    bool reviewOk = true;
    if (!checkImmediateExitSavesNativeSize(window)) {
        reviewOk = false;
    }
    if (!checkCancelledResizeKeepsStoredSize(window)) {
        reviewOk = false;
    }
    if (!checkFreshCancelledResizeKeepsNoSize(window)) {
        reviewOk = false;
    }
    return reviewOk ? 0 : 1;
}
