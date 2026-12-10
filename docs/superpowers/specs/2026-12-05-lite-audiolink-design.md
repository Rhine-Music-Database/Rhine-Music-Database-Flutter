# Lite AudioLink 设计

## 目标

行动模式（LiteMode）获得与 Flick 上游一致的音频能力；驻派模式（FullMode）是独立 Qt Activity，不初始化 Flick Rust 引擎、不导入 Lite 音频页面，继续使用 Qt 的默认播放链路。

## 功能范围

- 三种真实输出引擎：`系统托管`（Rust/Oboe shared）、`低延迟`（Rust/Oboe/AAudio low latency）、`USB DAC 直传`（Flick UAC2 isochronous）。
- EQ：总开关、前置放大、低/中/高音、10 段图形 EQ 和 Flick 上游 AutoEQ。
- AutoEQ：内置 466 个上游参数结果，支持品牌/型号检索，并可从固定上游 revision 在线查询缺失型号。
- 动态：原生压缩器与末端限制器。
- FX：平衡、节拍、阻尼、滤波、延迟、空间大小、湿声、反馈、宽度和卷积脉冲响应。
- 卷积：从系统文件选择器载入 WAV/FLAC/AIFF，由 Rust 线程外解码、重采样后换入实时卷积器。
- 扩展音量与防削波；扩展音量使用源级增益，不修改设备系统音量。
- 人工暂停/继续淡入淡出；切歌、首次起播和系统媒体命令不触发。首尾重叠接口保留但当前不启用。
- USB UAC2：设备信息、权限、接口声明、格式策略/自定义格式、DSD、bit-perfect、原始流、音量、热插拔、自动恢复、退出释放和诊断。

## 非目标

- 不修改 Qt 场景宿主、FullMode 播放器或公开播放契约。
- 不自动修改设备系统音量。
- 当前测试机没有 USB DAC，UAC2 物理输出只能做构建、协议路径和失败路径验证；需要 DAC 才能完成硬件验收。

## 架构

- `lib/lite/flick_bridge/`：从固定 Flick 子模块复制的 Flutter Rust Bridge 生成代码。
- 子模块 pin：`third_party/Flick` 固定在 `c6cb115fcff04cad98e45165a8b9cb27aec9bb60`（2026-12-10 从 `cb2b505e…` 追平 76 个提交）。本次上游变化集中在 `rust/src` 的音频、DSD 与 UAC2 实现；`rust_builder/` 与 `assets/autoeq/` 未变。
- 消费边界：本仓库通过 `third_party/Flick/rust_builder` 编译固定提交的 Flick Rust 库，并读取 `third_party/Flick/assets/autoeq/`，**不导入**上游的 Dart 应用层 `lib/`。引导页、Diffuse 壁纸、听力安全提示等改动属于 Flick 应用，不进宿主；Rust API 变化仍会进入构建，因此每次追平都要同时检查 FFI 接口、重新适配 `patches/flick/` 并完成 Android 构建。
- `lib/lite/audio/flick/lite_flick_runtime.dart`：只在 Lite 入口初始化 Rust/Oboe 引擎。
- `lib/lite/audio/flick/lite_flick_audio_port.dart`：实现 Lite 的 `BasicAudioPort`，支持本地、HTTP 和 `content://` 音源。
- `lib/lite/audio/flick/lite_flick_dsp_port.dart`：把 EQ、AutoEQ、动态、FX、IR、扩展音量和 UAC2 技术参数直接下发 Flick Rust API。
- `lib/lite/audio/lite_audio_link.dart`：配置持久化、输出路由、热插拔恢复、人工淡入淡出的编排层。
- `lib/lite/audio/autoeq/lite_autoeq_catalog.dart`：内置 AutoEQ 目录、搜索和固定 revision 在线查询。
- `android/app/src/main/kotlin/rhine/music/database/lite/FlickUac2Backend.kt`：USB 枚举、权限、AudioControl/AudioStreaming 接口声明、等时直传注册、硬件音量与热插拔。
- `android/app/src/main/kotlin/com/mossapps/flick/MainActivity.kt`：Flick Rust JNI 符号所需的精确 JVM façade。
- `LiteAudioChannel`：Lite-only MethodChannel、IR 文件选择和 UAC2 命令入口。

## DSP 顺序

Flick Rust 音频回调按以下顺序处理：

1. 图形/参数均衡器与前置放大
2. 压缩器
3. 空间与时间 FX
4. 卷积 IR
5. 末端限制器
6. 主音量/源级增益

AutoEQ 会生成真实双二阶频段并写入参数 EQ；应用时清除手动图形增益，避免两套曲线叠加。Bit-perfect 或原始流模式会旁路软件 DSP。

## UAC2

- 设备列表来自 `UsbManager` 与 AudioDeviceInfo，能力来自 USB 描述符、Rust 直传探测和系统路由。
- 路由时申请权限、打开 USB FD、声明 AudioControl 与 AudioStreaming 输出接口，然后把 FD 和接口 ID 注册给 Flick Rust。
- 格式策略支持最高质量、兼容 48 kHz/16-bit 和自定义 PCM/DoP/原生 DSD。
- bit-perfect 请求独占总线锁；退出时可选择释放；错误不会伪装成成功。
- 硬件音量使用 UAC2 Feature Unit 与 generation 校验；没有硬件控制时明确落到系统媒体音量。
- 同一设备重新枚举时按 VID/PID/序列号恢复直传。

## 性能与验证

- Debug 埋点覆盖 Rust 引擎启动、DSP 下发、状态轮询、UAC2 扫描/路由和 AutoEQ 资源加载/搜索。
- 回归测试覆盖模型迁移、播放端口、DSP 映射、AutoEQ、UAC2 控制/热插拔、紧凑手机布局和错误路径。
- Android debug APK 必须从 `lib/android_entrypoints.dart` 构建，并包含 `librust_lib_flick_player.so` 与 AutoEQ 资源。
