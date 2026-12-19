# Android 只出 arm64-v8a 手机/平板包。CMAKE_SYSTEM_NAME 同样是 Linux，必须单独登记，
# 否则会走进 Linux 桌面分支（X11/DRI3、桌面回归、AppImage 运行时）。
#
# DSP 只接了 Windows WASAPI 与 Apple 播放器：RhineDsp 静态库、AudioPcmOutput 的 dsp 分支、
# AudioPlayer::refreshDsp 与调音页全部按桌面平台编译。Android 打开 RHINE_ENABLE_DSP 会直接
# 编译失败（Host.cpp 调 refreshDsp 时 AudioPlayer 没有该成员），所以这里不声明 DSP。
#
# Sentry 同理：MusicPlayerTelemetry.cpp 只有在 RHINE_SENTRY 定义时才成立，而该宏由
# cmake/SentryTelemetry.cmake 提供，它挂在 !RHINE_MOBILE_PLATFORM 分支下。Android 的崩溃
# 上报走 CrashDiagnostics + logd，不声明 SENTRY 才与现有实现一致。
set(RHINE_PLATFORM_FEATURES SQL_CACHE)
set(RHINE_SCENE_POST_PROCESS OFF)
