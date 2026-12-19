# Linux 桌面（Flutter）

当前分支在 Linux x86_64 上以 Flutter 进程内方式运行驻派模式与行动模式，不经过 Android Activity / PlatformView。Qt 桌面版仍是仓库另一条构建路径，两者不要混用。

## 前置条件

- Flutter 3.47.x / Dart 3.13.x（CI 固定 Flutter 3.47.8）
- Flutter Linux 桌面工具链：`clang`、CMake、Ninja、`pkg-config`、GTK 3 开发包
- GStreamer 1.x 开发包：`gstreamer-1.0`、`gstreamer-app-1.0`、`gstreamer-video-1.0`；运行时还需安装基础、HTTP 与 H.264 解码插件（如 `gst-plugins-base`、`gst-plugins-good`、`gst-libav`）
- Rust stable 工具链（Flick 通过 cargokit 现场编译）
- Node.js 与 npm（插件桥运行时；若设置 `RHINE_NODE_BINARY` 则改用随包独立 Node）
- 已初始化 Flick 子模块：

```sh
git submodule update --init --depth 1 third_party/Flick
```

## 构建

```sh
npm ci
flutter pub get
npm run build:flutter:linux -- --debug --no-pub
npm run build:flutter:linux -- --no-pub
```

脚本与 `build:flutter:android` 同结构：

- release 是默认档；`--debug` 出调试包，`--no-pub` 跳过 `pub get`。
- 本地默认附 `--verbose`（`--silent` 可关），CI 下默认关。
- `--flutter-only` 只重打 Dart 层并复用上次的 Qt staging（含
  `bin/RhineMusicDatabase`、`bin/RhinePlaybackService` 与 `resources/`），
  Qt 改动过时不要用它。
- `--skip-qt` 只出 Flutter 层，驻派模式没有 `bin/rhine-fullmode`，仅供诊断。
- 脚本会先检查 Flutter SDK、`clang`/CMake/Ninja/pkg-config、GTK 3 与
  GStreamer 开发包、Rust 工具链、Node 与 Qt 6 桌面 kit；缺项时直接给出安装提示。

产物：

- Debug：`build/linux/x64/debug/bundle/rhine_music_database`
- Release：`build/linux/x64/release/bundle/rhine_music_database`

GitHub Actions 的 `Flutter Build`（`.github/workflows/flutter.yaml`）包含 Linux
job，与本地共用上面的构建入口：准备系统工具链、Qt 6.12.1 桌面 kit 和子模块后
执行 `npm run build:flutter:linux`，并上传压缩后的
`build/linux/x64/release/bundle/` 作为 `RMD-linux-x64-bundle` artifact。

必须通过 `npm run build:flutter:linux` 构建。Flick 的定制改动以 `patches/flick/*.patch` 保存在主仓库，构建脚本会在编译 `rust_builder` 前应用整套补丁，并在结束（成功或失败）后还原子模块。直接运行裸 `flutter build linux` / `flutter run -d linux` 会编译未打补丁的 Flick，导致 Dart 与 Rust 的 FFI 函数号不匹配并在播放时崩溃。

Release 包默认在运行时使用 `PATH` 中的 `node`。需要自包含分发时，在构建前设置 `RHINE_NODE_BINARY` 指向官方独立 Node 可执行文件；脚本会把 `node` 放入 `MusicBridge`，打包方还需随附对应的 Node LICENSE。

## 运行与能力

- 首次启动选择驻派模式或行动模式，选择写入 `SharedPreferences`；桌面数据、配置和缓存遵循 XDG 目录。
- 行动模式使用 Flick Rust / CPAL 音频链路，支持 EQ、动态、FX、卷积 IR 文件选择、流信息轮询和重启恢复。
- 行动模式的 `video_player` 使用 GStreamer `playbin` 解码到 RGBA 像素缓冲并注册为 Flutter 纹理；支持网络地址和本地文件、播放、暂停、定位、倍速、循环、缓冲/结束状态和错误事件。MV 音频由主播放器负责，视频播放链路保持静音。
- 行动模式的键盘绑定与平台无关（桌面、Android 外接键盘、电视遥控器同一套）：
  `Space` 播放/暂停，`←`/`→` 上/下一首，`↑`/`↓` 调应用内音量，`J`/`L`
  前后跳 2% 进度，`Q` 打开队列，`Esc` 返回，`1`–`4` 切换资料库/搜索/发现/
  设置（小键盘同样有效），`PageUp`/`PageDown` 前后翻页。输入框里的按键
  优先交给输入框，只有 `Esc` 例外。
- 驻派模式启动 bundle 内的原生 Qt 宿主，保留 Qt 桌面界面、3D 场景、独立播放服务与托盘；Flutter 入口只负责模式选择。
- 系统媒体控制通过 MPRIS（`org.mpris.MediaPlayer2.rhine`）提供，支持播放、暂停、切歌、`Seek`、`Stop`、`Raise`、`Quit` 和状态同步。
- 插件桥沿用 `MusicBridge/ios-runtime.cjs` 协议，由 Linux 进程宿主启动 Node。
- 歌曲封面保存到 `xdg-user-dir PICTURES` 下的 `RHINE Music` 目录。
- Linux 没有 Android USB 直传桥：UAC2 设备列表保持为空，硬件路由显示未连接；`uac2Settings` 接受软件 DSP 设置，避免普通音频设置事务被误回滚。

### 已知边界

- GStreamer 编解码插件由系统提供，发布包需要自行声明运行时依赖；缺少 H.264 等解码器时会在视频播放阶段返回错误。
- 当前 Linux 构建产出可重定位 bundle，不包含 Qt AppImage 打包流程。

## 验证

```sh
flutter test --no-pub \
  test/entry/platform_entry_test.dart \
  test/platform/linux_mpris_test.dart \
  test/platform/linux_platform_services_test.dart \
  test/platform/linux_plugin_bridge_test.dart \
  test/platform/linux_video_player_test.dart \
  test/platform/linux_window_test.dart \
  test/lite/audio/lite_audio_ports_test.dart \
  test/lite/audio/lite_flick_audio_port_test.dart \
  -r expanded
flutter test --no-pub integration_test/linux_video_player_test.dart -d linux -r expanded
node --test scripts/test-flick-patches.cjs
```
