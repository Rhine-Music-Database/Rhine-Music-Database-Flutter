#include "WindowsWindowSize.h"

#include "AppStorage.h"

#include <QAbstractNativeEventFilter>
#include <QCursor>
#include <QEvent>
#include <QGuiApplication>
#include <QScreen>
#include <QTimer>
#include <QWindow>
#include <algorithm>
#include <cmath>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace {
constexpr auto settingsKey = "window/normal-size";
constexpr auto positionKey = "window/normal-offset";
constexpr auto screenKey = "window/normal-screen";
constexpr auto maximizedKey = "window/maximized";
constexpr auto minimumSize = QSize(320, 540);

class WindowSizeTracker final : public QObject, public QAbstractNativeEventFilter {
  public:
    explicit WindowSizeTracker(QWindow *window) : QObject(window), m_window(window) {
        // 「只移动窗口」也要能把位置写回，而尺寸必须沿用上次记住的值：
        // 启动时 restore() 钳制过的几何不能冒充用户尺寸。
        const auto settings = AppStorage::settings();
        m_normalSize = settings.value(QLatin1String(settingsKey)).toSize();
        m_offset = settings.value(QLatin1String(positionKey)).toPoint();
        m_screenName = settings.value(QLatin1String(screenKey)).toString();
        m_hasPlacement = !m_screenName.isEmpty();
        m_saveTimer.setSingleShot(true);
        m_saveTimer.setInterval(300);
        connect(&m_saveTimer, &QTimer::timeout, this, &WindowSizeTracker::save);
        connect(qApp, &QCoreApplication::aboutToQuit, this, &WindowSizeTracker::save);
        connect(window, &QWindow::windowStateChanged, this, &WindowSizeTracker::rememberState);
        window->installEventFilter(this);
        qApp->installNativeEventFilter(this);
        rememberState(window->windowState());
    }

    ~WindowSizeTracker() override {
        qApp->removeNativeEventFilter(this);
    }

    bool nativeEventFilter(const QByteArray &, void *message, qintptr *) override {
        const auto *event = static_cast<MSG *>(message);
        if (event->message != WM_ENTERSIZEMOVE && event->message != WM_EXITSIZEMOVE) {
            return false;
        }
        const auto handle = reinterpret_cast<HWND>(m_window->winId());
        if (!handle || event->hwnd != handle) {
            return false;
        }
        // 只有用户手势（拖边缩放、拖标题栏移动）能进入 Win32 的模态尺寸循环，
        // 程序自己调的 resize()/setGeometry() 不会触发这对消息。
        if (event->message == WM_ENTERSIZEMOVE) {
            m_gestureSize = WindowsWindowSize::logicalClientSize(*m_window);
            if (m_gestureSize.isEmpty()) {
                m_gestureSize = m_window->size();
            }
        } else {
            // 循环结束时从原生客户区读取最终逻辑尺寸：Qt 可能尚未派发 Resize，
            // 且手势期间的临时几何不得写进持久层。
            QSize finalSize = WindowsWindowSize::logicalClientSize(*m_window);
            if (finalSize.isEmpty()) {
                finalSize = m_window->size();
            }
            const auto *screen = m_window->screen();
            if (screen && m_window->isVisible() && isNormalWindow() && !finalSize.isEmpty()) {
                QRect geometry = m_window->geometry();
                geometry.setSize(finalSize);
                rememberPlacement(*screen, geometry, finalSize != m_gestureSize);
            }
            save();
        }
        return false;
    }

    void rememberPlacement(const QScreen &screen, const QRect &geometry, bool sizeChanged) {
        // 只移动窗口时不得覆盖用户尺寸：启动时被工作区钳制的几何不是用户的选择。
        if (sizeChanged) {
            m_normalSize = geometry.size();
        }
        m_offset = geometry.topLeft() - screen.availableGeometry().topLeft();
        m_screenName = screen.name();
        m_hasPlacement = true;
        m_dirty = true;
        m_saveTimer.start();
    }

  protected:
    bool eventFilter(QObject *watched, QEvent *event) override {
        switch (event->type()) {
        case QEvent::Move:
        case QEvent::Resize:
            // 只有进入 Win32 模态循环的拖动/缩放才算用户选择：Aero Snap（Win+方向键）、
            // Win+Shift+移屏这类系统放置不发 ENTER/EXITSIZEMOVE，因此不会被持久化，是有意为之。
            // 手势期间的临时几何不落盘，由 WM_EXITSIZEMOVE 统一提交。
            break;
        case QEvent::Hide:
        case QEvent::Close:
            // 手势中窗口被销毁时收不到配对的 WM_EXITSIZEMOVE；未提交的临时几何直接丢弃。
            save();
            break;
        default:
            break;
        }
        return QObject::eventFilter(watched, event);
    }

  private:
    void rememberState(Qt::WindowState state) {
        if (state == Qt::WindowNoState || state == Qt::WindowMaximized) {
            const bool maximized = state == Qt::WindowMaximized;
            if (m_maximized != maximized) {
                m_maximized = maximized;
                m_dirty = true;
                m_saveTimer.start();
            }
            return;
        }
        // Minimize and fullscreen preserve the last windowed state.
        save();
    }

    bool isNormalWindow() const {
        if (m_window->windowStates() & (Qt::WindowMinimized | Qt::WindowMaximized | Qt::WindowFullScreen)) {
            return false;
        }
        // 主窗是无边框的，没有 WS_THICKFRAME，不能用样式位区分"用户窗口"与全屏；
        // 真正要排除的是原生的最大化/最小化状态。
        const auto handle = reinterpret_cast<HWND>(m_window->winId());
        return handle && !IsZoomed(handle) && !IsIconic(handle);
    }

    void save() {
        if (!m_dirty) {
            return;
        }
        m_saveTimer.stop();
        m_dirty = false;
        auto settings = AppStorage::settings();
        // 尺寸与位置分开落盘：全新配置下用户可能只移动过窗口，此时没有尺寸可写，
        // 但位置/屏幕必须保存，否则重启后回到默认位置。
        if (!m_normalSize.isEmpty()) {
            settings.setValue(QLatin1String(settingsKey), m_normalSize);
        }
        if (m_hasPlacement) {
            settings.setValue(QLatin1String(positionKey), m_offset);
            settings.setValue(QLatin1String(screenKey), m_screenName);
        }
        settings.setValue(QLatin1String(maximizedKey), m_maximized);
        settings.sync();
    }

    QWindow *m_window;
    QSize m_normalSize;
    QPoint m_offset;
    QString m_screenName;
    QTimer m_saveTimer;
    bool m_maximized = false;
    bool m_dirty = false;
    QSize m_gestureSize;
    bool m_hasPlacement = false;
};
} // namespace

WindowsWindowSize::Placement WindowsWindowSize::restore(QSize defaultSize) {
    const auto settings = AppStorage::settings();
    const auto remembered = settings.value(QLatin1String(settingsKey)).toSize();
    const auto size = remembered.isEmpty() ? defaultSize : remembered;
    const bool maximized = settings.value(QLatin1String(maximizedKey), false).toBool();
    const auto savedScreen = settings.value(QLatin1String(screenKey)).toString();
    auto *screen = QGuiApplication::primaryScreen();
    for (auto *candidate : QGuiApplication::screens()) {
        if (candidate->name() == savedScreen) {
            screen = candidate;
            break;
        }
    }
    if (!screen) {
        return {size.expandedTo(minimumSize), std::nullopt, maximized};
    }
    const auto savedOffset = settings.value(QLatin1String(positionKey));
    const bool hasPosition = savedOffset.canConvert<QPoint>();
    std::optional<QPoint> offset;
    if (hasPosition && screen->name() == savedScreen) {
        offset = savedOffset.toPoint();
    }
    const auto rect = fitToWorkArea(size, screen->availableGeometry(), offset);
    return {rect.size(), hasPosition ? std::optional{rect.topLeft()} : std::nullopt, maximized};
}

QRect WindowsWindowSize::fitToWorkArea(QSize size, const QRect &work, std::optional<QPoint> offset) {
    size = size.boundedTo(work.size()).expandedTo(minimumSize);
    const int maxX = std::max(0, work.width() - size.width());
    const int maxY = std::max(0, work.height() - size.height());
    const QPoint pos = offset.value_or(QPoint(maxX / 2, maxY / 2));
    return {work.topLeft() + QPoint(std::clamp(pos.x(), 0, maxX), std::clamp(pos.y(), 0, maxY)), size};
}

void WindowsWindowSize::moveToScreen(QWindow &window, QScreen &target) {
    // 先移动普通窗口，确保还原时仍留在目标屏。Qt 的工作区已是逻辑坐标。
    const bool maximized = window.visibility() == QWindow::Maximized;
    if (maximized) {
        window.showNormal();
    }
    const auto geometry = fitToWorkArea(window.size(), target.availableGeometry());
    window.setScreen(&target);
    window.setGeometry(geometry);
    // Qt 可能在重新最大化或全屏后才派发 Move，届时跟踪器会忽略非普通窗口的位置。
    for (auto *child : window.children()) {
        if (auto *tracker = dynamic_cast<WindowSizeTracker *>(child)) {
            tracker->rememberPlacement(target, geometry, true);
            break;
        }
    }
    if (maximized) {
        window.showMaximized();
    }
}

void WindowsWindowSize::dragFromFullscreen(QWindow &window) {
    const QPoint cursor = QCursor::pos();
    const double fraction = std::clamp(double(cursor.x() - window.x()) / std::max(1, window.width()), 0., 1.);
    window.showNormal();
    // 保持指针在标题栏的相对位置，再交给系统处理跨屏、贴靠和拖动结束。
    if (auto *screen = QGuiApplication::screenAt(cursor)) {
        const auto work = screen->availableGeometry();
        const int width = std::min(window.width(), work.width());
        const QPoint offset = cursor - work.topLeft() - QPoint(qRound(width * fraction), 16);
        window.setGeometry(fitToWorkArea(window.size(), work, offset));
    }
    window.startSystemMove();
}

void WindowsWindowSize::track(QWindow *window, bool startMaximized) {
    new WindowSizeTracker(window);
    if (startMaximized) {
        window->showMaximized();
    }
}

namespace {
bool sameAxis(int a, int b) {
    return std::abs(a - b) <= 2;
}

bool matchesScale(const QSize &qtSize, const QSize &nativeSize, qreal scale) {
    return scale > 0. && !qtSize.isEmpty() &&
           sameAxis(nativeSize.width(), qRound(qtSize.width() * scale)) &&
           sameAxis(nativeSize.height(), qRound(qtSize.height() * scale));
}

int conservativeAxis(int qtSize, int nativeSize) {
    return sameAxis(qtSize, nativeSize) ? nativeSize : std::min(qtSize, nativeSize);
}
} // namespace

QSize WindowsWindowSize::logicalClientSize(const QWindow &window) {
    if (!window.handle()) {
        return {};
    }
    const auto handle = reinterpret_cast<HWND>(window.winId());
    RECT client{};
    if (!GetClientRect(handle, &client)) {
        return {};
    }
    static const qreal globalScale = qEnvironmentVariable("QT_SCALE_FACTOR").toDouble();
    return logicalClientSizeFromPixels(QSize(client.right - client.left, client.bottom - client.top),
                                       window.size(), window.devicePixelRatio(),
                                       qreal(GetDpiForWindow(handle)) / 96., globalScale);
}

QSize WindowsWindowSize::logicalClientSizeFromPixels(QSize nativeSize, QSize qtSize, qreal qtScale,
                                                     qreal systemScale, qreal globalScale) {
    qreal scale = qtScale > 0. ? qtScale : 1.;
    if (systemScale > 0. && !matchesScale(qtSize, nativeSize, qtScale)) {
        // Qt 几何可能落后一帧。原生 DPI 的兜底也必须应用 Qt 的全局缩放。
        if (std::isfinite(globalScale) && globalScale > 0.) {
            systemScale *= globalScale;
        }
        scale = std::max(systemScale, scale);
    }
    return {qRound(nativeSize.width() / scale), qRound(nativeSize.height() / scale)};
}

QSize WindowsWindowSize::resolvedWindowSize(QSize qtSize, QSize nativeLogicalClient, qreal devicePixelRatio) {
    if (nativeLogicalClient.width() <= 0 || nativeLogicalClient.height() <= 0) {
        return qtSize;
    }
    if (qtSize.width() <= 0 || qtSize.height() <= 0) {
        return nativeLogicalClient;
    }
    // 原生客户区恰好是 Qt 尺寸乘 DPR，说明它是物理像素漏进了逻辑尺寸，一律回到 Qt 值。
    if (devicePixelRatio > 1. &&
        sameAxis(nativeLogicalClient.width(), qRound(qtSize.width() * devicePixelRatio)) &&
        sameAxis(nativeLogicalClient.height(), qRound(qtSize.height() * devicePixelRatio))) {
        return qtSize;
    }
    return QSize(conservativeAxis(qtSize.width(), nativeLogicalClient.width()),
                 conservativeAxis(qtSize.height(), nativeLogicalClient.height()));
}

QSize WindowsWindowSize::clampStageToClient(QSize stage, QSize logicalClient) {
    if (logicalClient.width() <= 0 || logicalClient.height() <= 0 || stage.width() <= 0 || stage.height() <= 0) {
        return stage;
    }
    return QSize(std::min(stage.width(), logicalClient.width()), std::min(stage.height(), logicalClient.height()));
}
