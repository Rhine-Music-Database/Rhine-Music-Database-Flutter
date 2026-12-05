# 重构交接：页面系统与绘制性能

> 给接手者的现状快照。约束见仓库根 `.clinerules`，本文只讲「做到哪了、下一步做什么」。

## 当前状态

- 分支 `mainline`，本地领先远端 9 个提交（未 push）。
- `flutter test test/hud/` → 1842 条全过；`flutter test test/basic/` → 869 条全过；`flutter test test/perf/` → 4 条全过；`dart analyze lib` 无 error（只有既有 warning）。
- 命令流（`commands` / `hits` / `frame`）与 Qt 契约**一字未改**，两套行为回归网（`test/hud/` / `test/basic/`）对它是逐条精确断言。

## 已经做完的五件事

**1. 歌词折行/布局预热（横屏 + 竖屏）**

- `lib/hud/modals/lyrics_panel.dart`：行级折行记忆 `lyricsPanelWrap()`（键 = 字形端口 id + 坐标空间 + 限宽 + 字号 + 字重 + 原文），`LyricsPanelPrewarm`（1 ms 预算按行分片）+ `LyricsPanelPrewarmDriver`。
- `lib/basic/basic_hud.dart` 的 `_syncLyricsPrewarm`：横屏不再直接 cancel，而是走新驱动，宽度 `stage.width * 0.44 - 59` 与绘制点同源；`dispose()` 里两个预热都要 cancel。
- 效果：横屏 400 行歌词首帧 1132 ms → 预热后 5.6 ms。

**2. 绘制分段缓存（Picture 复用）**

- `lib/hud/render/paint_stack.dart`：`paintHudCommands` 新增可选回调 `onDrawRun(canvas, run, opacity)`；状态命令（save/restore/alpha/translate/scale/rotate/clip）仍由它自己执行。
- `lib/hud/render/hud_painter.dart`：`HudStagePainter` 新增 `layerSlots` / `rawCommands`，每段按「命令行 + 当时 alpha + 端口 + 舞台」缓存 `Picture`。
- **关键坑**：状态命令不能跨 `paintHudCommands` 调用拆开执行——`clip` 会额外 `canvas.save()`，配对表是每次调用局部的。所以只能走回调方案。
- 效果：播放推进一帧（position+1000）绘制 601 µs → 43 µs。

**3. 页面身份与上下文（结构重构前两步）**

- `lib/basic/basic_page_id.dart`：`BasicPageKind`（14 种）+ `BasicPageId`（值语义）+ `basicPageIdOf()`；`build()` 的 `if/else if` 链换成 `switch (pageId.kind)`。
- `lib/basic/basic_view_context.dart`：`BasicViewContext`（state/ports/width/height/portrait/providerId/...）。
- `lib/basic/basic_hud_sink.dart`：`BasicHudSink` 从 `basic_hud.dart` 抽出，页面才能独立成文件。
- `lib/basic/pages/queue_page.dart`：队列页整页搬出，`paintQueuePage(context, sink, queueOffset)`——这是「一页一文件」的样板。

**4. 性能基线**

`test/perf/` 四个文件：`hud_frame_baseline_test.dart`（分段计时 + 页面场景）、`page_switch_test.dart`（换页逐段）、`scene_snapshot_test.dart`、`lyrics_memo_capacity_test.dart`。改任何绘制相关代码前后各跑一次。

**5. 页面一页一文件 + 注册表（结构重构后两步）**

- `lib/basic/pages/` 现在是 7 个页面文件：`queue_page.dart` / `search_page.dart` / `comments_page.dart` / `mv_page.dart` / `login_page.dart` / `provider_page.dart` / `discover_page.dart`。
- 每个页面只收 `BasicViewContext` + `BasicHudSink` + 自己那份负载；跨帧状态（如评论的 `commentsContentBottom`）改成「收旧值、返回新值」，页面自身不留状态。`localMusicEnabled` 这类平台开关进 `BasicViewContext`，页面不再单收参数。
- `lib/basic/basic_page_registry.dart`：`basicPageBuilders` 是 `BasicPageKind → builder` 表，负载收在 `BasicPagePaintScope`；`build()` 里原来 7 个 `case` 换成一次查表。
- `portraitOverlay` 与 6 个 no-op kind（`library` / `songDetail` / `lyrics` / `settings` / `plugin` / `emptyModal`）仍留 `switch`（靠 `default: break` 满足穷尽性）：前者负载是二十多个独立参数，收进 scope 会把它撑成第二个 `build()`。
- 发现页的预热方向做成延迟求值（`discoverScrollDirectionOf`）：`prefetch.sample` 会记录采样，放构造期算会让别的页面每帧多采一次。
- 效果：`build()` 从「一屏 `case` 分支」变成「算身份 → 查表 → 调用」，命令流顺序与命令形状一字未变。

## 下一步

1. **冷排版渐进化**（性能那半边，未开工）：首次看某首歌的歌词时整篇排版 60 行约 20 ms、400 行约 1.2 s。方案是首帧只排可见窗口（约 20 行），其余分片补完；代价是进页瞬间下半部分后填。**这是可见的视觉取舍，动手前必须让用户确认。**

## 已知坑（别踩）

- `layoutRebuilt`（`lyrics_panel.dart`）只反映「model 里有没有带 layout」，生产路径从不带，所以它恒为 true；不能拿它当缓存命中判据，判据是「解析时 `glyphs.wrap` 调用次数为 0」。
- 字形表在测试里要用 `BasicHudResources.load()` 加载真实数据，否则文字走回退路径、数字失真。
- `test/perf/` 的数字只能同机对比，不能跨机器比较绝对值。
- `BasicPagePaintScope`（`basic_page_registry.dart`）已有 20 个字段，再往里塞页面会继续膨胀；要收编 `portraitOverlay` 得先把它的负载包成自己的子结构，而不是直接加字段。
- 冻结契约与产品的已知漂移（`settings-platform.md` 里 `system` 主题已从产品移除）是**故意保留**的，不要"顺手修"。
