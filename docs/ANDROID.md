# Android（arm64-v8a）构建与平台说明

Android 是当前主发布目标，只支持 `arm64-v8a`，最低 Android 9（API 28），`compileSdk` / `targetSdk` 固定为 37（Android 17）。

Flutter `EntryActivity` 是唯一 Launcher，负责模式选择与启动交接：

- **行动模式（LiteMode）：** 由独立的 `lite.MainActivity` 承载 Flutter 应用，音频走 Flick Rust/Oboe 与 Kotlin UAC2 后端。
- **驻派模式（FullMode）：** 由独立的 `MainActivity : QtActivityBase` 承载 Qt/C++ 窗口、3D、HUD、播放、插件与设置，不创建 Flutter Engine，也不把生产业务挂进 Flutter PlatformView。

两种模式处于同一应用进程，共用应用沙箱、插件目录、凭据与缓存契约。`lib/basic/`、`QtPlatformViewHost.kt` 与相关通道保留为既有内嵌宿主契约，但当前生产入口不使用它们承载 FullMode。

## 1. 环境与构建

### 1.1 前置条件

| 依赖 | 要求 |
| --- | --- |
| Flutter / Dart | Flutter 3.50.x、Dart 3.14.x；CI 固定 Flutter `3.50.4` |
| Qt 6.12.1 Android kit | `RHINE_ANDROID_QT`，或仓库固定提交交叉编译到 `output/dependencies/qt-android` |
| 宿主 Qt | 供 moc/rcc/qmlcachegen/androiddeployqt 使用；`QT_ROOT_DIR` / `RHINE_HOST_QT`，缺省 `/usr`，版本须与 Android kit 一致 |
| Android SDK | `platforms;android-37.0`、`build-tools`；`ANDROID_SDK_ROOT` / `ANDROID_HOME` 可覆盖 |
| Android NDK | Qt kit 与 Flutter Gradle 用 r28+（CI：`30.0.16248370` / `28.2.13676358`）；`libnode.so` 源码构建固定 r24 `24.0.8215888`；本地可用 `ANDROID_NDK_ROOT` 钉住 Flutter 链路 |
| Rust | stable，Android 目标 `rustup target add aarch64-linux-android` |
| Node.js / npm / Python / CMake / Ninja | 构建脚本、桥接 bundle、资源烘焙与 native 编译所需；`libnode.so` 源码构建需要 Python 3.11 |
| 子模块 | `third_party/qt`、`third_party/Flick`、`third_party/media-kit`、`third_party/lyricon-api` |

JDK 按用途区分：

- Gradle / AGP：JDK 17–25，JDK 21 可同时满足 Gradle 与 Qt 交叉编译；查找顺序为 `RHINE_GRADLE_JDK` → `JAVA_HOME` → Android Studio JBR → `output/android-work/jdk` → 系统 JDK。
- `patchQtAndroidJar`：需要 `javac 27.0.x`，因为本地 jar 补丁的 `EXPECTED.sha256` 按 27.0.1 录制；用 `RHINE_JAVAC_HOME` 或 `JDK27_HOME` 指定，不影响 Gradle 运行在 21 上。

`android/lyricon-api` 只编译 `third_party/lyricon-api` 锁定版本的 `model`、`contract`（含 AIDL）和 `provider`。Gradle `preBuild` 调用 `scripts/lyricon-patches.cjs`，核对 gitlink、SDK HEAD 和源码状态，在 `build/` 下从固定提交导出 Provider 并应用 `patches/lyricon-api/0001-remote-player.patch`。补丁修复共享内存写入的错误回执和重连时映射的释放，失败即中止；不改子模块工作树，也不执行 SDK 的示例、发布或签名任务。更新 SDK 时同步更新 gitlink、`.gitmodules`、脚本中的版本锁及补丁；执行 `node --test scripts/test-lyricon-patches.cjs` 和 `:lyricon-api:testDebugUnitTest` 再验证。

行动模式的状态栏歌词与 Lyricon 共用 `BasicController` 发布的 `LyricsOutputSnapshot`。歌词载入时冻结文档，播放进度更新只替换快照；切歌先清空旧文档，预览不替换在播歌词。新增展示端实现 `LyricsOutputSink.publish` 即可，不应另起轮询、从页面反推播放位置或重复解析歌词。

- 官方状态栏：`StatusBarLyricsPort.updateLyrics` 通过 `rhine.music.database/status_bar_lyrics` 发送当前行、译文和播放状态。配置由独立设置页与 `/events` 回传；开启浮窗时才申请悬浮窗权限。
- 超级岛歌词（Lyricon）：**仅行动模式可开启**，默认关闭，无需悬浮窗权限。行动模式复用 `rhine.music.database/media_session` 的 `lyricon.*` 方法，向 HyperLyric 等订阅端提供在播曲目、逐词时间、歌词偏移和播放进度。
- 驻派模式不提供 Lyricon 开关，不读取或改写行动模式的选择，也不探测接收端或发布歌词。切回行动模式并冷启动后，按原有选择和接收端检测结果决定是否发送。

行动模式下的 Lyricon 开关仅面向 Android 13（API 33）及以上的小米、Redmi、POCO 设备。应用只查询 `com.lidesheng.hyperlyric` 与 `io.github.proify.lyricon`，安装并启用任意一个且未被系统挂起即可。无需同时安装，也不申请 `QUERY_ALL_PACKAGES`。在启动及返回前台时异步检测；无接收端时停发、禁止新开启，但已保存的开关仍可关闭。恢复接收端后只按显式保存的选择恢复。包可用不等于 LSPosed 已生效、SystemUI 作用域正确或 HyperLyric 已选择 Lyricon 歌词源。

通道成功只表示本地接收，不代表系统已经渲染。Lyricon 断连后重放最新状态，不缓存旧歌词队列。混合编码不能可靠还原：塞壬接口按严格 UTF-8 读取，本地文件由 MusicBridge 先解码；不完整响应、可识别的混合编码及无效文档不作为有效时间轴发送。

初始化子模块：

```sh
git submodule update --init --depth 1 \
  third_party/qt \
  third_party/Flick \
  third_party/media-kit \
  third_party/lyricon-api
npm ci
```

所有 Android 共享库统一按 16 KB 页对齐编译/校验：CMake 显式传
`-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON` 与 `-Wl,-z,max-page-size=16384`，
Flick Rust 通过补丁写入 Cargo `rustflags`，`libnode.so` 从固定 nodejs-mobile
源码提交按 `LDFLAGS=-Wl,-z,max-page-size=16384` 重编。nodejs-mobile v18.20.4
官方预编译 `libnode.so` 只有 4 KB LOAD 对齐，不能用于 Android 15+ 16 KB 页设备。

### 1.2 Android Qt kit

Qt 6.12.1 没有公开的 Android 预编译包。脚本按 `OpenSSL（静态）→ qtbase → qtshadertools → qtdeclarative → qtsvg → qtmultimedia` 交叉编译，产物在 `output/dependencies/qt-android`，中间目录在 `output/qt-android-build`。

```sh
npm run build:qt:android -- --check
npm run build:qt:android
# 强制重建：npm run build:qt:android -- --force
```

Qt 6.12.1 已修复旧 Vulkan surface 换面竞态，`scripts/qt-android-patches.cjs` 当前无活动补丁，但仍保留按内容锚点应用、构建后还原的机制。宿主编译工具必须与目标 kit 补丁版本一致，否则 `qmlcachegen` 会出现 `QTypeRevision` / `IsComposite` 签名错误。

OpenSSL 静态链接进 `libQt6Network.so`，避免 APK 的 `lib/arm64-v8a` 不允许带版本号 SONAME 的问题。
Qt kit 下所有 `.so`（包括 `lib/`、`plugins/`、`qml/`）都会在构建后通过 `scripts/check-android-16kb.py`
检查 PT_LOAD 对齐；已有 kit 若含 4 KB 库，构建脚本会自动强制重编全部模块。

### 1.2.1 Android Node 运行时

`libnode.so` 不下载官方预编译包，而是从 `vendor/nodejs-mobile/android-source.json`
固定的 nodejs-mobile 源码提交（18.20.4，上游 PR #154 的 16 KB 修复）编译到
`output/native/arm64-v8a/libnode.so`，同时生成 `output/native/libnode-build.json`
记录源码提交、NDK r24、链接参数、SHA-256 与 ELF LOAD 对齐：

```sh
npm run build:libnode:android
npm run check:android-16kb -- output/native/arm64-v8a/libnode.so
```

`build:libnode:android` 默认缓存源码在 `output/dependencies/nodejs-mobile-src`，
产物已通过 provenance 与 16 KB 检查时直接复用；`--force` 或
`RHINE_LIBNODE_FORCE=1` 强制重编。准备 APK 时会校验 provenance 与产物指纹，
缺失或不符直接失败，绝不回退到 4 KB 预编译库。

### 1.3 APK 构建入口

纯 Qt APK/AAB 路径自 2026-11-17 起封堵。`npm run build:android`（`scripts/build-android.cjs`）在任何打包动作前退出；只有 `node scripts/build-android.cjs --prepare-only` 还作为 Flutter 构建的资源准备步骤执行。旧 `output/android-build` APK 文档均已失效。

正式入口只有：

```sh
npm run build:libnode:android
npm run build:flutter:android
npm run build:flutter:android -- --debug
```

可选参数：

- `--verbose` / `--silent`：控制 Flutter 命令详细日志；本地默认 verbose，CI 默认 silent。
- `--flutter-only`：只重打 Dart/Android 层并复用当前 Qt staging；改过 Qt、资源或 native 代码时不可使用。

`scripts/build-flutter-android.cjs` 依次执行：

1. `node scripts/build-android.cjs --prepare-only`：校验并复制 16 KB 源码构建的 `libnode.so`，准备 Android 资源、3D 副本、MusicBridge bundle 与 CLI Worker。
2. 配置 `output/qt-android-flutter`：`RHINE_FLUTTER_HOST_ONLY=ON`、`QT_NO_GLOBAL_APK_TARGET_PART_OF_ALL=ON`、`ANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON`，关闭 LTO 默认外的 IPO，并钉住 LTO/SIZE_OPT/NORMAL_RGBA8。
3. 构建 `RhineMusicDatabase_prepare_apk_dir`，只产应用 `.so` 与部署输入，不产 APK。
4. `androiddeployqt --aux-mode` 生成 staging：`libs/arm64-v8a`、`libs/*.jar`、`assets/android_rcc_bundle.rcc`、`res/values/libs.xml`。
5. 应用 `patches/flick/*.patch`，调用 `flutter build apk --target lib/android_entrypoints.dart --split-per-abi --target-platform android-arm64`，最后无论成功失败都还原 Flick 子模块。
6. 检查产物只含 `arm64-v8a`，用 `aapt2` 断言 APK 的 `versionCode` 等于 `pubspec.yaml` 的 build number，并检查 APK 内全部 `lib/arm64-v8a/*.so` 的 16 KB ELF 对齐。

产物：

```text
build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk
```

`--split-per-abi` 本会给 arm64-v8a 增加 ABI 系数（+2000），脚本显式传 `force-version-code-ignoring-abi=true` 关闭该偏移，因此 final `versionCode` 就是 `pubspec.yaml` 的 `+N`。

### 1.4 构建硬门

Gradle 在出包前强制校验：

1. **Qt staging 完整性：** 读取 staging 自己的 `res/values/libs.xml`，逐项检查 `qt_libs`、`bundled_libs`、`load_local_libs` 中的 `.so`、应用 `.so`、`android_rcc_bundle.rcc` 与 `libs/*.jar`。缺项、0 字节或非 ELF 直接失败，避免产出启动即黑屏的包。
2. **Dart 入口：** `-Ptarget` / `flutter.target` 必须是 `lib/android_entrypoints.dart`，且文件同时导出 `main` 与 `liteMain`。裸 `flutter build apk` 默认使用 `lib/main.dart`，Action Mode 找不到 `liteMain` 会黑屏。
3. **Qt jar 补丁：** `patchQtAndroidJar` 在 `preBuild` 运行；`javac` 版本或 class sha256 不符即失败。
4. **MusicBridge 源：** `output/android-resources/MusicBridge` 必须含 `ios-runtime.cjs` 与 `worker.cjs`；`syncMusicBridgeAssets` 把它们同步进 APK assets，供 LiteMode 插件桥在无 Qt 时使用。
5. **Flick 补丁：** 构建期应用整套补丁，结束还原；子模块不允许保持 dirty。
6. **16 KB 页对齐：** Gradle 配置阶段扫描 staging 的全部 `.so`；最终 APK 再由 `npm run check:android-16kb -- <apk>` 扫描 `lib/**/*.so`。任一 PT_LOAD 的 `p_align` 小于 16 KB、不是 16 KB 整数倍，或 `p_vaddr` 与 `p_offset` 不同余，构建直接失败。

不要直接使用裸 `flutter build apk` 或 `flutter run` 作为正式构建。只有 staging 与 native 均未变化时，裸命令快速重打 Dart 层才可行，且仍必须显式传 `--target lib/android_entrypoints.dart`。

### 1.5 签名

debug 构建使用 Gradle 调试签名，适合本机侧载。

release 签名材料按以下优先级查找：

1. Gradle 属性 `-PrhineSigningProperties=<路径>`
2. 环境变量 `RHINE_ANDROID_SIGNING_PROPERTIES=<路径>`
3. `android/keystore.properties`

属性文件必须提供 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`；相对 `storeFile` 从属性文件目录解析。材料缺失、缺键或文件不存在时，构建保持未签名并输出告警，绝不回退到 debug 密钥。仓库不保存 `.key`、口令、keystore 或属性文件。

### 1.6 CI

`.github/workflows/flutter.yaml` 包含 Android arm64 与 Linux x64 两个 job。Android 侧：

- 使用 CI 固定版本 SDK/NDK、宿主 Qt 6.12.1 与缓存 Qt kit；
- 安装 NDK r24 `24.0.8215888` 与 Python 3.11，缓存并运行 `npm run build:libnode:android` 产出 16 KB `libnode.so`；
- 运行 `npm run test:android-16kb`，并在 `npm run build:flutter:android` 前后分别校验 libnode 与最终 APK 的 16 KB ELF 对齐；
- 出包仍只走 `npm run build:flutter:android`，不单独覆盖优化开关；
- 不提供发布签名材料，产物为未签名 release；
- 以 `aapt2` 读取最终 versionCode，并上传单文件 artifact：`RMD-<versionCode>-android-arm64-v8a-unsigned`。

### 1.7 真机操作与调试

项目级可更新 skill 位于 [`.agents/skills/rhine-device-debug/SKILL.md`](../.agents/skills/rhine-device-debug/SKILL.md)（frontmatter 标记 `metadata.updatable: "true"`）。涉及真机安装、模式切换、UI 驱动、性能/崩溃取证时按该 skill 执行；精确命令、性能口径和排障矩阵在其 `references/` 中按需加载。

#### 设备与构建确认

```sh
adb devices -l
adb -s "$SERIAL" shell getprop ro.build.version.release
adb -s "$SERIAL" shell getprop ro.build.version.sdk
adb -s "$SERIAL" shell getprop ro.soc.model
adb -s "$SERIAL" shell wm size
adb -s "$SERIAL" shell wm density
adb -s "$SERIAL" shell dumpsys package rhine.music.database |
  rg 'versionName|versionCode|DEBUGGABLE|lastUpdateTime'
```

始终显式传 `-s "$SERIAL"`，不要写死当前调试机 serial。FullMode 可能把竖握设备旋转为横屏（例如物理 1800×2880、显示覆盖 2880×1800）；截图和输入坐标以当前原始 PNG 尺寸或 `android layout` bounds 为准。

#### 构建、安装与模式切换

```sh
npm run build:flutter:android -- --debug
adb -s "$SERIAL" install -r build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk
```

- 默认用 `install -r` 保留应用数据；除非任务明确要求，不 `uninstall`、不 `pm clear`、不降级安装。
- 构建期间若 Flick 补丁停在 `.git/modules` 只读或 `index.lock` 错误，须在具备写权限的会话重跑完整构建；结束时确认 `git -C third_party/Flick status --short` 为空。
- 模式选择（`rhine_mode`）是冷启动设置：在 Lite 设置的 `模式切换` 选 `驻派模式`，或在 FullMode 的 `设置 → 外观与操作 → 使用模式` 切换 `行动模式`。随后 `am force-stop` 并从 Launcher/`EntryActivity` 冷启，不能直接 `am start` `MainActivity` 作为首次启动。

```sh
adb -s "$SERIAL" shell am force-stop rhine.music.database
adb -s "$SERIAL" shell monkey -p rhine.music.database -c android.intent.category.LAUNCHER 1
adb -s "$SERIAL" shell dumpsys activity activities |
  rg 'topResumedActivity|mResumedActivity|rhine\.music\.database'
```

#### UI、性能与诊断证据

- 截图后用 `android screen capture` 保存并实际查看 PNG；用 `android layout --device "$SERIAL" --no-idle -p` 或 `uiautomator dump` 定位 bounds，再执行 `adb shell input tap/swipe/keyevent`。
- FullMode 性能面板用 Android `KEYCODE_F10` 打开/关闭，keycode 是 `140`（`131` 是 F1）。面板工作流：`开始收集` → `关闭` 面板 → 执行固定滑动 → 再开面板 `停止并导出`；空闲时面板显示 0–2 FPS 不是性能结果。
- 内置诊断 JSON 通常在 debug 应用的 external Documents：`/sdcard/Android/data/rhine.music.database/files/Documents/RHINE Diagnostics/`。路径含空格，远端列表/拉取必须保留内层单引号或整个参数引号：

```sh
adb -s "$SERIAL" shell "ls -lt '/sdcard/Android/data/rhine.music.database/files/Documents/RHINE Diagnostics'" | head
adb -s "$SERIAL" pull "/sdcard/Android/data/rhine.music.database/files/Documents/RHINE Diagnostics/<report>.json" /tmp/
```

- 交叉证据：`dumpsys gfxinfo rhine.music.database reset` 后复现再抓 summary/`framestats`；`dumpsys SurfaceFlinger --list` 找当前 MainActivity 层并立即在滑动末尾抓 `--latency`（仅最近 128 帧）。`gfxinfo` 的 GPU histogram 有聚合噪声，不能单独当单帧 GPU 时间。
- 报告需同时写设备/Android/APK 版本、实际滑动窗口、时间加权 FPS、P50/P95、帧尾分布、渲染分辨率和 artifact 路径，不把空闲/首帧过渡当作持续滑动结论；`run-as` 仅 debug 构建可用。
- `perfetto` trace 若无法由 `trace_processor` 分析，保留原始文件并明确标记未查询；不要编造 SQL 结论。

## 2. 平台集成

### 2.1 Activity、窗口与方向

- **EntryActivity：** `FlutterActivity`，唯一 Launcher，安装模式与启动通道，选择后写入 `LiteModeStore` 并启动目标 Activity，然后 finish 自身。
- **FullMode MainActivity：** 继承 `QtActivityBase`，`SCREEN_ORIENTATION_FULL_USER`；`configChanges` 覆盖方向/尺寸变化。`ModeLaunchSession` 要求当次启动授权，进程重建或最近任务恢复时会先回 Flutter 入口，不直接把无会话重建当作 FullMode。
- **LiteMode MainActivity：** 独立 `ModeFlutterActivity`，入口 `liteMain`，由 Flutter 处理方向与输入。
- **Lite 状态栏歌词设置 Activity：** `.lite.StatusBarLyricsActivity`，独立入口 `statusBarLyricsMain`，由 Lite 设置页通过 `rhine.music.database/status_bar_lyrics` 显式启动；不嵌入主页面树。Lite 首页首帧后预热独立 Flutter 引擎，设置 Activity 通过 `provideFlutterEngine` 挂载并复用该引擎，通道按当前 Activity 绑定/解绑，避免每次点击都冷启引擎。设置页复用高级音频设置的开关行与滑杆控件。浮窗由进程级 `TYPE_APPLICATION_OVERLAY` 视图承载，主引擎持续推送当前歌词行、翻译与播放态：播放中显示（缺少歌词显示“暂无歌词信息”），停止后等待 3 秒隐藏，宽限内恢复播放则取消隐藏；Y 上限为屏幕高度的 10%，宽度 10%–100%，字号 10–36sp，宽度不足时滚动、行切换无过渡动画，通过 X/Y 设置调整并持久化位置及宽度、字号、文字与遮罩颜色和不透明度；默认文字黑色 100%、背景白色 0%。

`RhineWindowBridge.configureWindow()` 保留 `FLAG_KEEP_SCREEN_ON`，清除全屏标志，状态栏和导航栏保持可见、透明，顶部下滑交给系统。API 30+ 使用 `WindowInsetsController`；API 28–29 只使用 `LAYOUT_*` 标志，不再用 `IMMERSIVE_STICKY` 隐藏系统栏。

FullMode 由 Qt responsive HUD 随窗口尺寸重排；Qt/C++ 不假设手机固定竖屏。`targetSdk 37` 起，Android 17 在大屏（`sw>=600dp`）上忽略 `screenOrientation`、`resizeableActivity` 与 `setRequestedOrientation` 限制，并移除了 `PROPERTY_COMPAT_ALLOW_RESTRICTED_RESIZABILITY` 停用开关；FullMode 跟随系统旋转（代码仍请求 `FULL_USER`），在平板、折叠屏、分屏和自由窗口下必须按响应式布局回归。

### 2.2 权限与清单

主清单声明：

- `INTERNET`、`ACCESS_NETWORK_STATE`
- `FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`
- `POST_NOTIFICATIONS`（Android 13+，仅影响通知显示）
- `WAKE_LOCK`（播放期间 `PARTIAL_WAKE_LOCK`）
- `SYSTEM_ALERT_WINDOW`（状态栏歌词浮窗；启用前检查，缺失时通过系统设置页按需申请，拒绝或失败时原样回传错误码与原因）
- `WRITE_EXTERNAL_STORAGE`，`maxSdkVersion=28`，仅 API 28 保存封面到共享图片目录时按需请求
- `android.hardware.usb.host`，`required=false`（UAC2 可选）

`usesCleartextTraffic="true"` 是有意保留：部分上游 MV/试听/封面地址仍为 HTTP。Impeller 在 manifest 中关闭（`io.flutter.embedding.android.EnableImpeller=false`），Flutter 侧实际走 Skia OpenGL，避开已知 Adreno 交换链设备丢失问题。

### 2.3 前台服务与系统媒体

APK 注册两个服务：

| 服务 | 所属模式 | 职责 |
| --- | --- | --- |
| `rhine.music.database.RhineMediaService` | Qt FullMode | 由 `Qt/src/AndroidMediaSession.cpp` 经 JNI 驱动，提供 MediaSession、通知、音频焦点与耳机/蓝牙动作 |
| `rhine.music.database.porting.MediaPlaybackService` | Flutter LiteMode | 基于 media-kit 的通知、音频焦点与播放期唤醒锁 |

完整链路见 [音源、播放与系统媒体链路](audio/service-chain.md)。

### 2.4 诊断、同意与缓存边界

- Flutter 启动层在 `lib/core/diagnostics/flutter_bootstrap.dart` 初始化 Sentry/Clarity 诊断桥；Android/iOS 平台判断与包装由该层统一处理。
- `lib/app/consent_gate.dart`、`lib/ui/pages/consent_page.dart` 保留启动同意流程与地区/文案契约；Android 诊断、缓存清理与平台隔离路径属于运行契约，修改入口时不得绕过或删除。
- 旧 Qt 原生 `ConsentActivity` / `RhineApplication` / Bugly 类不再进入当前 Flutter APK 构建。`android/app/build.gradle.kts` 只从 `Qt/android/src` 同步 FullMode 所需的 `RhineMediaService.java`，避免把旧原生同意实现重新编进 Flutter 包。
- Android 数据根由应用沙箱解析；LiteMode 插件桥在 Qt qrc 不可用时会从 APK assets 恢复 `MusicBridge`。路径与清理规则见 [文件系统](文件系统.md)。

### 2.5 输入与无障碍

- Qt FullMode 的触摸与拖动由 `Qt/qml/TouchInput.qml` 等方式转换为与桌面同源的指针/滚轮事件；系统返回键映射到 Escape。
- Android 命中区在 `Overlay.qml` 中按舞台像素外扩 16；播放栏 seek/volume 只扩竖向。滚动步进在 Android 放大到 75 舞台像素，列表连续滚动不受影响。
- 设置页在 Android 上不注册左侧标题“循环值”热区，只响应右侧控件，避免手指误触。
- Qt 的 Android 无障碍桥默认关闭（`Qt/src/AndroidWindow.cpp`），防止系统无障碍服务触发同步递归导致前台 ANR；`RHINE_ANDROID_ACCESSIBILITY=1` 可恢复做 A/B。代价是 TalkBack 无法读取 Qt GPU 自绘 HUD。

### 2.6 后台与生命周期

- Flutter 入口页旋转不重建宿主；入口创建、模式交接与返回入口由原生 `ModeLaunchSession` / 各 Activity 管理。
- LiteMode 播放可继续在后台运行，通知与媒体会话由前台服务持有；暂停、停止或完整销毁时释放唤醒锁。
- FullMode Qt Activity 切后台时暂停 GPU 提交，声音与系统媒体会话继续；返回前台后重放窗口配置并恢复渲染。
- 进程被系统杀死后不承诺恢复未落盘终端任务或进行中的插件安装；模式选择、会话、插件收据和用户数据按各自持久化契约恢复。

## 3. 资源与运行时架构

### 3.1 进程内 Node

Android 不允许从应用私有目录执行独立 Node。运行时以 `libnode.so`（nodejs-mobile 18.20.4）编入应用：

- Qt FullMode 由 `Qt/src/BridgeProcessAndroid.cpp` 启动进程内 Node 运行时和 Worker，通过带随机令牌的 `127.0.0.1` 连接通信。
- LiteMode 由 Flutter 侧 `PluginBridge` / `NodeRuntimeHost` 与 `android/app/src/main/cpp` 的 JNI 宿主启动同一套 `ios-runtime.cjs` 协议。
- `PluginBridge.ensureStarted` 只在业务 Worker 回报 `started` 后把运行时标记为可用；TCP 握手完成但 Worker 尚未上线时，首轮请求会等待，不会把未初始化状态误判为可服务。
- 业务 Worker 与控制 Worker 分离；业务 Worker 通过 `plugins.configure` 接收客户端版本、平台、用户根目录与禁用状态。协议与插件事务见 [插件系统](插件系统.md)。
- LiteMode 没有 Qt qrc 解包器，因此 `syncMusicBridgeAssets` 把 `output/android-resources/MusicBridge` 镜像进 APK；缺失或指纹不符时 `PluginBridge.ensureBundledBridge` 会从 assets 重建到私有目录。

### 3.2 Qt 资源与 Android 3D 副本

Android 的 Qt 资源用 `qt_add_resources` 编到 `/rhine-assets`，首次启动由 `AndroidAssets` 解包到应用私有目录，并用 `RHINE_VERSION|RHINE_COMMIT_SHA` 做标记。这样避免 `AAssetDir` 不能可靠枚举子目录的问题，也给 Node 与字体库提供真实文件路径。

Android 使用独立的 3D 输入副本 `Assets/android-3d/`。`node scripts/build-android.cjs --prepare-only` 用 `RHINE_3D_SOURCE` / `RHINE_3D_OUTPUT` 重新导出并烘焙到 `output/android-3d/`，`package-resources.cjs` 在 Android 分支优先采用其中的同名产物；`archive-*.json` 记录源 glb 的 SHA-256。桌面与 iOS 不设置这两个环境变量。

### 3.3 渲染后端与性能

Android 与桌面共用同一条后端选择原则：`RHINE_GRAPHICS` → 设置页偏好 → Vulkan 可用则优先，否则退回 OpenGL ES；FidelityFX/FSR3、D3D12 与帧生成不编入 Android。Android 默认渲染策略集中在 `Qt/src/render/AndroidRenderPolicy.h` 与 `RenderModePolicy.h`：

- 默认渲染分辨率设为 75%；最终渲染目标再乘 0.9（横屏），竖屏（宽高比 < 1.05）再乘 0.8，合计 0.72。HUD/QML 独立绘制，不享受该像素折扣。
- 启用 GLES 实例池、紧凑实例（80 B）、丢弃无人读取的深度、跳过无消费者的运动矢量收尾、Globals 差分上传。
- HUD 启用静态/动态双层缓存、脏区局部重绘与局部纹理上传（`RHINE_HUD_LAYERED` / `RHINE_HUD_DIRTY_RECT` 默认开启）；滑动列表时只重画和上传变化条带，HUD 仍保持满分辨率。`RHINE_HUD_TEXTURE_SCALE` 仅在需要额外实验时降低 HUD 纹理分辨率。
- `opticalFinalFragment.frag` 在 Android 构建时启用 9→4 合成折叠（`RHINE_ANDROID_QUAD_FOLD`），桌面与 iOS 不启用。
- 显式环境变量优先于默认值；`RHINE_ANDROID_RENDER_TUNING=0` 可整体退回旧默认与折扣，`RHINE_RENDER_SCALE` / 设置页可单独改分辨率档位。
- 冷纹理准入延迟默认 100 ms；`RHINE_TEXTURE_ADMISSION_MS=0` 可关闭延迟。非当前焦点卡片会在停稳后按预算补建标签与封面，避免灰白块。

性能面板自身会降频刷新，排查 Android 掉帧时先关闭面板，再记录 `RHINE Diagnostics` 或 `RHINE_STEP_PROBE`。详细的渲染通道与脏区策略见 [渲染架构](RENDER-ARCHITECTURE.md)。

### 3.4 打包体积与优化

Release 构建使用：

- `RHINE_ANDROID_LTO=full`（默认，可改 `thin` / `off`），关闭 CMake 默认 IPO 后显式链接分区；
- `RHINE_ANDROID_SIZE_OPT=oz`（默认，可改 `os` / `off`），加 `--icf=safe`；
- 所有 `.so` 显式按 16 KB 页对齐链接（NDK `ANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON` + `-Wl,-z,max-page-size=16384`）；
- `useLegacyPackaging=true`，让 `.so` 以压缩形式进 APK，安装时解包；
- R8 与资源压缩（Flutter Gradle 默认），由 `android/app/proguard-rules.pro` 与 `res/raw/keep.xml` 保活 QtLoader 与 JNI 入口；
- 排除不在 `libs.xml` 加载清单中的 qmltooling 调试插件。

任何裁剪都必须先对照 staging 的 `libs.xml`；`qt_libs` / `bundled_libs` / `load_local_libs` 中列出的库缺一不可。

## 4. 与其他模式/平台的边界

- Android FullMode 通过 Qt Multimedia 的 Android 后端播放；LiteMode 使用 Flick，不使用同一播放器或系统服务。
- Android 的 `PlatformFeatures` 关闭本地音乐、官方客户端交付、应用内音量与桌面窗口控制；`MusicVideo` 在 Android Qt FullMode 也关闭。LiteMode 的 MV 由 Flutter `video_player`/ExoPlayer 承载。
- LiteMode 内置 CLI Agent 终端平台与 `ncm-cli` 兼容数据桥，详见 [CLI 终端平台](CLI.md)。
- Linux Flutter 构建、MPRIS 与 GStreamer 说明见 [Linux 桌面](LINUX.md)。
- Qt 原生桌面/iOS 配置仍在共享源码中，但不属于当前 Android 发布路径。

## 5. 验证

```sh
npm run test:android-toolchain
npm run test:android-16kb
node --test scripts/test-flick-patches.cjs scripts/test-cli-terminal.cjs
python3 scripts/check-qt-project.py
npm run check:contract-freeze
npm run check:provider-literals
npm run check:android-16kb

flutter test \
  test/entry/platform_entry_test.dart \
  test/entry/entry_app_test.dart \
  test/app/android_host_contract_test.dart \
  test/basic/platform_playback_test.dart \
  test/basic/basic_media_146_test.dart \
  test/basic/playback_reporter_test.dart \
  test/lite/audio/lite_audio_link_test.dart \
  test/lite/audio/lite_flick_audio_port_test.dart \
  test/lite/audio/lite_flick_dsp_port_test.dart \
  -r expanded
```

完整 APK：

```sh
npm run build:libnode:android
npm run build:flutter:android -- --debug
npm run build:flutter:android
npm run check:android-16kb -- build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

真机仍需覆盖：首次启动与模式切换、旋转/方向锁、后台播放与系统媒体控件、USB DAC 权限/热插拔/格式回滚、插件安装与重载、通知权限拒绝、缓存清理、低内存回收和进程重启后的入口恢复。

## 6. 排障

| 现象 | 优先检查 |
| --- | --- |
| `Qt for Android kit not found` | `RHINE_ANDROID_QT` / `output/dependencies/qt-android`；先跑 `npm run build:qt:android -- --check` |
| 宿主 qmlcachegen 报 `QTypeRevision` / `IsComposite` | 宿主 Qt 与 Android kit 版本不一致；设置 `QT_ROOT_DIR` 到 6.12.1 或让脚本使用钉住的同版本工具 |
| Gradle `Unsupported class file major version` | Gradle 跑在 JDK 22+；用 JDK 17–25，JDK 21 最稳 |
| `patchQtAndroidJar` sha256 不匹配 | `javac` 不是 27.0.x；设置 `RHINE_JAVAC_HOME` / `JDK27_HOME` |
| `libnode.so not found` / 16 KB 校验失败 | 先运行 `npm run build:libnode:android`；确认 `output/native/arm64-v8a/libnode.so` 与 `output/native/libnode-build.json` 存在且通过 `npm run check:android-16kb` |
| APK 内出现 `LOAD[...] align=0x1000` | 有 4 KB 库混入；用 `npm run check:android-16kb -- <apk>` 定位文件，源码构建链走 `npm run build:libnode:android` / `npm run build:qt:android`，Flick 走补丁栈 |
| APK 安装后启动黑屏 | 检查 staging `res/values/libs.xml` 所列库是否完整、Dart target 是否为 `lib/android_entrypoints.dart`、是否残留旧产物 |
| LiteMode 黑屏但入口正常 | `liteMain` 没编入或 `lite.MainActivity` 未配置正确入口；必须走 `npm run build:flutter:android` |
| LiteMode 插件/登录不可用 | 检查 APK assets 是否有 `MusicBridge/ios-runtime.cjs`、`worker.cjs`；必要时删应用私有 `MusicBridge` 让其从 assets 重建 |
| 播放无声或通知不出现 | 先区分 FullMode（`RhineMediaService`）与 LiteMode（`MediaPlaybackService`）；拒绝通知权限只影响通知 |
| 封面/试听因 cleartext 失败 | 保留 `usesCleartextTraffic=true`，不要把 HTTP 上游地址误判为网络故障 |
| 前台滑动突然退出/ANR | 确认 Qt accessibility bridge 已关闭；仅用 `RHINE_ANDROID_ACCESSIBILITY=1` 做 A/B |
| 画面比桌面软 | Android 默认 75% 再乘方向折扣；`RHINE_ANDROID_RENDER_TUNING=0` 回退 |
| 3D 颜色异常或启动 `archive-baked-normal` 报错 | 检查 `RHINE_BAKE_NORMAL_RGBA8` 与 CMake `RHINE_ANDROID_NORMAL_RGBA8` 是否一致；重新执行准备与构建 |
| Vulkan 相关崩溃 | 先确认 Qt kit 是 6.12.1 且无旧 6.12.0 残留；必要时 `RHINE_GRAPHICS=opengl` 做设备对照 |
