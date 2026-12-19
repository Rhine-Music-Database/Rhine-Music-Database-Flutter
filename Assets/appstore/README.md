# Echo Music Database · iOS / iPadOS 资产清单

用 `RHINE_DISTRIBUTION=appstore npm run build:ios` 构建。商店版使用
`echo.music.database` 和独立的 `output/appstore/`，应用内资源目录为
`EchoAssets`。默认构建仍使用 Community 的名称、标识、资源与输出目录。

| 项目 | 商店版处理 |
| --- | --- |
| 经典外壳 | 设置中显示“默认外观”。从原始 GLB 导出 archive-assembly 和 archive-cassette 时只跳过 Moulded_Lettering，保留其余网格和材质。不要覆盖原始模型。 |
| 透明外壳及烘焙 | 复用透明壳和不含铭文的烘焙文件。更新模型或烘焙流程后重新检查侧面。 |
| 启动 | 直接进入资料库。不编入启动时间线、启动标志、字形图稿及八段启动语音。保留选取和窗口过渡音效。 |
| 界面 | 标题、缺省封面和性能面板使用 Echo 品牌，播放器副标题只保留“音频终端”。保留项目链接和许可信息。 |
| 字体 | 使用 [华为发布的字体包](https://developer.huawei.com/images/download/general/HarmonyOS-Sans.zip) 中 HarmonyOS Sans SC 的 Light、Regular、Medium、Bold 原件及 LICENSE.txt。保留 Noto Sans Symbols 2 作为符号补充。排除 Community 字体和字形缓存。 |
| 音源 | 不打包 MusicBridge、NodeMobile 或社区音源插件。未接入 MusicKit。 |

构建时由 `scripts/audit-ios.py` 核对应用标识、资源和可执行文件。
此清单和原始设计资料不打入应用。
