# RHINE MUSIC DATABASE

**简体中文** · [English](README.en.md)

**基于莱茵生命终端的音乐面板**

本项目是对《明日方舟》特别映像「莱茵生命：访问」终端界面的非官方复刻。

当前发布目标为 **Android Flutter 入口 + Flutter LiteMode + 纯 Qt FullMode**。Flutter 负责任务入口、模式选择和行动模式；选择驻派模式后由独立 Qt Activity 承担全部界面、3D、播放和插件运行时，不再通过 Flutter PlatformView 混挂业务页面。支持 Android 9（API 28）及以上、`arm64-v8a`。

Rhine Music Database 提供插件化多来源检索、账号登录、播放、同步歌词、关联 MV 与 Android 系统媒体控制。
Android 仓库地址：[Flutter repo](https://github.com/Rhine-Music-Database/Rhine-Music-Database-Flutter)

Rhine Music Database 提供插件化多来源检索、账号登录、播放、同步歌词、本地音乐与关联 MV。

默认支持**塞壬唱片**（官网音源）和**本地来源**，第三方音乐来源可在插件市场安装、启用或卸载。

**音质和播放取决于账号权限；本项目不提供音乐下载。**

[快速开始](#快速开始) · [功能列表](#功能列表) · [从源码构建](#从源码构建) · [Android 文档](docs/ANDROID.md)

## 架构
![面板总览](Assets/previews/panel.webp)

- **Flutter 入口：** `lib/entry/` 只负责模式选择和启动交接；`lib/lite/` 是独立的 Flutter 行动模式。
- **Android 宿主：** Flutter `EntryActivity` 负责入口，Lite 与 Full 使用独立 Activity；媒体会话由各模式自己的 Android 实现承接。
- **Qt FullMode：** `android/.../MainActivity.kt` 直接继承 `QtActivityBase`，Qt/C++ 独占窗口、HUD、3D 资料库、播放、插件和设置页面。
- **Node 桥：** Android 不允许从应用私有目录启动独立可执行文件，Node.js 运行时以 `libnode.so` 编入进程，Worker 通过带随机令牌的本地连接与控制通道通信。

Flutter 入口只做模式交接；FullMode 与 LiteMode 的 UI 所有权互斥。插件目录、凭据和缓存路径属于两种模式的共享运行契约，必须保持一致。
<table>
  <tr>
    <td width="50%"><img src="Assets/previews/detail.webp" alt="歌曲详情" /></td>
    <td width="50%"><img src="Assets/previews/lyrics.webp" alt="同步歌词" /></td>
  </tr>
  <tr>
    <td align="center"><strong>歌曲详情</strong></td>
    <td align="center"><strong>歌词页面</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/discover.webp" alt="探索" /></td>
    <td width="50%"><img src="Assets/previews/list.webp" alt="歌手页与曲目列表" /></td>
  </tr>
  <tr>
    <td align="center"><strong>探索</strong></td>
    <td align="center"><strong>歌手页与曲目列表</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/select.webp" alt="选择界面" /></td>
    <td width="50%"><img src="Assets/previews/settings.webp" alt="面板设置" /></td>
  </tr>
  <tr>
    <td align="center"><strong>歌单选择</strong></td>
    <td align="center"><strong>面板设置</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/panel_glass.webp" alt="控制面板（透明主题）" /></td>
    <td width="50%"><img src="Assets/previews/select_glass.webp" alt="选择界面（透明主题）" /></td>
  </tr>
  <tr>
    <td align="center"><strong>资料库（透明主题）</strong></td>
    <td align="center"><strong>歌单选择（透明主题）</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/detail_glass.webp" alt="歌曲详情（透明主题）" /></td>
    <td width="50%"><img src="Assets/previews/lyrics_glass.webp" alt="歌词页面（透明主题）" /></td>
  </tr>
  <tr>
    <td align="center"><strong>歌曲详情（透明主题）</strong></td>
    <td align="center"><strong>歌词页面（透明主题）</strong></td>
  </tr>
</table>



## 快速开始

### 获取应用

请从 [GitHub Releases](https://github.com/Rhine-Music-Database/Rhine-Music-Database/releases) 下载对应平台的安装包。源码构建产物位于：

```text
build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

debug 构建对应：

Apple 平台可在设置的播放页调整均衡器、前级增益、耳机串馈、立体声音效、动态压缩和限幅。音效默认关闭，修改在下次载入音轨时生效。启用音效后，需要变速对拍的过渡改用原速淡入淡出。仅处理单声道或双声道 Float32 音频，无法取得可处理音轨时保持原声。

```text
build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk
```

Android 包只包含 `arm64-v8a`。安装和升级需要使用相同签名；默认调试签名可在本机侧载，发布密钥存在时会生成可覆盖升级的签名包。

## 功能列表

勾选表示已实现；未勾选表示当前未实现，不代表承诺开发。

### 第三方音乐平台

- [x] 歌曲、专辑、歌单、歌手搜索与分页
- [x] 歌手歌曲分页与发行专辑
- [x] 扫码、手机短信验证码登录
- [x] 喜欢歌曲与收藏歌单、专辑、歌手
- [x] 创建、重命名、删除自己的歌单
- [x] 歌曲加入或移出歌单
- [x] 每日推荐、推荐歌单、排行榜、新专辑、分类歌单
- [x] 面板内播放与插件声明的官方客户端入口
- [x] 登录平台的播放生命周期与听歌时长上报
- [x] 同步歌词与逐句滚动
- [x] 歌曲评论浏览：由支持评论 operation 的插件读取；塞壬唱片可匹配可用评论来源
- [x] 关联 MV 视频播放、视频版本选择与独立播放页
- [x] 插件安装、启用、禁用、更新与回滚
- [ ] 云盘、电台

### Android 播放与系统集成

- [x] 系统 `MediaPlayer` 播放、暂停、跳转与音质选择
- [x] 播放队列、后台播放状态、通知栏和锁屏媒体控制
- [x] 耳机、蓝牙按键与音频焦点变化处理
- [x] 播放历史、搜索历史与偏好持久化
- [x] 亮色、暗色与减少动效
- [x] 原生 3D 资料库、唱片与封面场景
- [x] Android 文件导入插件包与沙箱内安装事务
- [x] 插件启用、禁用、更新、回滚后即时重载，无需重启

### 行动模式

- [x] Flick Rust/Oboe 播放、USB DAC（UAC2）直传与高级音频（DSP、AutoEQ、动态频段）
- [x] 歌曲详情与歌词、评论、队列长按重排、MV
- [x] 插件登录与平台设置直连，与完全模式共用账号与插件目录
- [x] 播放页实时显示输出采样率、位深、声道与码率
- [x] 按真实播放状态同步网易云听歌时长，上报失败不影响播放
- [x] 三维光盘盒、唱片与资料库动画
- [x] 原生全屏与窗口模式切换
- [x] Windows 主窗口按 `F11` 切换全屏。竖屏全屏时右上角常驻「退出全屏」，横屏时将鼠标移到顶部即可显示。
- [x] Windows 全屏时按 `Esc` 可退出全屏，按住不放也不会继续返回上一页。输入框、弹窗、查看器和资料库概览优先处理 `Esc`。
- [x] Windows 多屏时点击「换屏」可保留窗口模式并记住目标显示器。也可拖动全屏顶部空白处还原并移动窗口。
- [x] 按歌手或专辑分组浏览已载入结果
- [x] 多来源插件直接选择与账号、请求、缓存隔离
- [x] 播放、暂停、切歌、进度与音量控制
- [x] 播放栏歌词入口、当前歌曲歌词页面、点击歌词跳转、单曲时间校准与离线歌词缓存
- [x] 播放队列、删除待播曲目、循环与随机播放
- [x] 搜索历史、播放历史与本机偏好保存
- [x] 亮色、暗色、跟随系统与减少动效
- [x] 音质选择、试听提示与可选替代音源
- [x] Windows 任务栏歌曲信息、专辑封面与缩略图播放控制
- [x] macOS 系统媒体按钮
- [x] macOS Apple Silicon、Linux x86_64 与 Windows x64 构建和打包
- [x] 歌曲关联 MV 自动播放（桌面端）

插件协议与维护说明见 [插件系统](docs/插件系统.md)，SDK 契约见 [MusicBridge 插件 SDK](MusicBridge/plugins/sdk/README.md)。

## 从源码构建

Flutter Linux 桌面构建与兼容说明见 [Linux（Flutter）](docs/LINUX.md)。

### 前置条件

Android 构建需要：

- Flutter 与 Dart，版本以 `pubspec.yaml` 锁定为准
- Qt 6.12.1 Android kit，或仓库 `third_party/qt` 中的固定提交源码
- Android SDK，以及 NDK r27 或更高版本
- JDK 21 用于 Qt 交叉编译与 Gradle；`javapatch` 另需 `javac 27.0.x`
- Node.js 与 Python 3，用于桥接和资源打包
- CMake 3.24+ 与 Ninja

先同步 Qt 子模块：

```sh
git submodule update --init --depth 1 third_party/qt
```

Qt kit 的环境检查：

```sh
npm run build:qt:android -- --check
```

如果本机尚无可用 Qt Android kit，可由固定提交构建：

```sh
npm run build:qt:android
```

### 构建 APK
**平台产物：**

- **Windows x64：** Inno Setup 安装程序（`.exe`），支持 D3D12 / FidelityFX FSR3。WASAPI 音频处理依赖稳定版 Rust（rustup），构建前运行 `rustup target add x86_64-pc-windows-msvc`。
- **macOS：** 使用 Xcode 工具链构建与打包。Apple 音频处理依赖稳定版 Rust（rustup），macOS 需要宿主目标，iOS 真机运行 `rustup target add aarch64-apple-ios`，Apple Silicon 模拟器运行 `rustup target add aarch64-apple-ios-sim`。
- **Linux x86_64：** AppImage，默认采用 DwarFS 压缩；另支持 NixOS 原生构建（`nix-build`）。
- **iOS / iPadOS：** `npm run build:ios`，生成待签名的 IPA。

Android（Flutter）版本已拆分至独立仓库维护，本仓库仅维护基于 Qt / C++ 的 Windows、macOS、Linux 与 iOS / iPadOS 版本。

iOS / iPadOS 构建需要对应的 Qt kit、Xcode 及平台工具链。Windows 和 Linux 上的 FSR3 依赖相应子模块。macOS 与 iOS 使用 Metal 路径，无需构建 FidelityFX SDK。


**Nix-build命令:**

```
git clone --recurse-submodules https://github.com/Rhine-Music-Database/Rhine-Music-Database
cd Rhine-Music-Database/
nix-build --cores 6
```

### 发行配置

默认渠道为 `community`。沿用上面的依赖准备步骤，`npm run build` 和 `npm run build:ios` 默认保留各平台原有功能。以下为 POSIX shell 示例，直接运行 CMake 时使用同名 `-D` 参数。

```sh
RHINE_DISTRIBUTION=community RHINE_ENABLE_UPDATER=OFF RHINE_ENABLE_SENTRY=OFF npm run build
npm test
```

[平台配置](cmake/platforms/) 和 [community 渠道](cmake/distributions/community.cmake) 共同决定可用功能。[公共开关](cmake/Features.cmake) 支持 `RHINE_ENABLE_UPDATER`、`RHINE_ENABLE_SENTRY`、`RHINE_ENABLE_DSP`、`RHINE_ENABLE_SQL_CACHE`、`RHINE_ENABLE_D3D12_BACKEND` 和 `RHINE_ENABLE_FIDELITYFX`。npm 每次重置未显式传入的选项。使用 `node --test scripts/test-distribution.cjs` 可快速验证配置规则。

要并存两套桌面构建，先用默认构建准备资源，再在独立目录验证裁剪。以下以 macOS 为例。

```sh
cmake -S . -B output/trim -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$HOME/Qt/6.12.0/macos" -DRHINE_PACKAGE_APP=OFF \
    -DRHINE_ENABLE_UPDATER=OFF -DRHINE_ENABLE_SENTRY=OFF
cmake --build output/trim
ctest --test-dir output/trim --output-on-failure -R '^qt_(distribution_settings_regression|offline)$'
node scripts/check-distribution.cjs output/trim output/trim/RhineMusicDatabase.app
```

`--plugins=core` 只选择预装内容，仍包含插件系统和 Node。商店渠道尚未启用。完整选择规则、模块依赖图与新增模块验收见[架构与发行配置](docs/ARCHITECTURE.md)。

### 调试

正式 Android 产物统一走 Flutter 编排脚本，准备 Qt kit、资源、原生库和 staging 后调用 `flutter build apk`：

```sh
npm run build:flutter:android
```

debug 构建：

```sh
npm run build:flutter:android -- --debug
```
桌面构建后可单独运行 `ctest --test-dir output/qt-build --output-on-failure --no-tests=error -R "^qt_(provider_|plugin_)"`，检查来源注册与移除、账号隔离、市场解析、安装事务及登录后的初始化交互。完整的本地导入和升级回归见[插件系统](docs/插件系统.md)。

项目使用 Qt RHI 私有接口，升级 Qt 后需重新编译并验证兼容性。

不要直接调用裸 `flutter build apk` 作为正式构建入口：它会跳过资源准备、native 编译、ABI 分片参数、版本码校正和末尾 APK 审计。若 staging 与 native 均未变化，裸命令只适合快速重打 Dart 层，且必须显式带 `--target lib/android_entrypoints.dart`：Gradle 会在打包前硬校验 Qt staging 是否完整（缺 .so / rcc / jar 直接失败）以及 Dart 入口是不是那个同时含 `main` 与 `liteMain` 的文件，不满足就报错——否则打出来的包会一启动就黑屏。

完整命令、签名、缓存与故障排查见 [Android 构建与平台说明](docs/ANDROID.md)。

### 签名

默认调试签名由 `output/android-work/debug.keystore` 生成，适合本机侧载。仓库根同时存在以下文件时自动改用发布密钥：

```text
Rhine-Music-Database.key
Rhine-Music-Database.key.password.key
```

### CI

Android 构建使用独立 CI job，本机与 CI 共用 `npm run build:flutter:android`。CI 仅准备 SDK、NDK、宿主 Qt 与缓存的 Qt Android kit；产物名为 `RMD-<versionCode>-android-arm64-v8a-unsigned`。

## Android 运行与诊断

- 图形后端在启动时选择，Android 原生场景优先 Vulkan，不可用时回退 OpenGL ES。
- Flutter 入口负责模式选择；FullMode 的输入、生命周期和返回键由独立 Qt Activity 协调，LiteMode 由 Flutter Activity 协调。
- 插件桥运行在应用进程内，不依赖独立 Node 可执行文件或后台播放服务。
- Android 诊断入口、缓存清理和同意门属于现有平台隔离逻辑，不应删除。

## 数据与隐私

搜索、歌曲资料、扫码与个人音乐库请求发送至已安装音乐来源插件声明的 API 与图片域名。原始认证记录仅由 Flutter 与 Node 桥处理，保存在 Android 应用沙箱内的平台凭据接口。

会话、插件、搜索历史和播放历史保存在应用私有目录。清除缓存不会删除主题、账号、插件安装记录或用户显式保存的数据。Clarity、Bugly 等 Android SDK 的初始化受启动同意门与发行地区规则约束；登录凭据、完整搜索词、私人音乐库内容、截图与原始日志不进入普通诊断采集范围。

登录为可选功能。应用不读取浏览器或官方客户端的登录信息。

## Star History

<a href="https://www.star-history.com/?repos=rhine-music-database%2Frhine-music-database%2Crhine-music-database%2Frhine-music-database-flutter&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=rhine-music-database/rhine-music-database%2Crhine-music-database/rhine-music-database-flutter&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=rhine-music-database/rhine-music-database%2Crhine-music-database/rhine-music-database-flutter&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=rhine-music-database/rhine-music-database%2Crhine-music-database/rhine-music-database-flutter&type=date&legend=top-left" />
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=Rhine-Music-Database/Rhine-Music-Database&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=Rhine-Music-Database/Rhine-Music-Database&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=Rhine-Music-Database/Rhine-Music-Database&type=date&legend=top-left" />
 </picture>
</a>

## 参考项目

- **[LBEILC / RhineLabUI](https://github.com/LBEILC/RhineLabUI)**：特别感谢原界面、模型与场景作者，版权声明随项目保留。
- **[LyricsX](https://github.com/MxIris-LyricsX-Project/LyricsX)**：歌词获取、解析与显示分层参考。
- **[LyricsKit](https://github.com/MxIris-LyricsX-Project/LyricsKit)**：LRC、YRC、KRC 格式解析移植，`MusicBridge/lyrics-format.cjs` 单独采用 MPL-2.0，固定版本与许可随包保留。
- **[Lyrimuse](https://github.com/Yudaotor/lyrimuse)**：统一时间轴、歌词同步与录音版本匹配思路参考。

## 声明与许可

本项目在开发过程中广泛使用了 AI 辅助，仍可能存在细微或不易察觉的问题。如遇到问题，欢迎通过 Issue 反馈。

本项目保留 [MIT License](LICENSE) 与原作者版权声明。第三方字体、Qt、Flutter、Node.js 和其他依赖分别遵循各自许可证；相关许可随 Android 分发包保留，详见 [NOTICE](NOTICE)。

《明日方舟》、莱茵生命及其名称、标志与原作视觉设计的相关权利归各自权利人所有。本项目为非官方衍生作品，项目的 MIT 许可不代替第三方内容的授权。
