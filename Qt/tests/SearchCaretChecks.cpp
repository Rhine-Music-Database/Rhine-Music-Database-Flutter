#include <QDebug>
#include <QGuiApplication>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickView>
#include <QVariantList>
#include <QVariantMap>

namespace {
int passedCount = 0;
int failedCount = 0;
bool check(bool passed, const char *message) {
    if (passed) {
        ++passedCount;
        qInfo() << "PASS:" << message;
    } else {
        ++failedCount;
        qCritical() << "FAIL:" << message;
    }
    return passed;
}

class FakeBackend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap state READ state NOTIFY stateChanged)
    Q_PROPERTY(QVariantMap performance READ performance NOTIFY performanceChanged)
    Q_PROPERTY(QVariantList hits READ hits NOTIFY stateChanged)
public:
    explicit FakeBackend(bool compact, QObject *parent = nullptr) : QObject(parent) {
        const double width = compact ? 393.0 * 1080.0 / 852.0 : 1920.0;
        const double unit = compact ? width / 393.0 : 1.0;
        m_state = {
            {"compactLayout", compact},
            {"dark", false},
            {"glassCase", false},
            {"glassPage", false},
            {"textScale", 1.0},
            {"modal", "search"},
            {"playlistSearchActive", compact},
            {"playlistSearchScoped", compact},
            {"modalOffset", 0.0},
            {"compactAggregateSearch", false},
            {"desktopMusicSearch", !compact},
            {"localMusic", false},
            {"closing", false},
            {"compactUnit", unit},
            {"compactInputVisible", compact},
            {"inputX", 58.0 * unit},
            {"inputY", 130.0 * unit},
            {"inputWidth", 277.0 * unit},
            {"inputHeight", 47.0 * unit},
            {"inputClip", QVariantMap{{"x", 0.0},
                                      {"y", 0.0},
                                      {"width", compact ? 393.0 * unit : 1920.0},
                                      {"height", compact ? 1080.0 : 1080.0}}},
            {"query", "seed"},
            {"detailQuery", "seed"},
        };
    }
    QVariantMap state() const { return m_state; }
    QVariantMap performance() const { return {{"idle", m_idle}}; }
    QVariantList hits() const { return {}; }
    bool idle() const { return m_idle; }
    void setIdle(bool value) {
        if (m_idle == value) {
            return;
        }
        m_idle = value;
        emit performanceChanged();
    }
signals:
    void stateChanged();
    void performanceChanged();
    void clearCredentials();
private:
    QVariantMap m_state;
    bool m_idle = false;
};

class StubHud : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(QObject *engine READ engine WRITE setEngine NOTIFY engineChanged)
public:
    QObject *engine() const { return m_engine; }
    void setEngine(QObject *value) {
        if (m_engine == value) {
            return;
        }
        m_engine = value;
        emit engineChanged();
    }
signals:
    void engineChanged();
private:
    QObject *m_engine = nullptr;
};

class StubLyricsBackdrop : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(QObject *engine READ engine WRITE setEngine NOTIFY engineChanged)
    Q_PROPERTY(bool playbackActive MEMBER m_playbackActive)
    Q_PROPERTY(bool reducedMotion MEMBER m_reducedMotion)
    Q_PROPERTY(bool darkTheme MEMBER m_darkTheme)
    Q_PROPERTY(bool glassTheme MEMBER m_glassTheme)
    Q_PROPERTY(qreal controlsOpacity MEMBER m_controlsOpacity)
    Q_PROPERTY(qreal controlsTop MEMBER m_controlsTop)
public:
    QObject *engine() const { return m_engine; }
    void setEngine(QObject *value) {
        if (m_engine == value) {
            return;
        }
        m_engine = value;
        emit engineChanged();
    }
signals:
    void engineChanged();
private:
    QObject *m_engine = nullptr;
    bool m_playbackActive = false;
    bool m_reducedMotion = false;
    bool m_darkTheme = false;
    bool m_glassTheme = false;
    qreal m_controlsOpacity = 1.0;
    qreal m_controlsTop = 0.0;
};

bool checkLayout(const QString &overlayPath, bool compact) {
    const int width = compact ? qRound(393.0 * 1080.0 / 852.0) : 1920;
    const int height = 1080;
    FakeBackend backend(compact);
    QQuickView view;
    view.engine()->rootContext()->setContextProperty("rhine", &backend);
    view.engine()->rootContext()->setContextProperty("rhineFontFamily", QStringLiteral("sans-serif"));
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.resize(width, height);
    view.setSource(QUrl::fromLocalFile(overlayPath));
    if (!check(view.status() == QQuickView::Ready, "Production Overlay.qml loads")) {
        qCritical() << view.errors();
        return false;
    }
    view.show();
    view.requestActivate();
    QCoreApplication::processEvents();
    auto *input = view.rootObject()->findChild<QQuickItem *>("musicSearchInput");
    if (!check(input != nullptr, "Real search input exists")) {
        return false;
    }
    input->forceActiveFocus(Qt::MouseFocusReason);
    QCoreApplication::processEvents();
    bool ok = true;
    ok &= check(input->isVisible(), "Search input is visible in its search session");
    ok &= check(input->hasActiveFocus() && input->property("activeFocus").toBool(),
                "Search input holds active focus");
    if (!ok) {
        return false;
    }
    const bool cursorBefore = input->property("cursorVisible").toBool();
    const QString textBefore = input->property("text").toString();
    const double xBefore = input->x();
    const double yBefore = input->y();
    const double widthBefore = input->width();
    const double heightBefore = input->height();
    const QVariantMap stateBefore = backend.state();
    ok &= check(cursorBefore, "Focused search input shows its caret before idle");
    ok &= check(textBefore == QStringLiteral("seed"), "Search input exposes seeded session text");
    backend.setIdle(true);
    QCoreApplication::processEvents();
    ok &= check(input->property("cursorVisible").toBool(),
                "Focused search input keeps its caret while the renderer is idle");
    ok &= check(input->hasActiveFocus(), "Renderer idle does not drop search input focus");
    ok &= check(input->property("text").toString() == textBefore,
                "Renderer idle does not clear or rewrite search text");
    ok &= check(qFuzzyCompare(input->x(), xBefore) && qFuzzyCompare(input->y(), yBefore) &&
                    qFuzzyCompare(input->width(), widthBefore) &&
                    qFuzzyCompare(input->height(), heightBefore),
                "Renderer idle does not move or resize the search input");
    ok &= check(backend.state() == stateBefore, "Renderer idle leaves compact search geometry unchanged");
    backend.setIdle(false);
    QCoreApplication::processEvents();
    ok &= check(input->property("cursorVisible").toBool(),
                "Focused search input keeps its caret after renderer wakes");
    ok &= check(input->hasActiveFocus(), "Renderer wake keeps search input focus");
    ok &= check(input->property("text").toString() == textBefore,
                "Renderer wake keeps the search text unchanged");
    ok &= check(qFuzzyCompare(input->x(), xBefore) && qFuzzyCompare(input->y(), yBefore) &&
                    qFuzzyCompare(input->width(), widthBefore) &&
                    qFuzzyCompare(input->height(), heightBefore),
                "Renderer wake does not move or resize the search input");
    ok &= check(backend.state() == stateBefore, "Renderer wake leaves compact search geometry unchanged");
    return ok;
}
} // namespace

int main(int argc, char **argv) {
    QGuiApplication application(argc, argv);
    qmlRegisterType<StubHud>("Rhine.Native", 1, 0, "Hud");
    qmlRegisterType<StubLyricsBackdrop>("Rhine.Native", 1, 0, "LyricsBackdrop");
    const QString overlayPath =
        argc > 1 ? QString::fromLocal8Bit(argv[1])
                 : QStringLiteral("Qt/qml/Overlay.qml");
    const bool compact = checkLayout(overlayPath, true);
    const bool desktop = checkLayout(overlayPath, false);
    qInfo() << "Search caret compact:" << compact << "desktop:" << desktop;
    qInfo() << "Search caret checks:" << passedCount << "passed," << failedCount << "failed";
    return failedCount == 0 ? 0 : 1;
}
#include "SearchCaretChecks.moc"
