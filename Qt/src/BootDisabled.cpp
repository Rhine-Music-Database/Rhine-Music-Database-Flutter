#include "NativeHud.h"
#include "SceneMotion.h"

// 商店版不链接启动图案与时间线，场景直接进入资料库。
SceneMotion::BootTimeline::BootTimeline(const QJsonObject &) {
}

QJsonObject SceneMotion::BootTimeline::sample(double) const {
    return {};
}

void NativeHud::boot(double) {
}

void NativeHud::drawStartupControls(double) {
}

void NativeHud::setStartupProgress(double, QString) {
}
