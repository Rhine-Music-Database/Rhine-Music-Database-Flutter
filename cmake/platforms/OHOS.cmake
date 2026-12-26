# HarmonyOS 移动端构建档。
#
# 与 Android 同属手机/平板单进程路径；OHOS 使用 Qt 6.12 的 OHAudio/Multimedia
# 插件与 QML/Qt Quick。当前只开放 SQL 缓存，桌面 DSP/调音、独立播放服务、
# FidelityFX 与 updater 不在本阶段支持范围。
set(RHINE_PLATFORM_FEATURES SQL_CACHE)
set(RHINE_SCENE_POST_PROCESS OFF)
set(RHINE_WARP_PROBE OFF)
