#pragma once

#include <QString>
#include <QSize>
#if __has_include(<source_location>)
#include <source_location>
#else
// HarmonyOS SDK 15 的 libc++ 尚未提供 <source_location>，而该参数只用于
// 诊断/日志上下文；提供同名最小占位以避免共享渲染代码为平台分叉。
namespace std {
struct source_location {
    static constexpr source_location current() noexcept { return {}; }
};
}
#endif

class QCoreApplication;
class QQuickWindow;
class QRhi;
class QRhiResource;

/** Android 使用空实现；保留调用接口，避免共享渲染代码依赖平台条件。 */
class CrashDiagnostics {
  public:
    CrashDiagnostics();
    ~CrashDiagnostics();
    bool start(QCoreApplication &application);
    void stop();
    static bool supported();
    static void clearHistory();
    static void attach(QQuickWindow *window);
    static void setGraphicsBackend(const QString &backend);
    static void setRenderContext(QRhi *rhi, QSize render, QSize display, const QString &mode);
    static void recordResource(QRhiResource *resource);

  private:
    void stopInternal(bool clearData);
};

/** Android 空作用域；共享渲染代码用它保留原生渲染阶段标记的调用边界。 */
class CrashRenderScope {
  public:
    explicit CrashRenderScope(const char *stage,
                              std::source_location source = std::source_location::current());
    ~CrashRenderScope();
    CrashRenderScope(const CrashRenderScope &) = delete;
    CrashRenderScope &operator=(const CrashRenderScope &) = delete;

};
