# HarmonyOS（OHOS）构建与平台说明

HarmonyOS 是同一工作树的第三条本地构建路径，面向手机/平板。产物是
**一个未签名 HAP**：同一应用内，Flutter 负责模式选择与行动模式（LiteMode），
Qt 6.12 的 OHOS QPA/Quick 负责驻派模式（FullMode）的 3D 场景、响应式 HUD、
本地/HUD 业务和 QML 前端，Node 插件运行时在同一进程中加载 `libnode.so`。
本阶段不做 CI，只支持本地 `npm run` 构建。

## 1. 当前支持范围

- **FullMode（Qt）：** Qt OHOS QPA/Quick 兼容层、Vulkan/GLES 渲染选择、3D 场景、
  HUD/QML、本地资料库、播放、设置、插件安装/控制与 Node MusicBridge 运行时。
- **LiteMode（Flutter）：** 模式选择、主要资料库/搜索/播放/设置页面、OHOS
  偏好与包信息/URL 通道、插件目录解析与 Node 插件桥、真实 `media.AVPlayer`
  音频插件（HarmonyOS ArkTS 侧），以及通过 `AVSession` 接入系统媒体通知/锁屏
  的播放状态上报和动作回调。
- **系统媒体控制：** FullMode 使用 `libohavsession` 原生接口，LiteMode 使用
  ArkTS `@ohos.multimedia.avsession`；两者都上报元数据、播放状态、进度、音量与
  循环模式，并回传 play/pause/stop/next/prev/seek/loopMode 控制。应用进入待机
  或退出时会清空旧元数据并销毁会话，避免系统媒体面板残留上一首。LiteMode
  通过 `AbilityAware` 使用 `UIAbilityContext` 创建 AVSession；`ApplicationContext`
  会被 HarmonyOS 拒绝为 `invalid context`，不能用于系统媒体控件。LiteMode
  还会把本地封面解码为 `PixelMap` 后交给 `AVSession`，避免系统进程无法读取
  应用沙箱文件。
- **横屏与入口：** EntryAbility 和 QAbility 都声明自动旋转，并在窗口阶段设置
  `AUTO_ROTATION_UNSPECIFIED`；设备旋转可驱动 FullMode Qt HUD 与 LiteMode
  Flutter 布局重排。两个 Ability 都启用 `setWindowLayoutFullScreen(true)` 与
  透明系统栏；系统栏仍可见，由 Qt/Flutter 自己的安全区避开手势条，避免系统
  避让区和应用安全区重复叠加产生底部空白。LiteMode 的底栏磨砂背景继续铺到
  屏幕底边，而导航格与点击区域仍停在安全区上方，不改变安全区几何公式。
- **明确暂缓：** LiteMode 的 USB DAC/UAC2 独占、Flick Rust/EQ/频谱等高级音效、
  独立 CLI 终端平台、桌面系统托盘/窗口控制、更新器和远程诊断 SDK。OHOS 上
  这些端口保持安全的降级/no-op，不伪装成已支持。
- **权限：** 仅声明 `ohos.permission.INTERNET`，用于资料库/插件网络请求；
  不申请麦克风、相册或后台任务权限。

## 2. 本机依赖与工具位置

本机已有的 HarmonyOS 调试工具不在通用 PATH 内时，按实际路径使用：

| 工具 | 本机路径/用途 |
| --- | --- |
| HarmonyOS SDK | `HOS_SDK_HOME=/home/aibeto/harmonyos/command-line-tools/sdk` |
| OHOS Flutter | 仓库子模块 `third_party/ohos/flutter`（3.50.0+ohos-0.0.1-pre） |
| OpenHarmony 插件源码 | `third_party/ohos/flutter-packages`（fixed commit） |
| Flutter UI 基线 | `third_party/ohos/flutter-packages-ui`（material_ui/cupertino_ui） |
| Qt 源码 | `third_party/qt/*` 固定 v6.12.1；适配只在构建期打补丁，子模块保持干净 |
| Node 运行时 | `npm run build:node:ohos -- arm64`，产物在 `output/dependencies/node-ohos/<abi>/lib/libnode.so` |
| OpenSSL | `npm run build:openssl:ohos -- --arch=arm64`，静态库在 `output/dependencies/openssl-ohos-<abi>` |
| 模拟器与调试 | `Emulator -start Mate70Pro -bootMode coldboot`（**不要加 `-noWindow`**）；`hdc` 在 OHOS SDK 的 `toolchains/` 下 |

`npm run build:qt:ohos -- --arch=arm64` 会在 `output/qt-ohos-build-<abi>` 下交叉编译
`qtbase → qtshadertools → qtdeclarative → qtsvg → qtmultimedia`，并安装到
`output/dependencies/qt-ohos-<abi>`。首次构建会下载 `node-addon-api@8.5.0` 到
`output/dependencies/node-addon-api`（仅 Qt OHOS QPA 的构建期头文件，不入库）。

系统 Flutter 若位于只读目录，使用仓库内的 OHOS Flutter：

```sh
third_party/ohos/flutter/bin/flutter --suppress-analytics test \
  test/platform/ohos_platform_services_test.dart -r expanded
```

## 3. 本地构建

一次完整的 HarmonyOS 构建会准备资源/MusicBridge、准备只读子模块的临时副本补丁、
生成 OHOS 资源并在 `build/ohos/hap/` 产出 HAP：

```sh
export HOS_SDK_HOME=/home/aibeto/harmonyos/command-line-tools/sdk
export DEVECO_SDK_HOME="$HOS_SDK_HOME"
export OHOS_SDK_HOME="$HOS_SDK_HOME/default/openharmony"
export DEVECO_NODE_HOME=/home/aibeto/harmonyos/command-line-tools/tool/node
export JAVA_HOME=/home/aibeto/harmonyos/command-line-tools/tool/jre

npm run build:openssl:ohos -- --arch=arm64
npm run build:node:ohos -- arm64
npm run build:qt:ohos -- --arch=arm64
npm run build:flutter:ohos -- --debug --arch=arm64
npm run build:flutter:ohos -- --release --arch=arm64

# 本机模拟器是 x86_64 时可用同一入口构建 x64 包：
npm run build:qt:ohos -- --arch=x64
npm run build:flutter:ohos -- --debug --arch=x64
```

`scripts/build-flutter-ohos.cjs` 会在构建期间只对 `output/ohos-work/pubs/` 的
临时包副本应用 OHOS 适配，生成临时 `pubspec_overrides.yaml`；成功或失败都会
恢复根 `pubspec.yaml`/`pubspec.lock`，不会让 Android/Linux 依赖漂移。Qt 源码
补丁由 `scripts/qt-ohos-patches.cjs` 管理，同样在构建 `finally` 中还原。

`--flutter-only` 只重打模式选择/LiteMode 的 Flutter HAP，复用已 staging 的 Qt
库，**不能**用于改过 Qt/C++ 或 native 依赖后的正式验证。

## 4. 签名策略

- **Debug：** 当前 `build-profile.json5` 不配置签名材料，`flutter build hap
  --no-codesign` 产出未签名 Debug HAP；本机模拟器可直接侧载，或使用本机
  **DEBUG** 签名材料重签。仓库不保存任何签名材料、口令或 `.key`。
- **Release：** 同样不签名，绝不回退到 Debug 密钥；Release HAP 只用于本地
  归档/后续签名流程。不要把 Debug 签名包当成 Release 包发布。

当前产物文件名均为 `build/ohos/hap/entry-default-unsigned.hap`。`--arch` 决定
HAP 内唯一 ABI（`arm64-v8a` 或 `x86_64`），构建脚本会校验不存在第二个 ABI，
并对 HAP 内 `libRhineMusicDatabase.so` 与链接产物做 Build ID 一致性校验。

## 5. 运行与调试

```sh
export PATH=/home/aibeto/harmonyos/command-line-tools/bin:/home/aibeto/harmonyos/command-line-tools/sdk/default/openharmony/toolchains:$PATH
Emulator -start Mate70Pro -bootMode coldboot
hdc install -r build/ohos/hap/entry-default-unsigned.hap
hdc shell aa force-stop rhine.music.database
hdc shell aa start -a EntryAbility -b rhine.music.database
hdc shell hilog -x > output/rhine-log.txt
hdc shell snapshot_display -f /data/local/tmp/rhine.jpeg
hdc file recv /data/local/tmp/rhine.jpeg output/rhine.jpeg
```

FullMode 通过单实例 `QAbility`（`launchType: singleton`、
`isolationProcess: false`）在同进程加载 Qt 动态库；LiteMode 留在
`EntryAbility` 的 Flutter 引擎。应用名统一为 `RHINE MUSIC DATABASE`，桌面
图标只属于 `EntryAbility`。`EntryAbility` 在创建 Flutter 窗口前读取
`FlutterSharedPreferences` 中的 `flutter.rhine.mode`：值为 `full` 时跳过
Flutter 初始化，在窗口阶段转到 `QAbility`，等待 `QAbility` 就绪后终止入口
任务；`removeMissionAfterTerminate: true` 会从最近任务中清掉这个空入口，
因此从桌面再次点击图标时只复用现有 Qt 任务，不会再出现 Flutter 模式页与 Qt
窗口交替闪烁。模式握手文件是应用 `filesDir/rhine-mode`：Qt 写 `full`/`lite`，
ArkTS 在下次 `EntryAbility` 启动时先吸收握手并回填到
`FlutterSharedPreferences`，避免两套偏好各记一份而冷启回到错误模式。切换
模式必须从 Launcher/`EntryAbility` 冷启动，不直接把 `QAbility` 当首启入口。

本机若在受限执行环境中遇到 `spawnSync git EPERM`、`EPERM` 打包或
`Operation not permitted` 回环监听，属于沙箱权限而非构建配方；在同一条
`npm run` 命令上请求本地执行权限即可。模拟器必须保留可见窗口运行，不使用
无头模式。

## 6. 平台能力矩阵与限制

OHOS 在 `lib/platform/capability_matrix.dart` 和 `Qt/src/PlatformFeatures.h`
中与 iOS/Android 同属 `RHINE_MOBILE`：不启桌面窗口装饰、系统托盘、本地系统
播放器客户端、桌面歌词和 Linux MPRIS；相关入口在移动 UI 中隐藏或降级。
FullMode Qt 默认使用 OpenGL ES（本机模拟器的 Vulkan 转发在
`vkCmdBlitImage` 上不稳定）；可在设置里显式选择 Vulkan/OpenGL ES，下次启动
生效。OHOS 上 GLES 3 的单通道字形纹理由构建期补丁映射为 `GL_R8/GL_RED`，
以避免 `GL_ALPHA` 驱动语义导致文字退化成实心方块。

本里程碑的已知未验证项：arm64 Release/Debug 真机全链路播放与 UAC2/耳机路由、
系统媒体会话在锁屏/通知栏的端到端回调（当前仅验证通知/系统服务接入与代码契约）、
插件市场的全部第三方包、低端设备的 GLES/Vulkan 组合，以及系统返回手势与后台
恢复的长稳测试。这些不影响本地 **构建配方与 x64 模拟器可验证的 HAP 主路径**，
但发布前必须补齐。

## 7. 许可与外部依赖

- OHOS Flutter SDK 与 OpenHarmony flutter_packages 按各自子模块固定提交使用，
  不改上游代码；项目的 OHOS 差异在 `scripts/ohos-deps.cjs` 对临时副本的补丁。
- Flutter UI 的 `material_ui`/`cupertino_ui` 来自 `flutter/packages` 基线子模块。
- Node 运行时为 `ohos-node-shared` 固定发布物，校验 SHA-256；构建产物只缓存
  在 `output/`，不提交二进制。
- OpenSSL 为上游 3.5.9 发布包（Apache-2.0），静态链接进 Qt Network；源码/产物
  在 `output/dependencies/openssl-ohos-*`，不入库。
- Qt 6.12.1 子模块保持原提交，构建期补丁不改变其许可证或递归修改源码树。
