#include "Engine.h"
#include "FrameProfiler.h"
#include "NativeApplication.h"
#include "ProviderRegistry.h"
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickView>
#include <QThread>

static bool checkLoginInput(const QString &root, const QString &method, const QSize &size) {
    Engine engine(root, true);
    auto &music = engine.app->music;
    auto &hud = engine.app->hud;
    const QJsonArray variants{QJsonObject{{"id", "intl"}, {"label", "国际版"}},
                              QJsonObject{{"id", "cn"}, {"label", "国内版"}}};
    const QJsonArray methods{QJsonObject{{"id", "qr"}, {"type", "qr"}},
                             QJsonObject{{"id", "yt-device"}, {"type", "qr"}},
                             QJsonObject{{"id", method}, {"type", "sms"}}};
    const QJsonObject manifest{{"id", "rymusic"},
                               {"display", QJsonObject{{"name", "RYMusic"}}},
                               {"capabilities", QJsonObject{}},
                               {"credentials", QJsonObject{{"variants", variants}}},
                               {"login", QJsonObject{{"methods", methods}}}};
    ProviderRegistry::instance().load(root, {QJsonObject{{"manifest", manifest}}});
    QJsonArray sent, submitted;
    engine.host.fixture = [&](const QString &route, const QJsonObject &params) {
        if (route == "/native/rymusic/loginSms") {
            sent = params["args"].toArray();
            return QJsonObject{{"body", QJsonObject{{"code", 200}, {"data", true}}}};
        }
        if (route == "/native/rymusic/loginSubmit") {
            submitted = params["args"].toArray();
        }
        return QJsonObject{{"body", QJsonObject{{"code", 400}}}};
    };
    music.provider = "rymusic";
    music.api.provider = music.provider;
    engine.host.setProvider(music.provider);
    music.providerVariant = "intl";
    music.loginMethod = "yt-device";
    engine.resize(size.width(), size.height());
    engine.scene.setMode("archive");
    hud.reduced = true;
    hud.openModal("login");
    engine.step(2.);
    const auto hit = [&](const QString &action) {
        for (const auto &value : hud.hits) {
            const auto h = value.toObject();
            if (h["action"] == action) {
                return QRectF(h["x"].toDouble(), h["y"].toDouble(), h["width"].toDouble(),
                              h["height"].toDouble());
            }
        }
        return QRectF();
    };
    const auto sms = hit("music:login-method:" + method);
    if (size.width() > size.height()) {
        const auto variant = hit("music:variant:intl");
        const auto other = hit("music:variant:cn");
        const auto qr = hit("music:login-method:qr");
        const auto device = hit("music:login-method:yt-device");
        if (variant.isEmpty() || other.isEmpty() || qr.isEmpty() || device.isEmpty() || sms.isEmpty() ||
            variant.top() != other.top() || qr.top() != device.top() || qr.top() != sms.top() ||
            qMax(variant.bottom(), other.bottom()) > qr.top() || hit("music:qr").isEmpty()) {
            qCritical() << "Missing or overlapping login rows or custom QR action" << variant << other << qr
                        << device << sms;
            return false;
        }

        for (const auto &entry : hud.commands) {
            const auto command = entry.toArray();
            if (command.size() >= 2 && command.at(0) == "text" && command.at(1) == "手机号码（中国大陆）") {
                qCritical() << "Custom QR method displayed a phone prompt";
                return false;
            }
        }
    }

    FrameProfiler profiler(&engine);
    QQuickView view;
    view.rootContext()->setContextProperty("profiler", &profiler);
    view.rootContext()->setContextProperty("rhineFontFamily", QGuiApplication::font().family());
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.resize(size);
    view.rootContext()->setContextProperty("rhine", &engine);
    view.loadFromModule("RhineMusic", "Overlay");
    if (!view.rootObject()) {
        return false;
    }
    view.show();
    view.requestActivate();
    QCoreApplication::processEvents();
    auto *account = view.rootObject()->findChild<QQuickItem *>("accountField");
    auto *captcha = view.rootObject()->findChild<QQuickItem *>("captchaField");
    if (!account || !captcha || account->isVisible() || captcha->isVisible()) {
        qCritical() << "Unexpected input fields on device QR panel";
        return false;
    }
    const auto click = [&](QPointF point) {
        for (auto type : {QEvent::MouseButtonPress, QEvent::MouseButtonRelease}) {
            QMouseEvent event(type, point, view.mapToGlobal(point.toPoint()), Qt::LeftButton,
                              type == QEvent::MouseButtonPress ? Qt::LeftButton : Qt::NoButton,
                              Qt::NoModifier);
            QCoreApplication::sendEvent(&view, &event);
        }
    };
    if (sms.isEmpty()) {
        qCritical() << "Missing SMS action" << size;
        return false;
    }
    click(sms.center() * view.rootObject()->property("stageScale").toDouble());
    engine.step(2.1);
    if (account->parentItem()->opacity() <= 0 || !account->isVisible() || !captcha->isVisible() ||
        !account->hasActiveFocus() || account->width() <= 0 || captcha->width() <= 0 ||
        account->y() + account->height() > captcha->y()) {
        qCritical() << "SMS inputs missing or unfocused" << music.loginMethod << account << captcha;
        return false;
    }
    const auto key = [&](int code, const QString &text) {
        for (auto type : {QEvent::KeyPress, QEvent::KeyRelease}) {
            QKeyEvent event(type, code, Qt::NoModifier, text);
            QCoreApplication::sendEvent(&view, &event);
        }
    };
    const auto typeDigits = [&](const QString &digits) {
        for (const auto digit : digits) {
            key(digit.unicode(), QString(digit));
        }
    };
    const QString phone = "13800000000", code = "012345";
    click(account->mapToScene(account->boundingRect().center()));
    typeDigits(phone);
    if (account->property("text") != phone) {
        qCritical() << "Phone keyboard input failed";
        return false;
    }
    click(account->mapToScene(QPointF(account->width() + 30, account->height() / 2)));
    const auto waitFor = [](auto predicate) {
        QElapsedTimer timer;
        timer.start();
        while (!predicate() && timer.elapsed() < 3000) {
            QCoreApplication::processEvents();
            QThread::msleep(2);
        }
        return predicate();
    };
    if (!waitFor([&] { return !music.accountLoading && sent == QJsonArray{phone}; })) {
        qCritical() << "Send SMS did not receive the typed phone number";
        return false;
    }
    engine.step(2.2);
    if (method == "phone") {
        key(Qt::Key_Return, {});
    } else {
        click(captcha->mapToScene(captcha->boundingRect().center()));
    }
    typeDigits(code);
    if (!captcha->hasActiveFocus() || captcha->property("text") != code ||
        account->property("text") != phone) {
        qCritical() << "Captcha input or phone retention failed";
        return false;
    }
    key(Qt::Key_Return, {});
    if (!waitFor([&] { return submitted == QJsonArray{phone, code}; }) ||
        !captcha->property("text").toString().isEmpty()) {
        qCritical() << "SMS submission or captcha clearing failed";
        return false;
    }
    return true;
}

bool runLoginInputChecks(const QString &root) {
    return checkLoginInput(root, "sms-code", {960, 540}) && checkLoginInput(root, "phone", {960, 540}) &&
           checkLoginInput(root, "sms-code", {393, 852});
}
