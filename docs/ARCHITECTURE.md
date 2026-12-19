# 构建、模块与发行渠道

## Host 组合目标

```mermaid
flowchart TB
    HOST["Host<br/>业务协调与组合"]
    HOST --> PROVIDER["音乐服务接口"]
    HOST --> PLAYBACK["播放服务"]
    HOST --> STORAGE["存储服务"]
    HOST --> ACCOUNT["账号服务"]
    HOST --> PLATFORM["平台服务"]
    PROVIDER --> LOCAL["本地音乐"]
    PROVIDER --> BUILTIN["内置音乐来源"]
    PROVIDER -.可选.-> PLUGIN["第三方插件"]
    PROVIDER -.未来.-> MUSIC["MusicKit 等原生来源"]
    PLUGIN --> RUNTIME["Node Runtime"]
    PLUGIN --> INSTALL["插件安装器"]
    INSTALL --> MARKET["插件市场"]
    style HOST fill:#2471a3,color:#fff
    style PROVIDER fill:#2471a3,color:#fff
    style PLUGIN fill:#208754,color:#fff
    style RUNTIME fill:#208754,color:#fff
    style INSTALL fill:#208754,color:#fff
    style MARKET fill:#208754,color:#fff
    style MUSIC fill:#777,color:#fff
```

### 当前实现与差距

- 重构前，Host 直接持有进程、回包缓冲、插件目录、市场下载进度和安装暂存目录，还负责凭据规则。现在每个 Host 持有一个 [MusicProviders](../Qt/src/MusicProviders.h)，保留请求合并、缓存、账号代数和现有 UI / IPC 入口。排队时仅传递请求标识，启动后重新获取凭据。关闭时先断开进程回调，再结束运行时。
- MusicProviders 用 ProviderRegistry 组合 local、siren 及验证通过的来源，持有 [ThirdPartyPlugins](../Qt/src/PluginService.h)。插件对象持有目录、BridgeProcess 和安装会话。安装会话借用 Host 的网络和图像缓存，先于它们析构。安装完成通过信号请求 Host 协调重载。
- [AccountService](../Qt/src/AccountService.h) 处理凭据迁移、认证、分来源读写和退出。Host 保留会话和平台持久化。播放、存储和平台沿用 PlaybackConnection / AudioPlayer、AppStorage / CacheManager 和 Platform 系列接口。
- 虚线是发行目标。可以没有已安装的插件，但当前应用仍编译插件支持。内置 Siren 与本地歌词解析、注音仍通过同一个 [Worker](../MusicBridge/worker.cjs) 执行。本地文件索引仍由本地资料库负责。尚不能关闭整个插件系统或 Node。MusicKit 未注册。

## 实际构建目标与所有权

根 [CMakeLists.txt](../CMakeLists.txt) 显式列出三组源码。下图实线表示编译链接依赖，虚线表示运行时通信或可选组合。箭头指向被依赖方。

```mermaid
flowchart TD
    App["RhineMusicDatabase · main / Engine / QML / RHI"] --> Core["RhineCore · NativeApplication / HUD / Scene / MusicLibrary"]
    App --> GPU["平台呈现、着色器、可用的 FidelityFX 后端"]
    App -. 本地 IPC .-> Service["桌面 RhinePlaybackService"]
    Core --> Local["本地资料库、TagLib、渲染缓存"]
    Core -. 可选 .-> Update["AppUpdater"]
    Core --> Playback["共享播放源码 · 桌面 RhinePlaybackCore，iOS 并入 RhineCore"]
    Service --> Playback
    Playback --> Business["Host / MusicApi / MusicPlayer / 队列 / 歌词 / 公共数据"]
    Playback --> Audio["AudioPlayer / RhineAudioOutput / 音频缓存"]
    Playback --> Platform["平台实现、AppIdentity、AppStorage"]
    Playback -. 可选 .-> Telemetry["Sentry Native 或 Cocoa"]
    Audio --> Backend["Qt 输出 / RhineApplePlayback / RhineWindowsTransition"]
    Backend -. 可选 .-> DSP["RhineDsp · Rust 静态库 / C ABI"]
    Business --> Account["AccountService"]
    Business --> Music["MusicProviders"]
    Music --> Registry["ProviderRegistry · local / siren / 验证通过的来源"]
    Account --> Registry
    Music --> Plugins["ThirdPartyPlugins · PluginCatalog / BridgeProcess"]
    Plugins --> Providers["PluginInstallSession"]
    Providers --> Source["PluginMarketSource / PluginMarketRelease"]
    Providers --> Installer["PluginInstaller · 提交与恢复"]
    Source --> Package["PluginPackage · 包约束"]
    Installer --> Package
    Providers --> Control["PluginControl · 独立校验通道"]
    Plugins -. BridgeProcess .-> Worker["桌面 Node 或 iOS NodeMobile · Worker / 插件 SDK"]
    Control -. 发现、校验、初始化 .-> Validator["桌面 plugin-control-cli 或 iOS 控制 Worker"]
```

- **界面与渲染**。Engine 驱动状态和帧，NativeHud 生成绘制命令与命中区，RhiScene 消费场景数据。Qt Quick、呈现窗口、FSR 和 FG 实现留在应用目标。播放服务不链接 RhineCore、QML 或渲染资源。详见[渲染架构](RENDER-ARCHITECTURE.md)。
- **播放与存储**。桌面在线模式下，GUI 通过 PlaybackConnection 向服务发送命令并持有快照，服务持有权威队列、播放设备及播放缓存。GUI 仍有 Host、本地资料库和 UI 会话。GUI 断开通常触发服务关闭，Linux 界面重启有独立路径。离线自测和 iOS 在进程内组合。RHINE_SYSTEM_CORE 指向承载播放源码的实际目标。[音频链路](audio/service-chain.md)和[缓存](缓存系统.md)分别说明解码和单写入边界。
- **提供者与安装**。MusicApi 经 Host 到 Worker，Qt 的 ProviderRegistry 投影插件描述。PluginInstallSession 持有市场请求、下载进度和安装确认状态。PluginMarketSource 按刷新时固定的来源解析索引和发布附件。PluginControl 调用独立的插件控制程序。PluginInstaller 只负责安装提交和恢复，持锁复验由调用方传入。桌面 BridgeProcess 使用 QProcess，iOS 在进程内托管 NodeMobile。预装清单、插件执行、安装与市场是不同能力。详见[插件系统](插件系统.md)。
- **身份、更新与诊断**。AppIdentity 提供版本和提交标题，生成头只在实现中使用。更新器随 NativeHud 构造和销毁，使用自己的网络管理器。正式版在线启动 8 秒后才按偏好检查。播放服务只保留共享偏好键。Sentry 按进程初始化，失败原因由播放器分类，MusicPlayerTelemetry.cpp 负责转换和上报。Crashpad 本地诊断独立于 Sentry。
- **品牌和资源**。应用 ID、BuildIdentity、图标和平台 plist 由 CMake 和模板提供。QML 在 [Qt/CMakeLists.txt](../Qt/CMakeLists.txt) 注册，桌面资源由 [package-resources.cjs](../scripts/package-resources.cjs) 按白名单复制，iOS 由 [IOS.cmake](../Qt/IOS.cmake) 收取暂存目录。许可证随各自依赖交付。

## 配置与能力

[Distribution.cmake](../cmake/Distribution.cmake) 在查找依赖前按目标系统加载配置。默认使用 `community`。下表列出社区版能力。

iOS 和 iPadOS 可用 `RHINE_DISTRIBUTION=appstore npm run build:ios` 在 `output/appstore/` 生成独立的未签名测试包。此渠道只允许 DSP 与 SQL 缓存，禁用更新器和 Sentry，不加载任何音源，不打包 MusicBridge、NodeMobile 或插件。设置页显示暂无音源，等待 MusicKit 接入。直接使用 CMake 时请分开构建目录，避免 Xcode 增量构建残留旧文件。

设置 `RHINE_VERSION` 生成正式版本时还需传入 `RHINE_PRIVACY_URL`（HTTPS 隐私政策页面），应用在设置的存储页提供入口。提交前需完成音乐功能，按实际数据处理和第三方 SDK 复核隐私清单与 App Store Connect 信息，完成分发签名、真机验收和上传验证。

1. [platforms](../cmake/platforms) 声明 `RHINE_PLATFORM_FEATURES` 和需要的原生资源组。Darwin 对应 macOS，iOS 和 iPadOS 共用 iOS。使用目标系统，交叉编译时不会套用构建主机的规则。
2. [distributions/community.cmake](../cmake/distributions/community.cmake) 用 `RHINE_CHANNEL_FEATURES` 声明渠道允许的功能。要限制一个平台，只修改对应的平台清单。要限制整个渠道，修改渠道清单。
3. [Features.cmake](../cmake/Features.cmake) 声明公共开关。平台和渠道共同允许的选项默认开启，可通过 `-DRHINE_ENABLE_名称=OFF` 关闭。其余选项有效值固定为 OFF，包括旧构建目录中缓存的 ON。不要用 CMakeCache 中的请求值推断成品能力。

| 目标平台 | 更新器 | Sentry | SQL 缓存 | D3D12 | FidelityFX SDK | 专属资源 |
| --- | --- | --- | --- | --- | --- | --- |
| [macOS](../cmake/platforms/macOS.cmake) | 开 | 开 | 开 | 关 | 关 | Metal 时域与呈现、菜单栏图标 |
| [iOS / iPadOS](../cmake/platforms/iOS.cmake) | 开 | 开 | 开 | 关 | 关 | Metal 时域与呈现 |
| [Windows](../cmake/platforms/Windows.cmake) | 开 | 开 | 开 | 开 | 开 | ScenePostProcess 和 FSR1 |
| [Linux](../cmake/platforms/Linux.cmake) | 开 | 关 | 开 | 关 | 开 | ScenePostProcess、FSR1 和重投影探针 |

`RHINE_SCENE_POST_PROCESS`、`RHINE_WARP_PROBE`、`RHINE_MAC_MENU_BAR` 表示已有原生代码依赖的资源组，须与对应的编译分支一致。修改这三项时一并检查源文件、资源引用和链接。关闭 FidelityFX SDK 后，Windows 和 Linux 仍保留 FSR1 着色器回退。Apple 不编译 ScenePostProcess 和 Fsr3Backend，也不生成 FSR1 资源。

| 选项 | community 默认 | 控制范围 |
| --- | --- | --- |
| RHINE_ENABLE_UPDATER | ON | 更新实现、MOC、定时器、偏好、设置与动作、更新回归目标 |
| RHINE_ENABLE_SENTRY | Apple 和 Windows 开启，Linux 无 SDK | SDK、遥测实现、失败详情、诊断入口、桌面 helper 和许可证、iOS framework 与配套资源。是否实际采集还取决于端点与用户偏好 |
| RHINE_ENABLE_DSP | Apple 和 Windows 开启，Linux 关闭 | RhineDsp 静态库、平台适配、声学调音入口、AutoEQ 资源和 DSP 回归。关闭后无需 Rust 工具链，自动过渡仍可用，支持独占输出的 Windows 后端在播放设置中保留独占选项 |
| RHINE_ENABLE_SQL_CACHE | ON | 沿用 Qt Sql 和 SQLite 驱动探测，实际结果为 RHINE_SQL_CACHE。此项不保证部署工具剔除所有 SQL 插件 |
| RHINE_ENABLE_D3D12_BACKEND | Windows 开启 | 原有 D3D12 后端和链接条件 |
| RHINE_ENABLE_FIDELITYFX | Windows 和 Linux 开启 | 原有 SDK 构建请求，实际后端还取决于子模块和平台 |

桌面与 iOS 的 npm 入口通过 [distribution.cjs](../scripts/distribution.cjs) 传递渠道及上表五个功能开关。未提供的参数会清除上次 npm 构建的相应缓存覆盖。直接调用 CMake 时遵循正常缓存语义。打包读取本次生成的 `rhine-distribution.json`，其中只含渠道、更新器与 Sentry 的有效值，随构建目录保存。应用启动不读取清单。macOS 主程序的 dSYM 放在各自构建目录的 `crash-symbol-archives/` 下，上传时必须与同一目录的二进制核对 UUID。桌面和 iOS 打包仍共享 `output/bridge-build` 暂存区，须串行执行。

[PlaybackCapabilities](../Qt/src/PlaybackCapabilities.h) 描述启动时选择的输出路径。Qt 默认及 FFmpeg 路径支持受控 PCM 输出，其他 Qt 路径保守关闭相关选项。Apple 原生路径支持自动过渡，Windows FFmpeg 路径具备自动过渡和独占输出选项，两者能否同时工作仍受输出路由约束。设置表初始化和播放端使用相同选择规则，不在每帧调用设备探测。桌面两端按各自启动环境判断，尚无跨进程动态能力协商。

输出控制不能证明任意曲目可访问 PCM。缓存还取决于存储、来源授权和试听状态。频谱、均衡器和未来受限音源需分别声明并验证，不能由平台名或一种能力推导。当前没有 MusicKit 后端。

## 变更与验收

1. 先确定所有者。公共模型和业务不得反向依赖 HUD。新增源码进入对应清单，平台或可选实现用 `target_sources` 加到实际目标。跨目标影响类布局的定义必须传播到所有使用方。
2. 每个可选模块使用同一条件控制依赖获取、源文件及 MOC、链接、入口和回归目标。涉及 QML 时在 `qt_add_qml_module` 前筛选文件，同时检查 import 扫描、资源和创建路径。涉及权限时同步选择 plist 片段、文件类型与平台注册。外置程序须同步处理暂存、签名、许可证及增量包残留。
3. 使用独立目录对照默认与关闭构建，审查编译图、二进制、界面、资源和依赖。桌面执行 `qt_distribution_settings_regression` 和 [成品检查](../scripts/check-distribution.cjs)，再运行离线自测。iOS 打包通过 `scripts/audit-ios.py --distribution` 对照清单检查主程序、嵌入框架、许可证及隐私清单。标记扫描不能替代实际链接或设备验收。直接复用旧构建目录时，历史对象和测试可执行文件可能仍在构建目录内，禁止整目录分发。
4. 桌面 Actions 每个平台只运行一次 `npm run build`，默认不预装第三方插件。Linux 构建时生成 AppImage，macOS 和 Windows 紧接着用 `npm run share` 生成 ZIP 和安装程序。随后用 `--expect default` 核对发行配置，检查部署目录中的 MusicBridge 并运行 `npm test`。测试通过后直接上传先前生成的文件，避免将测试运行数据打入交付包。iOS 单独执行一次 `npm run build:ios`。正式发布复用同一次运行的四份产物。关闭更新器与 Sentry 的构建按 [README](../README.md#发行配置) 在本地独立目录验证。设置测试应验证可操作性、状态变化、持久化和禁用路径。只在明确的视觉契约下检查相对布局或选中反馈，避免绑定具体像素、颜色和字体。后端设置用独立进程验证 FFmpeg 和回退配置，不代表真实音频设备验证。
5. 新增渠道时在 `cmake/distributions/` 新建同名文件，在 `Distribution.cmake` 的 `RHINE_PROFILES` 注册名称。更新 [配置测试](../scripts/test-distribution.cjs)、[成品预期](../scripts/check-distribution.cjs) 和 CI 构建任务。未知渠道必须配置失败。新增可选功能时还要在 Features 和 npm 参数列表声明开关，按实际交付需求扩展打包清单。
6. `node --test scripts/test-distribution.cjs` 在本机计算四个平台的选择规则。桌面与 iOS 成品审计共用 [audit_render.py](../scripts/audit_render.py)，检查应保留和应剔除的资源名。另需在真实目标上验证渲染行为。
7. 桌面 `qt_provider_regression` 只链接 Qt Core，验证无插件来源、保留 ID、变体退出和卸载后路由及凭据规则清除。`RHINE_PLUGIN_CORE_SOURCES` 在应用中仍归共享播放源码。桌面 `qt_plugin_market_regression` 仅链接 Qt Core，独立验证包规则、市场来源和磁盘事务。不要给它补链业务宿主或 Node。完整流程由 `qt_offline` 和 `qt_plugin_initialization_regression` 覆盖，详见[插件系统](插件系统.md)。

## 后续阶段

1. **提供者与安装边界**。先分离 Worker 的内置路由与插件装载，给本地歌词和 Siren 建立独立执行路径。保留现有安装锁、回滚和账号隔离，验证没有安装器时文件打开、设置、命令和 Worker 控制通道全部不可达。随后才能成组选择 Node、NodeMobile、预装插件、plist 类型声明及权限。目前这些模块仍为必需。
2. **播放能力协商**。桌面先从服务发布带版本的能力快照，覆盖重连、旧服务和切曲。iOS 复用同一值类型。WindowsTransitionPlayer 持有或借用 AudioPlayer，AudioPlayer 又驱动过渡，存在双向实现依赖。拆分前需验证生命周期、回压、设备切换、缓存 pin 和无缝交接。未来仅提供播放控制的后端应显式拒绝需要原始音频的操作。
3. **呈现与品牌**。将资源集合、图标和权限模板按真实发行差异组合。继续隔离 Engine、场景快照和呈现时，先建立同机帧时间、内存、图像差异和真实 GPU 基线。保留单一渲染实现，避免只为目录分层复制资源或增加帧内调用。
