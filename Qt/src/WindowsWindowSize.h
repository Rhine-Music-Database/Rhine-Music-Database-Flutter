#pragma once

#include <QSize>
#include <QPoint>
#include <QRect>
#include <optional>

class QScreen;
class QWindow;

namespace WindowsWindowSize {
struct Placement {
    QSize size;
    std::optional<QPoint> position;
    bool maximized;
};
Placement restore(QSize defaultSize);
void track(QWindow *window, bool startMaximized = false);
QSize logicalClientSize(const QWindow &window);
QSize logicalClientSizeFromPixels(QSize nativeSize, QSize qtSize, qreal qtScale, qreal systemScale,
                                 qreal globalScale);
/** 只用于启动/状态切换时不可信的 Qt 几何：任何不自洽都取更保守的一侧。 */
QSize resolvedWindowSize(QSize qtSize, QSize nativeLogicalClient, qreal devicePixelRatio);
/** 渲染舞台绝不允许超过窗口客户区；非正数保持原样。 */
QSize clampStageToClient(QSize stage, QSize logicalClient);
QRect fitToWorkArea(QSize size, const QRect &work, std::optional<QPoint> offset = std::nullopt);
void moveToScreen(QWindow &window, QScreen &target);
void dragFromFullscreen(QWindow &window);
}
