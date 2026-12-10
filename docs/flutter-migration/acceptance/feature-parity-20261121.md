# 八项功能迁移验收记录（2026-11-21）

- 分支：`flutter/feature-parity`（自 `feat/flutter` 的 `64f3a15` 起，80 个提交）
- 基线口径：`flutter analyze lib/` = 0 error；`flutter test test/basic test/hud test/domain` = `+2850 -120`，失败集合为既有那批（`test/hud/paint_stack_test.dart` 34 条 `createTestImage` 守卫冲突、`test/hud/ime_test.dart` 13、`test/hud/settings_sections_test.dart` 11、`test/hud/t36/playlist_form_test.dart` 10 …）。抽查 `test/basic/interaction_133_native_test.dart` 的两条在 `feat/flutter` 干净工作树上同样失败，确认非本轮引入。
- 真机：`526f6b6d` / OPD2511 / 1800×2880 / `user_rotation=0`；截图在 `.agents/parity-20261109/builds/PORTRAIT-PORT-20261119/device16…20/`（未提交）。

## 1. 插件系统

- Qt 真值：`Qt/src/ResponsiveHudPages.cpp:683-852`（页面）、`Qt/src/ProviderRegistry.cpp:34-58`（manifest 校验）、`Qt/src/Host.cpp`（安装/回滚/卸载）。
- Flutter 落点：`lib/plugin/{plugin_models,plugin_paths,plugin_manager}.dart`、`lib/basic/basic_plugins_portrait.dart`、`android/.../porting/MediaSessionChannel.kt` 的 `pluginDir()`。
- 动作：`plugins`、`plugin:refresh`、`plugin:market:<id>`、`plugin:detail:<id>`、`plugin:toggle:<id>`、`plugin:uninstall[-confirm|-cancel]`、`plugin:rollback:<id>`、`plugin:close-detail`。
- 验证：市场走六级镜像（`pluginMarketMirrorPrefixes`，200 ms 逐级起跑对冲）拉到 4 条；安装 netease 24 文件约 3 分钟并显示 `N/M 文件 · MB · KB/s`；禁用状态写 `plugins-state.json` 冷启仍生效；重装生成 `.backup-<id>` 后回滚成功；卸载二次确认后目录清空。

## 2. 多平台切换

- Qt 真值：`Qt/src/MusicAccount.cpp:200-330`（`choose()` 的变体解析、停播、清 20+ 状态）、`Qt/src/ProviderRegistry.cpp`（`addBuiltin` + `loadManifestFallback` 的 `descriptorFields` 白名单）。
- Flutter 落点：`lib/provider/{provider_descriptor,provider_registry,provider_assets,provider_service,platform_switcher}.dart`、`lib/hud/portrait/portrait_pages_provider.dart`、`lib/basic/basic_app.dart` 的 `_loadProviders()` / `_installProviderService()`。
- 动作：`provider`、`provider:<id>`、`music:login`、`music:logout`。
- 验证：设置页 ACCESS 卡与平台页三区（音乐平台 / 第三方平台插件 / 账号与歌单）真机可达；落盘 `provider` 偏好优先于 `display.default`，装插件后不再跳台；切换时按 Qt 语义停播清队列。
- **边界**：Flutter 侧没有 Node 网关（`NodeRuntimeHost.kt` 全仓无调用点，Qt 的端口/令牌没有 JNI 或 MethodChannel 通道），资料库恒为塞壬曲库；平台切换只影响登录/评论/MV/发现页的可用性与界面。

## 3. 多平台登录

- Qt 真值：`Qt/src/MusicAccount.cpp:421-676`（`startLogin`/`prepareQR`/`pollQR`/`confirmLogin`/`sendLoginCode`/`captchaLogin`/`logout` 的逐字文案与冷却）、`Qt/src/NativeHudLibrary.cpp:271-330`（横屏面板几何）。
- Flutter 落点：`lib/domain/account/login_controller.dart`、`lib/hud/portrait/portrait_pages_login.dart`、`lib/hud/modals/login_modal.dart`。
- 动作：`music:login`、`music:logout`、`music:qr`、`music:login-method:<id>`、`music:login-send-code`、`music:login-submit`。
- 验证：`test/domain/login_controller_test.dart` 28 条（含六相位、失败映射、冷却、短信、变体键 `account-id-<provider>-<variant>`）。
- **边界**：内置平台（`siren`/`local`）没有账号体系，网关恒回「当前来源不支持该功能」；`accountKey` 已按 Qt `MusicLibrary.cpp:363-365` 加变体后缀。
- **插件平台走真实数据面**（2026-11-21 补齐，提交 `bda7a27e6`）：用户安装的插件平台（`netease`/`qq`/`kugou`/`bodian`）不再落到 `UnavailableProviderGateway`，而是
  `lib/provider/plugin_gateway.dart` → `lib/provider/plugin_bridge.dart` → Kotlin `porting/PluginBridgeChannel.kt` → `porting/PluginBridge.kt`（`ServerSocket` 行协议）→ `android/app/src/main/cpp/node_host.cpp`（JNI `dlopen("libnode.so")` + `node::Start`）→ `MusicBridge/ios-runtime.cjs` + `MusicBridge/worker.cjs` → 插件 `plugin.cjs`。
  三条从真机失败里挖出来的契约（写在这里防回归）：
  1. **插件方法参数是位置数组**，不是对象。`MusicBridge/worker.cjs:70` 调 `plugin.dispatchNative(operation, args)`，插件侧 `method.apply(api, args)`，传 `{qrKey: …}` 会让 `token` 变成对象、上游回 `400 参数错误`。
  2. **会话 cookie 必须是 `{name: value}` 对象**。`MusicBridge/core/host.cjs:8` 是 `{...message.cookies}`，传 `Set-Cookie` 行数组会被摊成 `{"0": "MUSIC_U=…"}`，扫码成功后 `account` 仍回未登录。
  3. **首帧必须 base64 套信封**：请求是 `{type:'input', session, data: base64(line)}`，响应是 `{type:'output', session, data: base64}`。
  4. `ensureStarted` 必须阻塞到握手完成（`CountDownLatch`），否则并发进来的第一个请求会看到 `running=false` 被判「插件运行时不可用」。
- 会话落盘：`plugin-cookies-<id>`（JSON 对象）写进设置偏好，重启后 `account()` 仍认得出；`_restoreAccount()` 在装配平台服务时后台恢复昵称（对应 Qt `MusicAccount::restoreCachedAccount`），所以设置页 ACCESS 卡不需要先打开登录页就能显示已登录账号。
- 验证（真机 526f6b6d）：扫码 → `802 scanned` → `803 confirmed` → 登录页显示 `已登录 / Aibeto / 账号 id / 3349683307`；`am force-stop` 冷启后仍登录；切到「酷狗音乐」再切回「网易云音乐」后 ACCESS 卡直接显示 `Aibeto / 退出登录`。
- **首启代价**：`node::Start` 冷启约 90 秒（`dlopen`/`dlsym` 各 0ms，慢在 node 自身初始化），期间登录页停在「准备二维码…」；同进程内后续请求秒回。

## 4. 评论

- Qt 真值：`Qt/src/CommentsController.cpp`、`Qt/src/ResponsiveComments.cpp`（竖屏）、`Qt/src/NativeHudComments.cpp`（横屏）。
- Flutter 落点：`lib/domain/comments/{comment_controller,comment_actions}.dart`、`lib/basic/basic_comment_mapper.dart`、`lib/hud/portrait/portrait_pages_comments.dart`、`lib/hud/modals/comments_modal.dart`。
- 动作：`music:comments`、`music:comments-close`/`comments:close`、`comments:sort:hot|new`、`comments:refresh`、`comments:retry`、`comments:load-more`、`comments:expand:<id>`、`comments:replies:<id>`、`comments:replies-more:<id>`。
- **边界**：siren descriptor 的 `operations` 里没有 `comments`，`_commentsAvailable` 因此恒 false，入口按能力隐藏——与主线 `MusicMutation.cpp:23` 的判定一致。

## 5. MV

- Qt 真值：`Qt/src/MvController.cpp`、`Qt/src/PlatformFeatures.h:23-27`（移动端 `MusicVideo = !RHINE_MOBILE && …` 恒关）。
- Flutter 落点：`lib/domain/mv/{mv_controller,mv_track_validator}.dart`、`lib/basic/basic_mv_mapper.dart`、`lib/hud/portrait/portrait_pages_mv.dart`、`lib/hud/modals/mv_modal.dart`。
- 动作：`mv:open`、`mv:close`、`mv:retry`、`mv:versions`、`mv:auto:on|off`、`mv:offset:reset`、`mv:offset:<±ms>`、`mv:version:<id>`。
- **边界**：Android 上特性位恒 false ⇒ `decodable` 恒 false，面板固定画「本机未接入视频解码」；仓库没有竖屏 MV 版式真值，几何自拟。

## 6. 喜欢 / 我的歌单

- Qt 真值：`Qt/src/LocalCollections.cpp`、`Qt/src/ResponsiveHudPages.cpp:845-1010`（savedOverview / 喜欢列 / 画廊三分支）、`Qt/src/NativeHudDetail.cpp:153-190`（详情页动作表）。
- Flutter 落点：`lib/domain/collection/local_collection_store.dart`、`lib/hud/portrait/{portrait_pages_collection_likes,portrait_pages_collection_playlists,portrait_saved_overview,portrait_playlist_picker}.dart`、`lib/basic/basic_app.dart` 的 `_BasicSettingsPreferencePort`。
- 动作：`music:like`、`music:like-current`、`mobile:mine`、`saved`、`music:collection:<lane>`、`music:result:1|2:<i>`、`mobile:play-liked`、`music:add-to-playlist`、`music:playlist-pick:<id>`、`music:create-playlist`、`music:rename-playlist:`、`music:delete-playlist:`。
- 验证：真机点心形 → 提示「已加入喜欢的歌曲」→ `shared_prefs` 出现 `flutter.panel/collections/siren.json` = `{"version":1,"provider":"siren","liked":["880380"],"playlists":[]}` → 「喜欢的歌曲」列显示该曲且计数 `01 / 01`。
- **踩坑（已修）**：`PreferenceStore` 的键白名单（`Qt/src/Host.cpp:1107-1109` 的裸键）不含 `collections/`，走 `BasicSettingsStore.write` 会被静默丢弃（心形变实心但没落盘）；改为直接走 `BasicSettingsPort` 并自带 `panel/` 前缀（该端口只校验前缀）。

## 7. 分类搜索

- Qt 真值：`Qt/src/MusicSiren.cpp:91-190`（本地分类检索与状态串）、`Qt/src/NativeHudSearch.cpp:66-117`（kind/group 动作）、`Qt/src/ResponsiveHudLayout.cpp:150-176`（终端页头）。
- Flutter 落点：`lib/domain/search/catalog_search.dart`、`lib/hud/portrait/portrait_pages_search_kinds.dart`、`lib/basic/basic_hud.dart` 的 `_portraitSearchRows()`。
- 动作：`music:kind:<i>`、`music:group:<i>`、`music:expand:<key>`、`music:group-back`、`mobile:search-submit`、`music:index:<i>`、`music:search-album|artist|playlist:<key>`。
- 验证：真机 `02 SEARCH / 档案检索` 终端页头 + 四 tab + 分组条 + `01 检索结果 / INDEX / 00` + 空态「检索音乐档案」；曲目行右列显示时长。

## 8. 播放队列

- Qt 真值：`Qt/src/ResponsiveHudPages.cpp:468-533`（竖屏队列页）、`Qt/src/PlaybackQueueCard.cpp`（横屏）。
- Flutter 落点：`lib/hud/portrait/portrait_pages_queue.dart`、`lib/hud/modals/queue_modal.dart`、`lib/domain/player/music_player.dart`（`setMode`/`removeFromQueue`/`clearUpcoming`）、`lib/basic/basic_player_preferences.dart`。
- 动作：`player:open`、`player:mode:<off|all|one|shuffle>`、`player:mode`（无载荷循环）、`mobile:queue-modes`、`player:queue:<i>`、`player:remove:<i>`、`player:clear`。
- 验证：竖屏队列页真机可达（当前歌曲卡 / 模式按钮 / 四 chip / 队列行 / 清空）；横屏走 `ModalShell(modalId: 'player')`；播放模式落 `play-mode` 偏好，冷启读回。

## 9. 顺带补掉的死链

- 发现页 + 播放历史：`mobile:nav:discover`、`mobile:history`、`mobile:artists`、`discover:tab:<id>`、`discover:item:<i>`、`discover:more`、`mobile:play-discover:<i>`（`lib/hud/portrait/portrait_discover_page.dart`、`lib/basic/basic_discover_mapper.dart`）。塞壬 descriptor 的 `discover.enabled=false` ⇒ 页面显示「塞壬唱片不提供发现页」，与主线一致。
- 歌曲操作面板：`mobile:song-options` → `lib/hud/portrait/portrait_song_options.dart`（Qt `ResponsiveLyrics.cpp:236-300`）。
- 横屏 `saved`/`discover`/`playlist-picker` 没有桌面稿，按舞台高度重采样渲染，保证内容与动作可达。
- `paintPortraitShell` 的 `ensureScale()`：painter 自己 `finish()` 会撤销画布的 `save`+`scale(unit)`，之前导致检索/发现/我的音乐三页的迷你播放条按逻辑像素画成一小团。

## 10. 仍未做 / 待裁决

- 240Hz 3D 与列表卡顿本体是 GPU fence stall；Impeller→Skia 只是止血。
- 横屏插件管理页沿用竖屏 widget 页（Qt 桌面端是 `pluginsPage` 画布版），未做桌面专用版式。
  **（2026-12-06 复核：此条已不成立。）** `lib/basic/basic_plugins_portrait.dart:952` 的
  `BasicLandscapePluginsPage` 是按 Qt `NativeHudModal.cpp:424-625` 的 modal 几何实现的双栏版式
  （面板内缩 53、两栏各自滚动），`basic_app.dart:2872` 也按横屏分发到它。

## 12. action 面审计（2026-12-06）

用 HUD 契约里的 action 字符串做比对（Qt 侧 `\.hit(...)` 字面量 vs Flutter 侧派发分支），
Qt 命中 40 条，Flutter 缺 13 条。按价值分类与处理状态：

| action | 移动端相关 | 状态 |
|---|---|---|
| `discover:section-retry:<source>` | 是 | 已补：失败态给「重试 ↗」，`portrait_discover_page.dart`，用例 `test/basic/discover_wiring_test.dart` |
| `mobile:play-archive` | 是 | 已补：与 `music:play-loaded` 同一热区，用例 `test/basic/interaction_134_native_test.dart` |
| `audio-cache:back/clear/delete:/limit:/select-all/toggle:` | 是 | 未做：Qt 侧是 `NativeHudAudioCache`(257) + `AudioCacheSession`(1225) + `AudioCacheStore`(883) + `AudioCacheCard`(271)，且 Flutter 没有音频缓存后端，属于需要新后端的功能块 |
| `settings:search` / `settings:search-submit` | 是 | 已补（竖屏）：`lib/basic/basic_settings_search.dart` 把面板模型投影成扁平命中，`BasicPortraitSettingsPage` 顶部加检索框、命中非空时替换分类排版；`settings:search` 开页进检索态、`settings:clear-search` 清空、`settings:search-submit` 按第一条命中的行动作（= Qt `settings:found:0`）。用例 `test/basic/settings_search_test.dart`。横屏 `BasicSettingsWindow` 接的是**过滤**（`basicSettingsPanelModelWithQuery`，只排命中项、空区块隐去），输入框仍在竖屏页——横屏面板是绝对坐标卡片几何，塞输入框要重排版式，暂不做 |
| `mobile:source:<lane>` | 是 | 已补：与 `mobile:lane:<lane>` 同义（Flutter 侧一直只发后者）。统一由 `basicRequestedLane()` 解析并做越界校验，用例 `test/basic/portrait_lane_alias_test.dart` |
| `desktop-lyrics:reset-position/reset-style` | 否（桌面歌词） | 不移植 |

`radio` 不是缺失功能：它是 Qt 命中项的元数据标志（`ResponsiveSettings.cpp:249` 的 `{{"radio", true}}`），
不是 action 串。

## 13. 测试健康度修复（2026-12-06）

三个 domain 测试文件此前是**语法破损**，`flutter test` 直接加载失败（一行测试都没跑）：

| 文件 | 病因 | 修法 |
|---|---|---|
| `test/domain/api_result_test.dart:116` | 测试名里的 `^[a-z.-]{1,80}$` 被 Dart 当成字符串插值（`$）`） | `\$` 转义 |
| `test/domain/directory_stack_test.dart:690` | 同上（`$（`） | `\$` 转义 |
| `test/domain/library_test.dart:643` | 同上 | `\$` 转义 |
| `test/domain/library_test.dart:44-47` | `_Host` 初始化列表写成 `: a = false : @override b = false : c = ''` | 改回 `: a = false, b = false, c = ''` |

修完后这三文件能跑了：`+171 -10`。其中 10 条是**此前被语法错误遮住的真实断言失配**，
集中在 `directory_stack_test.dart`（`enterDirectory` / `openDaily` / `loadArtistAlbums` /
`loadDirectoryPage` / `observeDirectory` / `leaveDirectory`），例如路由载荷里产品侧多带一个
`category: ''`，而测试的期望字面量没有这个键。这些需要对着冻结的 contracts 逐条裁决，
未在本轮改动。

### 13.1 这 10 条的首个根因（2026-12-06 排查）

以 `enterDirectory 在线分支建立目录、父链与导航请求` 为例：

- 测试在 `_Wire.handler` 里断言 `/native/netease/detail` 的首个实参等于 `_playlist('p9')`
  这个容器；**实际收到的是 `_song('s1')`**（`title: 曲s1`、`key: netease:song:s1`、
  多一个 `category: ''`），调用栈是 `MusicLibrary.choose → MusicApiClient.call`。
- 对照 Qt：`MusicDirectory.cpp:120-127` 的 `enterDirectory` 只在 `kind == "song"` 时走
  `choose`，否则建目录并发 detail。Flutter 的 `directory_stack.dart:89-96` 与之一致。
- `_song` 夹具带 `category` 而 `_playlist` 不带，只是夹具差异，不是产品差异
  （Qt `MusicData::item` 走的是另一套完整字段表）。
- 结论：多出来的这次 `choose` 来自 `enterDirectory` 之后的某条下游路径，本轮未定位到
  具体分支；因此没有改产品、也没有改测试期望——避免把真 bug 用改期望的方式盖掉。

其余 9 条同源（请求序列/选中项顺序），需在同一批里一起裁决。

### 13.2 已修 5 条（2026-12-06 下午）

全部是**测试夹具/桩过时**，产品侧经 Qt 源码核对无误，因此只改测试：

| 修法 | 依据 | 覆盖的失败 |
|---|---|---|
| `_Wire` 默认回包改为「回显被请求的条目」，不再固定回一条 `id: 'x'` 的歌单夹具 | Qt `detail` 语义：把调用方传进去的条目回填 | `enterDirectory kind==song`、`openDaily`、`observeDirectory` 同栏/跨栏移动 |
| `enterDirectory` 用例的 handler 按 `kind` 分派：`playlist` 回容器详情、其余按曲目回 | Qt `MusicDirectory.cpp:235-237` 详情回来后自动 `choose(songs.first)`，而 `choose` 自己会再发一次 `detail` | `enterDirectory 在线分支建立目录、父链与导航请求` |

结果：`test/domain/directory_stack_test.dart` 从 `+41 -10` 变为 **`+46 -5`**。

仍余 5 条，已确认不是同一根因，留给后续轮次：
- `loadArtistAlbums`：状态串期望 `''`、实际 `'输入关键词检索音乐'`；
- `loadDirectoryPage 每页 100 条`、`loadDirectoryPage selectAfter 递归补多页`；
- `leaveDirectory restore=true`：期望 `1`、实际 `2`（选中 lane/index 差一）；
- `observeDirectory 目标越过现有页`。

### 13.3 再修 2 条（2026-12-06 下午，第二批）

| 用例 | 错在哪 | 依据 | 修法 |
|---|---|---|---|
| `leaveDirectory restore=true 沿父链回填` | 代数断言少算一次；`detailLoading` 断言把“正在载入”当成“卡住” | Qt `MusicDirectory.cpp:624-625` 自己 +1，随后 `selectDirectory`→`choose` 再 +1（`MusicLibrary.cpp:656-657`），共两次；`choose` 会把 `detailLoading` 置真 | 断言改为 `+2` / `+2`；`detailLoading` 断言改为 `isTrue` 并注明原因 |
| `loadArtistAlbums 成功后合并` | 断言初始 `status` 是空串 | 状态串初始值是检索占位文案（`music_library.dart:1240`），不是空串 | 改成“加载前后的值相等”，保留原意（加载不写状态串） |

结果：`test/domain/directory_stack_test.dart` 从 `+46 -5` 变为 **`+48 -3`**，`dart analyze` 对该文件 `No issues found`。

仍余 3 条，全部落在分页族：`loadDirectoryPage 每页 100 条`、
`loadDirectoryPage selectAfter 递归补多页`、`observeDirectory 目标越过现有页`。

### 13.4 分页族收尾（2026-12-06 下午，第三批）

这 3 条的共同病因不是断言值，而是**测试桩的 handler 只认分页请求**：补页后
`selectAfter` 会走 `selectDirectory → choose`，而 `choose` 发的是 `detail`
（参数是条目 map），handler 里 `args.first as List` 直接抛
`type '_Map<String, Object?>' is not a subtype of type 'List<Object?>'`，
表现为“测试已经结束后又失败”（async 泄漏到后面的用例）。

修法统一：handler 先判 `args.first` 是不是 id 列表，不是就按 `choose` 的 detail 回显；
再把“请求条数”断言从 `b.wire.calls` 改成只数分页 route（排除 `/native/netease/detail`）。

结果：`test/domain/directory_stack_test.dart` **`+51` 全绿**，`dart analyze` 无问题。
`test/domain` + `test/lite` 从基线 `+853 -24` 变为 **`+1034 -20`**（多跑起来 181 条，
失败减少 4 条；剩余 20 条分布在另外 9 个文件，均已由 stash A/B 证明为既有问题）。

## 14. Lite 音频设置页测试的文案漂移（2026-12-06）
`test/lite/audio/lite_audio_settings_page_test.dart` 有 7 条失败，病因是**文案漂移**而不是逻辑：

- 证据链：`git log -S "前置放大负责余量"` 显示该串由 `4aefe0de`（完整对齐 Lite 高级音频）
  引入、在 `be1a13f9`（拆分音频高级设置页的多个功能区块）之后消失；拆分把长句标题改成了短标题
  （`前置放大负责余量，图示均衡器负责频响` → `前置放大`，`空间与时间由 Flick 原生 FX 网络处理`
  → `效果`/`启用 FX`）。
- 该测试文件里 47 条 `find.text(...)` 断言中，**11 条在当前产品代码里找不到**，其中 6 条
  （`缓冲队列`、`缓冲帧数`、`连接超时`、`三种引擎都是真实的 Flick 原生输出`、`信号路径`、
  `只作用于行动模式`）在 `lib/` 里**连关键词都没有**，说明是拆分时整段删掉的说明文字。

本轮已把能一一对应的 5 条改成现行文案（`DSD 格式`、`自动启用 USB DAC`、`补偿增益`、
`暂停时淡入淡出`、`限制器`），失败从 7 条降到 5 条。剩下 5 条要先裁决「补回说明文字」还是
「把文案断言放松成结构断言（byKey/byType）」，属于设计取舍，未擅自改动。

### 14.1 按结构断言收敛（2026-12-06 下午）

设计文档 `docs/RHINE-MOBILE-DESIGN.md` 里没有音频页文案规范，判定文案归产品所有、测试应守结构；
据此改了两处：

- 引擎 tab：`系统托管` / `低延迟` / `三种引擎都是真实的 Flick 原生输出` / `信号路径` 四条断言
  换成 `播放引擎` 标题 + 三个 `lite-engine-<name>` key（`lite_audio_engine_section.dart:64-85`）。
- `自动启用 USB DAC` 那条**删掉**：该行随拆分搬到了 UAC2 页
  （`lite_uac2_page.dart:938` 的 `lite-uac2-auto-engage`），不该在引擎 tab 上断言。

结果：该文件从 `7 条失败` 降到 **4 条失败**（`dynamics`、`FX`、`AutoEQ dialog`、`volume` 四个 tab）。

### 14.2 继续收敛到 1 条（2026-12-06 下午）

- `_tapTab` 传的是中文 tab 名（`动态`/`音量`），拆分后 tab 改成英文
  （`Engine`/`EQ`/`Dynamics`/`FX`/`Volume`，`lite_audio_settings_page.dart:37-43`），
  于是 `find.text(...).first` 抛 `StateError: Bad state: No element`。改成英文标签。
- FX 区 9 个参数标题全部收短（`左右平衡`→`平衡`、`节拍倍率`→`速度`、`高频阻尼`→`阻尼`、
  `滤波频率`→`滤波`、`空间大小`→`空间`、`湿声混合`→`混合`、`立体声宽度`→`宽度`），
  断言跟着改。
- Volume tab 里有两条断言放错/失效：`补偿增益` 属于 Dynamics tab（删掉，改断言
  `扩展`/`音量增强`）；`切歌、首次起播` 在 `lib/` 里已不存在（删除该断言）。

现在该文件 **8 通过 / 1 失败**。剩下一条 `AutoEQ dialog fits a compact phone viewport`
不是文案问题：`tester.takeException()` 拿到 **`RenderFlex overflowed by 73 pixels on the right`**，
即紧凑屏下确有横向溢出，属**产品布局缺陷**，下一轮按真 bug 排查（不是改测试）。

排查记录（2026-12-06）：该用例把 surface 设成 360×800，EQ tab 仍在弹窗下层排版。
先试了只渲染 `LiteAutoEqDialog` 的探针，但对话框依赖 `LiteAutoEqCatalog` 资源、
在离屏环境直接抛别的断言，无法隔离；再试覆写 `FlutterError.onError` 打印
`FlutterErrorDetails`，测试绑定在处理器之前就把错误收走了，拿不到
「The relevant error-causing widget was …」那段。已确认的边界：对话框自身的 Row
都带 `Expanded`，`LiteTerminalButton` 也只按 padding 定宽（`lite_controls.dart:505`），
所以嫌疑转向 EQ 区在 360 宽下自己渲染的行（`lite_audio_equalizer_section.dart:227`
的 AutoEQ 行、`:149` 的预设行）。测试文件已复原到干净状态（`dart analyze` 无问题、
8 通过 / 1 失败）。

### 14.3 定位与修复（2026-12-06 晚）

用「只 pump 一小块」的办法隔离出第一条真实溢出：

- 只 pump `LiteEqualizerSection`（360×800）→ **不溢出**；
- 只 pump `LiteAutoEqDialog`（360×800）→ **溢出 42px**，Flutter 直接点名
  `DropdownButtonFormField<String?>`（`lite_audio_equalizer_section.dart`）：
  品牌名超出 216px 可用宽度时，它的内部 Row 不会收缩。
  修法：给该 `DropdownButtonFormField` 加 `isExpanded: true`（产品修复，非改测试）。

剩下的 73px 溢出可**脱离对话框**复现：360×800 下只 pump
`LiteAudioSettingsPage` 并切到 EQ tab 就会触发，说明在页面/EQ 布局里。
这次拿不到「relevant error-causing widget」的原因找到了：dump 出来的
`RenderFlex` 是 `DISPOSED / DEFUNCT` 状态——溢出发生在 `AnimatedSwitcher`
换掉旧分区的那一帧，旧子树已 dispose，所以链路里没有可读的 widget 归属。
下一步按“页面外壳逐块隔离”的办法二分：`LitePageHeading` / `LiteAudioGuide` /
`LiteSegmentedTabs`（5 个 tab 在 360 宽下每格仅约 72px）分别单独 pump。

### 14.4 73px 溢出已定位并修复（2026-12-06 晚）

二分结果：360×800 下**连 engine tab 都溢出**，所以与 EQ 无关，是页面外壳。这次
`relevant error-causing widget` 直接点名：

```
Row Row:file:///…/lib/lite/widgets/lite_controls.dart:768:14
```

即 `LiteSectionHeading` 的 Row：`[序号徽标][12][标题][Spacer][caption]`，标题与 caption
都按固有宽度排版，中间那个 `Spacer` 在有负剩余宽度时救不了场——360 宽下
「USB 音频 UAC2」+「DEVICE / FORMAT / ADVANCED」这类组合直接溢出 73px。

修法（产品修复）：标题改成 `Expanded` + 省略号，caption 用 `ConstrainedBox(maxWidth: 160)`
+ 省略号并右对齐，去掉 `Spacer`。

结果：`lite_audio_settings_page_test.dart` **9/9 全绿**；`test/lite` + `test/domain`
从 `+1034 -20` 变为 **`+1042 -12`**（同时修好了 `lite_settings_navigation_test.dart`
那 1 条，它也是这个标题行在紧凑屏下的溢出）。

基线对照：`flutter test test/domain test/lite` = `+853 -24`，在应用本轮改动前
（`git stash`）与之后完全一致，说明那 24 条（含上述 3 个加载失败）都是既有问题。

## 11. 后续补掉的两处（2026-11-21 下午）

- **进程内只允许一份 Node 运行时**（`4422bf4fc`）。真机两次 `SIGTRAP`（07:53 / 08:03）栈都是
  `v8::internal::trap_handler::EnableTrapHandler(bool)+40` ← `node::InitializeOncePerProcess` ←
  `node::Start`：Qt 的 `BridgeProcessAndroid::launch()` 不知道 Flutter 的 JNI 已经起过 libnode。
  修法是 JNI 里 `setenv("RHINE_NODE_IN_PROCESS","1",1)`，Qt 的 `launch()` 见到该变量直接返回 false
  （日志 `embedded node runtime already owns the process; skipping second start`）。验证：冷启一次
  `RhineNodeHost: node::Start(4)` + `handshake ok` + `RHINE_QT_EMBEDDED_SCENE_READY 2551x2041`，无第二次启动、无新崩溃。
- **封面查看器（`viewer`）真机已验证**：竖屏与主线一致**不可达**（Qt compact 只在 `source["viewer"]` 为真时画 viewer 页，
  `ResponsiveHudPages.cpp`/`ResponsiveLyrics.cpp` 里都没有发 `viewer` 的按钮），横屏详情页左下有 `查看封面 ↗`。
  实测横屏点开后：`← 返回音乐 ESC | 致未来的花信 A Flower Letter for the Future / 封面 | 344567846 | 360° |
  清晰 | 磨砂 | 原始视角 | 封面正面 | 复位视角 ↗`，`清晰`/`封面正面`/`原始视角` 都有可见响应，
  进程 pid 全程存活、无 fault 0x28 ⇒ **该条旧账可结案**。
- 横屏能力本次用 `adb shell wm size 2880x1800` 覆盖验证（`wm size reset` 还原）；临时给 Manifest 加
  `android:screenOrientation="landscape"` 在该 ROM 上不生效，已还原，未提交。

## 15. 登录文案对齐 Qt（2026-12-06 晚）

`test/domain/login_controller_test.dart` 有 4 条失败，全部是产品文案比 Qt 短：

| 位置 | 原来 | Qt 真值 | 处理 |
|---|---|---|---|
| `login_controller.dart:735` | `验证码已发送` | `MusicAccount.cpp:481`：`验证码已发送，请查看手机短信` | 改产品（同仓库 `login_session.dart:600`、`music_library.dart:3726` 本来就是长文案） |
| `login_controller.dart:502` | `已扫描，请确认` | `MusicAccount.cpp:699`：`已扫描，请在手机上确认` | 改产品 |

结果：该文件 **28/28 全绿**；`test/domain` + `test/lite` 从 `+1042 -12` 变为 **`+1046 -8`**。
（`lite_account_page.dart:373` 仍用短文案 `已扫描，请确认`，属移动端自有 UI、未动。）

剩余 8 条分布在 6 个文件：`siren_catalog_test`（3）、`lite_song_page_test`、
`lite_flick_audio_port_test`、`credential_test`、`lyrics_test`、`player_queue_test`（各 1）。
## 16. domain/lite 剩余失败清零（2026-12-06 深夜）

一次性收掉 8 条里的 7 条，逐条都先判定"产品错还是测试错"：

| 文件 | 病因 | 判定 | 处理 |
|---|---|---|---|
| `siren_catalog_test`（3 条） | 夹具只给 albums/playlists、不给 songs，命中产品与 Qt 一致的"曲库未就绪提前返回"分支 | 测试夹具不真实 | 给夹具补 songs（album 分支另补 albums，因为 lane 4 判的是 albums） |
| `credential_test` | `_FakeStorage` 把契约里的失败返回值 `-1` 当成成功（`if (writeResult >= 0) return`，-1 落到成功分支） | 测试桩语义反了 | 改成 `int? writeResult`：null=正常写入，给值原样返回 |
| `lyrics_test` | 产品为了容忍调用方十进制累加，写了 `< 0.1 - 1e-9` | 产品偏离 Qt（`MusicPlayer.cpp:910` 是严格 `< 0.1`） | 改产品：去掉 epsilon，注释改成说明必须与 Qt 一致 |
| `player_queue_test` | `contains(['seek', 3000.0])` 拿字面量 List 比较，Dart 的 List 不重写 `==` | 测试写法错 | 改成 `contains(equals(...))` |
| `lite_song_page_test` | 断言 `lite-detail-orb` 存在，但该占位圆点已在产品里注释掉（`lite_player_page.dart:457-466`） | 测试陈旧 | 删除该断言并注明原因 |

结果：`test/domain` + `test/lite` 从 `+1046 -8` 变为 **`+1053 -1`**。
唯一剩下的 `lite_flick_audio_port_test.dart` 是 Windows 路径分隔符差异
（期望 `/music/...`、实际 `\music\a`），此前已用新旧 Flick pin 的 A/B 证明与改动无关，
属平台相关断言，未改。
## 17. 第 22 轮：全仓基线后续修复（`74957231` 之后）

全仓一次跑（`flutter test`，10:35）基线 **`+4353 -131`**。逐簇定位后：

| 簇 | 条数 | 病因 | 判定 | 处理 |
|---|---|---|---|---|
| `test/hud/paint_stack_test.dart` | 34 | `createTestImage` 在 `testWidgets` 的 fake-async 区裸 `await` 会死锁（探针：裸 await 10 分钟不返回，`tester.runAsync` 包装立即返回）；首条超时后 guard 未释放，后续 33 条全部 `Guarded function conflict` | 测试写法错 | 两处改为 `tester.runAsync(...)`；弧切线断言按 float32 精度放宽 `1e-6 → 1e-3` |
| `test/hud/t32/semantics_test.dart` | 3 | `addTearDown(handle.dispose)` 在当前的 flutter_test 里晚于 end-of-test 校验执行 → 三处都报 `A SemanticsHandle was active at the end of the test` | 测试写法错 | 改为在用例体内显式 `handle.dispose()` |
| `test/hud/ime_test.dart` | 10 | `describeEffect` 用 `effect.text ?? ''`，而全文件 11 处期望都以 `-` 表示"无文本"；另有 3 处 `inputFormatters!.single` 在产品新增默认 formatter 后抛 `Bad state: Too many elements` | 测试投影与产品演进不同步 | 投影改 `?? '-'`；断言改 `whereType<LengthLimitingTextInputFormatter>().single` |
| `test/hud/settings_sections_test.dart` | 11 | ①`archive-mask` / `vsync` 的默认值是用户要求的故意偏离（Qt 50/on → 本项目 0/off），测试仍按 Qt 断言；②`settingsNormalizeValue` 只在显式 `steps` 非空时吸附档位，而 Qt 的候选集是 `numericValues()`（含 minimum/step/maximum 推导档位） | ①测试旧 ②**产品偏差** | ①测试改 `'0'` / `'off'` 并注明出处；②产品改用推导出的档位表 |

产品改动：`lib/hud/modals/settings_modal.dart` 的 `settingsNormalizeValue` 整数分支
改用 `settingsNumericValues(descriptor)` 作为吸附候选集（`archive-mask` 的 `55 → 50`、
`56 → 60`、`999 → 100` 恢复与 Qt 一致）。`dart analyze lib` 仍 0 error。

结果：`paint_stack` 34/34（10 分钟超时 → 1 秒全绿）、`semantics_test` 18/18、
`ime_test` 68/71（13 → 3）、`settings_sections_test` 61/71（11 → 10）。

未解（下一轮）：
- `ime_test` 剩 3 条：断言 `发送短信验证码` / `提交表单` / 搜索占位三条语义标签，
  但用例宿主只挂了 `TextInputOverlay`，没挂 `RhineSemanticsLayer`，按钮标签无人发布；
  字段标签也仍命中不到。需先决定是补宿主语义层，还是把这些断言移到
  `test/hud/t32/semantics_test.dart`（那里 `RhineSemanticsLayer` 已能命中同名标签）。
- `settings_sections_test` 剩 10 条：3 条在偏好注册表（`settingsSwitchTarget(theme, 'system')`
  期望 `light`、实际 `dark`），8 条在 performance/storage/update/footer 自定义区与整卡裁剪，
  需逐条对 `NativeHudSettings.cpp:310-379` 与 `SettingsCard.cpp:294-327` 判定。
- `playlist_form_test` 10 条、`basic_art_cache_worker` 6 条、`lib/hud` 其余簇尚未定位。
## 18. 第 23 轮：playlist_form 与偏好默认值的收尾

| 簇 | 条数 | 病因 | 判定 | 处理 |
|---|---|---|---|---|
| `test/hud/t36/playlist_form_test.dart` | 10 | 宿主的 `SizedBox` 按 Qt 舞台 1920x1080 摆位，但 `flutter test` 默认表面是 800x600，提交按钮落在 `Offset(1452, 548)`，`tap()` 明确告警"would not hit test"；于是所有"点提交"的用例端口一次都没被调用 | 测试环境尺寸缺失 | 文件内加 `_pump()` 帮助函数：`setSurfaceSize(1920x1080)` + `addTearDown` 还原，28 处 `pumpWidget` 全部改走它 |
| `test/hud/settings_sections_test.dart` | 3 | `theme` 的"跟随系统"已按用户要求移除，只剩亮/暗两档，残留 `'system'` 先归到亮色；测试仍按 Qt 三档时代断言 `switchTarget('system') == 'light'`、`nextValue('system') == 'system'`、`archive-mask` 恢复到 50 | 测试旧 | 改为 `'dark'` / `'dark'` / `'archive-mask:0'`，并在断言旁写清两档语义 |

结果：`playlist_form_test` **43/43 全绿**（33 → 43）。`settings_sections_test` 最后一次实测是
62/71；此后又改了两处（`nextValue(theme,'system')` 与 `archive-mask:0` 的恢复默认断言），
**这两处改动尚未跑验证**——切换到文档分支时中断了，下一轮回到 `feat/audiolink` 需重跑一次确认。

当前仓库状态：分支 `repo/docs` = `feat/audiolink`（`74957231`）之上的文档提交，工作区里的
第 23 轮代码/测试改动仍在 `stash@{0}`（`wip-round23-docs`），未提交。
## 19. Flick 上游追平（2026-12-06）

`third_party/Flick` 从 `a5408bc0aa32110eb88fa9c08205317fccaaea88` 追平到上游 `main` 的
`cb2b505e75e45194a501892e058cc025b2cc8b28`（0.24.0-beta.1，30 个提交，67 文件 +6193/−931）。

那 30 个提交只动了上游自己的 `lib/`、`test/`、`.impeccable/`、`DESIGN.md`：
引导页音乐目录导入、有线输出的听力安全提示与 USB 音量交接、Diffuse 壁纸安装提示、
参数均衡器条带面板、设置搜索目录。`rust/`、`rust_builder/`、`assets/`、各平台目录**零改动**。

本仓库对 Flick 的消费面只有两处：`pubspec.yaml` 的 `path: third_party/Flick/rust_builder`
与 `third_party/Flick/assets/autoeq/`；`lib/` 里没有任何 `package:flick/` 引用。因此上游
Dart 层改动对宿主零影响，FFI 契约不变。

验证：`dart analyze lib` 0 error（33k 条告警全在被一起扫描的 vendored `third_party/Flick`）；
`lite_flick_audio_port_test` / `lite_flick_dsp_port_test` / `lite_audio_settings_page_test`
16/17 通过，唯一失败是已知的 Windows 路径分隔符用例（期望 `/music/…`、实际 `\music\…`），
与此前用新旧 pin 做的 A/B 结论一致。

文档同步（提交 `54a6050b`）：`NOTICE` 的固定提交改为新 pin；`docs/ANDROID.md` 补 Flick
子模块与 Rust 工具链前置条件、`librust_lib_flick_player.so` 的构建路径、bindgen 需要
NDK sysroot，以及 §2.5 行动模式走 Flick Rust/Oboe 而非 Qt/MediaPlayer；`docs/audio/service-chain.md`
声明只覆盖完全模式并指向 Lite 设计文档；`lite-audiolink` 的设计与计划补 pin 与消费边界；
`AGENTS.md` 索引新增 Lite 音频链路与本文档两个入口。

分支状态：`repo/docs` = `feat/audiolink` + 文档提交，合并时无冲突（没有发生三方合并，
`git merge feat/audiolink` 报 already up to date，`git diff feat/audiolink HEAD` 只有文档改动）。

## 20. 对齐 `mainline`（2026-12-10）

本节只记录 `45cd22a14..mainline` 的事实与文档对齐，不代表新增测试或真机验收。

- 范围：`45cd22a14..df649f3f8`（`mainline`），527 个提交，499 个文件，`+98734/−31122`。
  主体是纯 Qt FullMode（`Qt/src` 169 文件）与 LiteMode（`lib/lite` 66 文件）；`lib/domain` 删除
  `music_library`/`search_controller`/`siren_catalog`/`account_manager`/`credential_store` 等
  Flutter 资料库领域层，业务权威移到 Qt `MusicLibrary`/`MusicApi`。
- 入口：`lib/main.dart` 只剩 `runRhineApp(EntryApp())`；`lib/android_entrypoints.dart` 同时导出
  `main` 与 `liteMain`，FullMode 由 `.MainActivity : QtActivityBase` 独立承担，不再有 PlatformView 混合宿主。
- 模式与宿主：`EntryActivity`（Flutter）→ Lite `.lite.MainActivity`（Flutter）或 Full `.MainActivity`（Qt）。
  两个 Flutter Activity 的 `enableOnBackInvokedCallback=false`，Full 为 `fullUser` + `singleTop`，
  无会话启动回退入口（`ModeLaunchSession`）；入口旋转不重建 Flutter 引擎。
- 音频：Full 走 Kotlin `BasicAudioChannel`/`android.media.MediaPlayer`；Lite 走 Flick Rust/Oboe
  （`lib/lite/audio/flick/*`），UAC2 直传在 `FlickUac2Backend.kt`。系统媒体会话两种模式共用第 4 节链路。
- 插件：`PluginBridge`/`PluginBridgeChannel` 支持运行时重载（`pluginsReloaded`），宿主销毁时摘掉通道；
  APK 由 `syncMusicBridgeAssets` 把 `output/android-resources/MusicBridge` 镜像为 assets，Lite 无 Qt 也能起桥。
  Lite 登录与平台设置直接走插件桥（`2c4460253`）。
- 设置：界面配色只有亮/暗两档，「跟随系统」已移除，旧偏好 `system` 归到亮色
  （`lib/hud/modals/settings_modal.dart` 的 `SettingsStorageType.theme` 分支）。音量改为跟随系统媒体音量。

文档同步：`README.md` 功能列表去掉「跟随系统」、补行动模式能力；`docs/文件系统.md`、
`docs/插件系统.md`、`docs/audio/service-chain.md` 改为「Flutter 入口 + 独立 Qt Activity」口径。

未验证：本轮只核对源码与提交历史，未构建 APK，也未重跑 Flutter/Qt 测试；上文第 17–19 节的
测试数字仍是当时的局部结果。

## 21. 依赖同步与 LiteMode 听歌上报（2026-12-10）

本节记录当前 `android/entrypoints` 分支上的依赖同步和网易云播放上报实现，不改变上文的 Qt/Flutter
历史测试结论。对应提交为 `ee77d2702`、`ffefd68be`、`ac15bb31f`、`595e6b4ae`、`5a924a659`、
`ffccdcd1a`、`4be2acbe5`。

### 依赖与上游

- `third_party/Flick` 从 `cb2b505e75e45194a501892e058cc025b2cc8b28` 追到
  `c6cb115fcff04cad98e45165a8b9cb27aec9bb60`，共 76 个提交。变化集中在 `rust/src` 的音频、
  DSD 与 UAC2 实现（`+5734/−621`）；`rust_builder/` 与 `assets/autoeq/` 无变化。
  `patches/flick/0001-audio-stream-info.patch` 已按新 Rust 源重铺，正式 Android 构建脚本完成补丁应用与还原。
- Flutter 依赖提交 `ee77d2702` 更新了 lockfile 与 `freezed_annotation`，包括 `jni 1.1.2 → 1.2.1`、
  `shared_preferences_foundation 2.5.7 → 2.6.2`、`video_player_avfoundation 2.12.4 → 2.12.6`
  及对应的代码生成依赖。当前发布路径仍只使用 Android `arm64-v8a`。
- `Rhine-Plugin-Market` gitlink 同步到远端 `main` 的 `4651f573`。该提交加入网易云播放记录与
  听歌时长同步，同时包含酷狗修复。插件仓库与主仓的 SDK 契约锁定到同一版本。

### 播放上报链路

- `BasicPlaybackReporter` 从 Lite 的 `BasicAudioState` 读取播放、缓冲、错误、位置与完成状态，
  只在实际播放时累计时长。默认累计真实播放 3 秒后发送 `start`，之后约每 30 秒发送 `progress`，
  播放状态变化发送 `state`；自然结束、切歌、切换来源、停止和 `dispose` 发送 `finish`。
- 本地音乐、试听/预览、来源切换中或插件未声明 `operations.playbackReport` 时不发送；
  未登录和账号权限不足由平台适配器返回结构化未上报结果。
  上报异步执行，失败只记录安全诊断，不改变播放器、队列或界面状态。
- 网易云适配器维护同一 `playId` 的会话状态。`start` 同步 relay、`_plv` 和首次歌单播放计数；
  `progress`/`state` 同步 relay；`finish` 上传 `_pld`，自然结束标为 `playend`，切歌标为
  `interrupt`，重复结束、零时长和限流返回结构化跳过结果。
- 调试日志统一带 `[playback-report]` 前缀，只含 provider、事件、`playedSeconds`、
  `progressSeconds`、`totalSeconds`、`reported`、`skipped`、`reason` 和步骤布尔值。

### 验证

- 插件回归 `node --test scripts/test-netease-playback-report.cjs`：10/10 通过。
- Flutter 定向测试 `flutter test --no-pub test/basic/playback_reporter_test.dart test/domain/remote_search_test.dart -r expanded`：7/7 通过。
- `git diff --check HEAD` 通过；`npm run build:flutter:android -- --debug --silent` 成功生成
  `build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk`。
- 用户手动播放网易云歌曲并提供实时日志：`start` 返回 `reported=true`，步骤为
  `{relay: true, plv: true}`；多次 `progress` 与 `state` 返回 `reported=true`、
  `{relay: true}`；切歌时 `finish` 返回 `reported=true`、`{pld: true}`。

### 边界

- 用户完成了真机播放和日志取证；本轮文档更新没有再安装 APK、操作设备或重跑测试。
- 上报状态只在进程内维护，不包含离线重试或强制结束后的补偿。系统直接杀掉进程时，未发送的
  `finish` 可能丢失。
- 日志成功证明网易云适配器的当前上报路径可工作，不等于所有账号、音质、网络条件或长时间播放均已覆盖。
