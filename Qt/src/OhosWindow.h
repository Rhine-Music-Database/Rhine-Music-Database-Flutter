#pragma once

class QWindow;
class Engine;

// HarmonyOS 的窗口由 Qt OHOS QPA + QAbility 承载；这里只处理前台/后台
// 生命周期，不调用 Android JNI。
void configureOhosWindow(QWindow *window, Engine *backend);
