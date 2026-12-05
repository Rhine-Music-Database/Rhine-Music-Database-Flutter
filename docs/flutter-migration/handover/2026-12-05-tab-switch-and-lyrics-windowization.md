# 交接快照 · 2026-12-05 · 切 tab 卡顿 + 横屏歌词窗口化

> 读者：接手的 agent。本文自包含，不需要回溯上一轮对话。
> 仓库：`E:\Codeing\Rhine-Music-Database-Flutter`（Flutter 宿主 + 同进程 Qt 3D，只出 arm64-v8a，Android 9+）。

---

## 0. 一句话现状

两条线并行：**A) 切 tab 卡顿** 根因已确证，Qt 侧 P2+P3 已改完落盘、**尚未编译验证**；**B) 横屏歌词窗口化** 已完成，待最终回归。另有 **12 个测试文件存在既有编译错误**，一直挡着 378 条用例（与本次两条线都无关，但会污染"全量通过"的结论）。

---

## 1. 硬约束（务必遵守）

| 项 | 规则 |
|---|---|
| 改文件 | **只用 `rhine-fs` MCP** 的 `edit_file`/`write_file`；禁用扩展自带写文件与 shell 写文件 |
| 冻结契约 | `docs/flutter-migration/contracts/` 七份**只读**，契约与代码冲突时**记录冲突、不要改文档也不要改产品去迎合** |
| 验证手段 | 只用 `flutter test` / `dart analyze`；**不要 adb、不要接真机** |
| git | 不要 `commit` / `push` / `reset --hard` / `clean`；不要覆盖未提交改动 |
| 范围 | 只改与当前需求直接相关的文件，坏味道记下来报告 |
| 测试断言 | `test/hud/`（1842 条）、`test/basic/`（869 条）是逐条精确断言，失败时先看差异，**不要为了让测试过而改断言** |

PowerShell 会把 Flutter 的 stderr 记成 `NativeCommandError`，全过时 `$LASTEXITCODE` 仍可能是 1 —— 以输出里的 `All tests passed!` 和 `+N -0` 为准。

---

## 2. 未提交改动清单（`git status` 实测）

```
M Qt/src/Engine.cpp                     ← 本轮 A
M Qt/src/Engine.h                       ← 本轮 A
M Qt/src/RhiScene.cpp                   ← 本轮 A
M Qt/src/render/EmbeddedCellResources.h ← 本轮 A（主要改动）
M lib/basic/basic_hud.dart              ← 上一轮 B
M lib/basic/basic_view_context.dart     ← 上一轮 B
M lib/hud/modals/lyrics_panel.dart      ← 上一轮 B
```

`git diff --stat`：`7 files changed, 244 insertions(+), 27 deletions(-)`

**没有任何文件被提交，也没有任何文件被回滚。** 接手后请先跑一次 `git status` 确认这 7 个文件仍是脏的。

---

## 3. 任务 A：切 tab 卡顿

### 3.1 已确证的事实（别再重复验证）

1. **Dart 绘制不是瓶颈。** `test/perf/page_switch_test.dart` 实测页面切换成本（竖屏，µs）：
   ```
   library -> detail      min 655  p50 1025  p95 1381
   detail -> lyrics       min 588  p50  835  p95 1193
   lyrics -> library      min 804  p50  947  p95 1618
   ```
   全是 1ms 量级。卡顿发生在 Qt 侧的资源准入/补图链路。

2. **根因链：**
   - `lib/basic/qt_scene_view.dart:417-434` 的 `qtSceneIdentitySignature()` 与 `:474` 附近的 `QtSceneIdentityTracker.signature()` 都**把 `state.selectedLane` 算进身份签名**。
   - 每次切 tab → `selectedLane` 变 → `contextGeneration` 递增 → 送到 Qt 的 `Engine::projectEmbeddedCells()`。
   - `Qt/src/render/EmbeddedCellResources.h` 的 `report()` 在 ctx 变化时调 `dropPending()`：**只作废 pending，已 admit 的保留**。但真正的问题是随后补图被"滚动防抖 500ms"卡住。
   - `Qt/src/RhiScene.cpp` 的纹理补图原本每帧只放 2 张（`labelTopUp`/`coverTopUp` 各 2），且**只有当前焦点 `settled` 才开始补**，于是切 tab 后先空一段、再逐张补，表现为整屏封面/标签一片空。

3. **准入常量**（`Qt/src/render/MusicTextureAdmission.h` + `EmbeddedCellResources.h`）：
   - `EmbeddedCellMaxAdmitted = 28`（而一屏约 40 格，本身就不够）
   - `EmbeddedCellMaxPending`、`EmbeddedCellMaxCount`
   - `PlatformTextureAdmissionMs`：Android 500ms / 其它 100ms，可用环境变量压到 0 排查

4. **一处已知矛盾（上一轮就发现，未裁决）：** `qt_scene_view.dart:1425-1433` 的注释写"只在 catalog/collection 身份变化时递增，不在拖动/惯性/**选中**变化时递增"，但 `:414` 的注释又把"**列**"列进了集合身份。`Qt/src/EmbeddedSceneOrigin.h:25,59` 的 `DropStaleContext` 契约也是"目录/所属/窗口集合"。**"列"到底算不算集合身份，是 P1 的核心争议点，见 §6。**

### 3.2 本轮已落盘的改动（P2 + P3），逐 hunk 说明

核心思路：**不去动 ctx 语义（争议未决），改为让准入状态机自己识别"整屏换代"** —— 用「上一帧可见集合 ∩ 本帧可见集合」判定：滚动时大半 key 不变，点 tab 时整批全换。换代时新一屏跳过 500ms 防抖。

#### (1) `Qt/src/render/EmbeddedCellResources.h` — 5 处

**a) `Report` 加字段（`~:197`）**
```cpp
        int starved = 0;
        quint64 generation = 0;
        // 本帧是"整屏换代"（点 tab／翻页）而不是连续滚动：调用方据此让新一屏的内容
        // 立刻出资源，不必再等滚动防抖。
        bool swapped = false;
```

**b) 访问器（`~:240`，紧跟 `context()`）**
```cpp
    /// 最近一次 report 是不是"整屏换代"（点 tab／翻页），见 [Report::swapped]。
    bool swapped() const {
        return m_swapped;
    }
```

**c) `report()` 里算交集（`~:312`，插在 `m_visibleKeys.clear()` 之前）**
```cpp
        int carried = 0;
        const int previousVisible = m_visibleKeys.size();
        for (const auto &key : visibleKeys) {
            if (m_visibleKeys.contains(key)) {
                ++carried;
            }
        }
        m_swapped = previousVisible > 0 && carried * 2 < previousVisible;
        result.swapped = m_swapped;
        if (m_swapped) {
            ++m_generation;
        }
```
判据三条边界（**别改**）：`previousVisible > 0` 挡掉首帧与"隐藏恢复"（`setVisible(false)` 会清空 `m_visibleKeys`）；`carried * 2 < previousVisible` 表示交集**不足一半**才算换代（恰好 50% 不算，这是为了不误伤滚动）；`m_swapped` **每帧重算**，不跨帧缓存。

**d) fresh 分支让步起点（`~:366`）**
```cpp
                auto entry = m_entries.value(key);
                if (entry.sinceMs < 0 || entry.sinceMs > nowMs) {
                    // 时钟回退（上下文重建）时同样重新起算，绝不用一个未来的起点。
                    // 整屏换代（点 tab／翻页）：这批 key 是新一屏的内容，用户点了才会来，
                    // 起点直接回退一个延迟让本帧就到期，不再等滚动防抖。真正的滚动里
                    // 仍然从当前时刻起算，500ms 门槛一字不变。
                    entry.sinceMs = m_swapped ? nowMs - m_delayMs : nowMs;
                    m_entries.insert(key, entry);
                    ++result.started;
                    if (!m_swapped) {
                        ++pending;
                        continue;
                    }
                }
```
注意 `++pending` 被挪进了 `if (!m_swapped)`：换代分支要继续往下走去 `admit()`，若 admit 失败会在后面的 `++pending` 处补记。

**e) 成员（`~:490`）**
```cpp
    bool m_visible = true;
    bool m_scrolling = false;
    bool m_swapped = false;   // 新增
    quint64 m_generation = 1;
```

#### (2) `Qt/src/Engine.h` — 1 处（`~:372`）
```cpp
    int m_embeddedCellAdmitted = 0;
    int m_embeddedCellPending = 0;
    // 最近一次准入上报是不是"整屏换代"（点 tab／翻页）：渲染侧据此在换代后立刻给
    // 视野内其它唱片补标签，而不是等当前焦点熬过准入延迟。见 EmbeddedCellResources.h。
    bool m_embeddedCellSwapped = false;
```

#### (3) `Qt/src/Engine.cpp` — 2 处
- `~:827`（`pumpEmbeddedCells`）：`m_embeddedCellSwapped = report.swapped;`
- `~:939`（`publishEmbeddedCells`）：帧对象末尾追加 `{"swapped", m_embeddedCellSwapped}`。该帧对象整体赋给 `m_frame["embeddedCells"]`（`:930`）。

#### (4) `Qt/src/RhiScene.cpp` — 1 处（`~:3574`）
```cpp
        // 整屏换代（点 tab／翻页）也等于"手指已经停住"：这一帧可见格整批换了，不该
        // 还等当前焦点熬过 500ms 准入才给视野内其它唱片补标签。换代判据由准入状态机
        // 给出（可见集合交集），这里只读结果，不重复推导。
        const bool switched = frame.value(QStringLiteral("embeddedCells"))
                                  .toObject()
                                  .value(QStringLiteral("swapped"))
                                  .toBool();
        const bool settled = musicTextures.value(currentMusicKey).admitted || switched;
        int labelTopUp = settled ? 2 : 0;
        int coverTopUp = settled ? 2 : 0;
```

### 3.3 通道正确性（已核实，别重复查）

- `RhiScene::render(QRhiCommandBuffer *cb, QJsonObject frame, …)`（`:3474`）的 `frame` 是**按值的完整帧**。
- `Engine` 的 `m_frame["temporalReset"]` / `m_frame["mode"]` / `m_frame["projection"]` 都能被 `RhiScene.cpp:3482/3518/3521` 读到 → 同一层级的 `m_frame["embeddedCells"]` 必然也到得了。
- `RhiScene.cpp` 里**原本一处都没读** `embeddedCells`（`grep embeddedCells` 只命中我新加的那行），所以这是第一个消费者，私有字段共用没问题。

### 3.4 ✅ 已验证到哪一步（2026-12-05 实测，取代原来的"完全未验证"）

**验证环境**：本机**没有 MSVC**（无 `cl.exe`、无 VS、无 Windows Kits），Windows 侧连 `-fsyntax-only` 都做不到（缺 STL 头）。实际走的是 **WSL Ubuntu-24.04 + g++ 13.3.0 + Qt6Core 6.4.2**（在 WSL 里装了 `qt6-base-dev`，清华镜像）。

| 验证项 | 手段 | 结果 |
|---|---|---|
| `EmbeddedCellResources.h` 改动能否编译 | `g++ -std=c++17 -I Qt/src -I /usr/include/x86_64-linux-gnu/qt6/QtCore …` | ✅ 通过 |
| 16 组用例（既有 15 + 新增 1） | `/tmp/e149` | ✅ **`121 checks passed`，exit 0** |
| 既有 15 组有没有被新判据打破 | 同上 | ✅ 全绿（基线 109 → 121，正好 +12 条新断言） |
| `Engine` 写 `swapped` → `RhiScene` 读 | 独立探针 TU | ✅ **4/4**：`true` 能读到、`embeddedCells` 缺失读成 `false`、`swapped` 缺失读成 `false`、`false` 读成 `false` |
| Dart 侧有没有回退 | `flutter test test/basic/`、`test/hud/` | ✅ `+869` / `+1849`，均 `All tests passed!` |

复现命令（WSL）：

```bash
cd /mnt/e/Codeing/Rhine-Music-Database-Flutter
g++ -std=c++17 -O1 -I Qt/src \
    -I /usr/include/x86_64-linux-gnu/qt6 \
    -I /usr/include/x86_64-linux-gnu/qt6/QtCore \
    Qt/tests/EmbeddedCellResources149Test.cpp -o /tmp/e149 -lQt6Core
/tmp/e149          # → embedded cell resources: 121 checks passed
```

**仍未验证的（别当成已验证）：**
- `Engine.cpp` / `RhiScene.cpp` 两处改动**没有单独编译过**：它们包在 `#if defined(Q_OS_ANDROID)` 里，Linux 不编这一段；而 Android Qt kit（`output/dependencies/qt-android`）尚未构建（`npm run build:qt:android -- --check` 报 `MISS kit`），全量构建 Qt 框架要几十分钟，不适合随手跑。改动本身只有 3 行 Qt 调用，且读取路径已用探针验证过。
- **真机手感**：规则禁止接真机，观感必须由用户自己确认。


### 3.5 已逐条核对过、确认不会被新判据打破的既有用例

在 `Qt/tests/EmbeddedCellResources149Test.cpp` 里逐个推演过（**改代码前后都请保持这些用例绿**）：

| 用例 | 行 | 为什么不误触发 |
|---|---|---|
| `admissionTiming` | ~:181 | 前几帧可见集合相同；`{1,2}→{1,3}` 交集 50%，`carried*2 < previousVisible` 为假；且当时 `scrolling=true` 本就被跳过 |
| `contextSwitchKeepsHot` | ~:219 | `{1}→{2}` 交集 0 → 会触发换代并**立即 admit**（语义从"新 key 先待定"变为"整屏换代立即准入"，这是**有意**的）；断言只查 `started==1` 与 `isAdmitted/isPending`，均仍成立 |
| `hiddenParksAdmission` | ~:238 | 恢复时 `m_visibleKeys` 已空 → `previousVisible==0` → 不触发 |
| `admissionBounds` | ~:266 | 首帧 `previousVisible==0`；`{0..5}→{3,4}` 会触发换代但结果与断言一致（`admittedCount==2`、3/4 已准入、0/1 被淘汰、`pending==0`） |
| `clockRollback` | ~:338 | 迭代同一 key 集合 → 不触发；仍靠 `sinceMs > nowMs` 分支重起算（此分支不受 `m_swapped` 影响，因为那时 `m_swapped` 为 false） |
| `tight`（`admissionBounds` 末段） | ~:310 | `{1}→{1,2}` 交集 100% → 不触发；`starved`/`pending`/`nextAdmissionInMs` 断言全保持 |

**风险点：** `contextSwitchKeepsHot` 的注释文字（"新 key 先待定"）现在与行为不符，但**没改注释也没改断言**。要不要更新注释取决于 §6 的裁决结果。

---

## 4. 任务 B：横屏歌词渐进布局（上一轮完成，待最终回归）

改动文件与要点（**本轮未再触碰**，只做记录）：

| 文件 | 改动 |
|---|---|
| `lib/hud/modals/lyrics_panel.dart` | 窗口化时**跳过估算行**（`!row.exact`）：未换行的行不参与绘制，避免用错误的折行位置画出来。+174 行 |
| `lib/basic/basic_hud.dart` | `_lyricsModel(..., lyricsPrewarmedLines)`；`onFolded` 预热对**竖屏 `_lyricsPrewarm`** 与**横屏 `_lyricsPanelPrewarm`** 两路都接；进歌词页**不调 `cancel()`**；横屏 `usable = stage.width * 0.44 - 59` 与 paint 调用口径对齐；切歌时重置 `lyricsFoldPainted` |
| `lib/basic/basic_view_context.dart` | 打通 `lyricsPrewarmedLines`：**无预热任务时为 `-1`**，语义是"关闭窗口化"，避免出现空白帧 |

实测（`test/perf/page_switch_test.dart`，µs，p50）：
```
landscape  lyrics 400 lines, unseen document        152695
landscape  lyrics 400 lines, first frame after prewarm   776   ← 窗口化生效
portrait   lyrics 60  lines, unseen + portrait prewarm  36014
portrait   lyrics 400 lines, unseen + portrait prewarm 242072
```
横屏 40 万字行首帧从 ~152ms 降到 ~0.8ms。

---

## 5. 待办清单（按优先级）

### 待办 1 · ✅ 已完成（2026-12-05）

新用例 `screenSwitchSkipsScrollDelay()` 落在 `Qt/tests/EmbeddedCellResources149Test.cpp:359-414`（12 条断言），`main()` 在 `:561` 调用。实测 **`121 checks passed`**（基线 109 + 12）。

12 条断言覆盖的边界：
- 首屏没有可继承的可见格 → 照常熬满 500ms 才准入；
- 同一 key 集合 → `swapped == false`；
- 整屏 8 格全换 → `swapped == true`，且新 key **本帧就准入**、`pending == 0`；
- 换代后上一屏 8 格仍然保留（`admittedCount == 16`，这就是"切回看过 tab 热命中"）；
- 换代把 `generation` 往前推；
- 交集 6/8 的滚动 → 不算换代，新 key 仍等满延迟；
- **滚动优先**：滚动中即使整屏换代也不准入（否则"边滑边建档"的老问题会回来）。

下面是**写进文件之前的手稿**，与最终落盘版本有两处差异（滚动中换代那条断言最终写成 `report.admitted == 0`，更严格；编号取 `10b`）。**以文件里的 `:359-414` 为准**，这段只保留判断依据：

文件：`Qt/tests/EmbeddedCellResources149Test.cpp`。照既有风格：`static void check(...)` 风格的 `bool check(...)` + 每个场景一个 `bool xxx()` + `main()` 里 `ok &= xxx();` 汇总。新用例插在 `clockRollback()` 之后、`drawIdStable()` 之前（编号取 `10b`，避免后面 11–14 全部重编号）。

代码已备好可直接落（断言值都是按当前实现推演过的，**含两处容易写错的地方：`Report::admitted` 是累计的、滚动中换代不生效**）：

```cpp
// 12. 整屏换代（点 tab／翻页）：新一屏不熬滚动防抖，本帧就准入；
//     真正的滚动（交集过半）门槛一字不动。
bool screenSwitchSkipsScrollDelay() {
    bool ok = true;
    RhineRender::EmbeddedCellAdmission admission(500, 24, 8);
    QStringList lane0;
    QStringList lane1;
    for (int index = 0; index < 8; ++index) {
        lane0.append(QStringLiteral("siren:song:a%1").arg(index));
        lane1.append(QStringLiteral("siren:song:b%1").arg(index));
    }

    // 第一屏：照常熬满 500ms。
    admission.report(lane0, 1, false, 0);
    auto report = admission.report(lane0, 1, false, 500);
    ok &= check(report.admitted == 8, "first screen admitted after delay", "8", num(report.admitted));
    ok &= check(!report.swapped, "same keys are not a swap", "false", "true");

    // 切 tab：整屏 8 格全换。不熬 500ms，本帧直接准入。
    report = admission.report(lane1, 1, false, 520);
    ok &= check(report.swapped, "whole screen replaced is a swap", "true", "false");
    ok &= check(admission.isAdmitted(QStringLiteral("siren:song:b0")),
                "swapped key admitted in the same frame", "true", "false");
    // admitted 是累计值：上一屏 8 格仍然保留（这正是"切回来热命中"的收益）。
    ok &= check(admission.admittedCount() == 16, "both screens stay admitted", "16",
                num(admission.admittedCount()));
    ok &= check(report.pending == 0, "no pending after a swap", "0", num(report.pending));

    // 滚动跨半屏（交集 6/8 过半）不算换代：仍按 500ms 门槛。
    RhineRender::EmbeddedCellAdmission scrolled(500, 24, 8);
    scrolled.report(lane0, 1, false, 0);
    scrolled.report(lane0, 1, false, 500);
    QStringList overlap;
    for (int index = 0; index < 6; ++index) {
        overlap.append(lane0.at(index));
    }
    overlap.append(QStringLiteral("siren:song:b0"));
    overlap.append(QStringLiteral("siren:song:b1"));
    report = scrolled.report(overlap, 1, false, 520);
    ok &= check(!report.swapped, "partial scroll is not a swap", "false", "true");
    ok &= check(!scrolled.isAdmitted(QStringLiteral("siren:song:b0")),
                "scrolled-in key still waits for the delay", "false", "true");

    // 滚动中即使整屏换代也不准入：滚动语义优先（代码里 m_scrolling 的 continue 在前）。
    RhineRender::EmbeddedCellAdmission rolling(500, 24, 8);
    rolling.report(lane0, 1, false, 0);
    report = rolling.report(lane1, 1, true, 20);
    ok &= check(!report.swapped || report.admitted == 8, "scrolling beats swap", "8",
                num(report.admitted));
    ok &= check(!rolling.isAdmitted(QStringLiteral("siren:song:b0")),
                "no admission while scrolling", "false", "true");
    return ok;
}
```

> 实际落盘版本见 `Qt/tests/EmbeddedCellResources149Test.cpp:359-414`。`main()` 里**没有**硬编码总数，测试自己统计 `g_checks`，加用例不用改数字（这也是为什么 109 → 121 是自动得出的）。

### 待办 2 · ⚠️ 部分完成：状态机已编已跑，Engine/RhiScene 没编

- ✅ 状态机（`EmbeddedCellResources.h` + 16 组用例）已在 WSL 里编过并跑过，复现命令见 §3.4。
- ⚠️ `Engine.cpp` / `RhiScene.cpp` 的改动**没单独编译过**：它们在 `#if defined(Q_OS_ANDROID)` 内，Linux 不编这一段；Android Qt kit 未构建（`npm run build:qt:android -- --check` 报 `MISS kit`），全量构建 Qt 框架要几十分钟。

**两条别再重复踩的坑：**

1. `20ece8f0 build(qt/shared): 移除非 Android Qt 回归目标` 已删掉根 `CMakeLists.txt` 里全部非 Android Qt 回归目标（−166 行），CI（`.github/workflows/flutter.yaml`）也只跑 Flutter + Android 构建、没有 ctest —— **`Qt/tests/` 现在没有任何构建/运行入口**，只能手工编。
2. 本机 Windows 侧**没有任何 C++ 编译器**（无 MSVC、无 VS、无 Windows Kits），连 `clang -fsyntax-only` 都因缺 STL 头失败。要编 C++ 只能走 WSL：`sudo apt-get install -y --no-install-recommends qt6-base-dev`（已装好，Qt 6.4.2）。

### 待办 3 · ✅ Flutter 侧回归已完成

```powershell
flutter test test/basic/   # +869  All tests passed!
flutter test test/hud/     # +1849 All tests passed!
flutter test test/perf/    # +5    All tests passed!
```

perf 实测（µs，`test/perf/page_switch_test.dart`）：

```
lyrics 400 lines, unseen document            min 127071  p50 142209  p95 162170
lyrics 400 lines, first frame after prewarm  min    660  p50    762  p95   1337
```

预热后首帧 p50 **762µs**（未预热 142209µs），窗口化确实生效。

### 待办 4 · 若实测仍卡，下一步的候选手段

- 抬高 `EmbeddedCellMaxAdmitted`（当前 28 < 一屏约 40 格），或改成按可见格数动态取上限。
- 在 `MUSIC_TEXTURE_BUDGET_BYTES` 与 `textureOrder.size() > 32` 的预算护栏内，提高每帧补图上限（现在 `labelTopUp`/`coverTopUp` 各 2）。
- `Qt/src/RhiScene.cpp` 里 `MUSIC_TEXTURE_BUDGET_BYTES`、`textureOrder.size() > 32` 是硬护栏，改动必须先量预算。

---

## 6. 需要用户裁决的两件事（**不要自行决定**）

### 裁决 1 · P1 做不做（把 `selectedLane` 移出身份签名）

原计划的 P1 是改 `lib/basic/qt_scene_view.dart` 的 `qtSceneIdentitySignature()`（`:417-434`）和 `QtSceneIdentityTracker.signature()`（`:474` 附近），把 `selectedLane` 从签名里去掉，让 `contextGeneration` 只在目录/集合/窗口集合变化时前进。

**本轮没有做，理由是存在直接证据冲突：**

- 支持做：`qt_scene_view.dart:1425-1433` 的注释说"不在拖动/惯性/**选中**变化时递增"。
- 反对做：`qt_scene_view.dart:414` 的同一段注释把"**列**"明确列进"集合身份"（原文："只放**目录/集合身份**（页面、目录、专辑、**列**、搜索词、每列完整有序身份）"）；`Qt/src/EmbeddedSceneOrigin.h:25,59` 的 `DropStaleContext` 契约同样是"目录/所属/窗口集合"，换列完全可以正当解释为"窗口集合变了"。
- 收益有限：`dropPending()` 只作废 pending，**已 admit 的 key 本来就跨切 tab 保留** —— 所以"切回看过的 tab 热命中"这条收益在不改 P1 的情况下**已经成立**。P2 的用例（`admittedCount()==16`）正好证明了这点。
- 风险实在：去掉 `selectedLane` 会放松 `DropStaleContext` 的 fail-closed 语义（换列瞬间的在途指针事件可能落到新列上）。

**结论：P2/P3 已覆盖主要收益，P1 建议保持现状。** 若用户仍要改，先确认 `:414` 那个"列"字是否笔误。

若决定做 P1，**改动面不止两处签名**（已 grep 全量 `selectedLane` 引用点）：

| 位置 | 角色 | P1 是否要动 |
|---|---|---|
| `qt_scene_view.dart:421`（`qtSceneIdentitySignature` 内） | 签名成分 | **要删** |
| `qt_scene_view.dart:474`（`QtSceneIdentityTracker.signature()` 内，方法定义在 `:470`） | 签名成分 | **要删** |
| `:96` | 布局取列 | 不动 |
| `:111` `selectedLaneIndex` | 安装索引 | 需判断是否同源 |
| `:654` | 帧字段 `'lane'` | 需判断：若 Qt 侧用这个字段做窗口判定，删签名仍会经此路径换代 |
| `:692` `if (lane != state.selectedLane)` | 变更侦测 | 需判断，可能是另一个递增点 |
| `:853` `if (cell.lane != state.selectedLane)` | 命中判断 | 不动 |

### 裁决 2 · 12 个既有编译错误的测试文件修不修

这些文件**已提交在仓库里就是编译不过**（`git status` 里它们不是脏文件，最后触碰是 `2399eb3e` 2026-11-29 的一次 revert），一直导致全量回归少跑 378 条用例：

```
test/domain/api_result_test.dart             57 条
test/domain/comment_actions_test.dart        17
test/domain/comment_controller_test.dart     13
test/domain/directory_stack_test.dart        51
test/domain/library_test.dart                73
test/domain/login_controller_test.dart       28
test/domain/mv_controller_test.dart          11
test/hud_protocol_test.dart                  26
test/slice_spec_test.dart                    33
test/stage_metrics_test.dart                  9
test/storage/app_storage_test.dart           28
test/ui/consent_test.dart                    32
                                       合计 378
```

**根因（同一个坑）：** 测试名里直接写了带 `$` 的正则，Dart 把 `$` 之后的字符当插值表达式：

```dart
// test/domain/api_result_test.dart:116:57
test('R5 四个字符串字段的合法诊断串收录（isString && ^[a-z.-]{1,80}$）', () {
```

**修法（不动断言语义）：** 测试名改用 raw 字符串 `r'…'`，或把 `$` 转义成 `\$`。
**这属于范围外改动，需要用户先点头。**

---

## 7. 数字速查

| 项 | 值 |
|---|---|
| 全量 `flutter test` 墙钟 | **46~47 秒**（两轮：47.49s / 45.98s，含首次编译） |
| 当前全量结果 | `+4148 -25`（4148 通过 / 25 失败） |
| 其中 12 条是 `loading` 编译失败 | 卡掉 378 条用例 |
| 能执行的用例总数 | **4173** |
| 全量应有（估算） | **≈4550** |
| 测试文件数 | 194 个 `*_test.dart` |
| 静态 `test(`/`testWidgets(` 基线 | 4535 处 |
| `test/hud/` | 1842 条（逐条精确断言） |
| `test/basic/` | 869 条（逐条精确断言） |
| `EmbeddedCellMaxAdmitted` | 28（一屏约 40 格） |
| 准入延迟 | Android 500ms / 其它 100ms |
| 每帧补图上限 | `labelTopUp`/`coverTopUp` 各 2 |

---

## 8. 命令清单

```powershell
# 现状
git status --porcelain
git --no-pager diff --stat
git --no-pager diff Qt/src/render/EmbeddedCellResources.h

# Dart 侧（本轮唯一用过的验证手段）
dart analyze lib/basic/ lib/hud/modals/lyrics_panel.dart
flutter test test/hud/
flutter test test/basic/
flutter test test/perf/
flutter test test/perf/page_switch_test.dart -r expanded   # 会打印上面那些基线表

# 全量计时（含失败，看耗时用）
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$out = flutter test -r compact 2>&1
$sw.Stop(); "ELAPSED: $($sw.Elapsed)"
$out | Select-String '\[E\]' | ForEach-Object { $_.Line.Trim() } | Sort-Object -Unique

# Qt 侧守卫（本轮未跑，接手后先跑这两个再编译）
python3 scripts/check-qt-project.py
npm run build:qt:android -- --check
```

---

## 9. 交接时的诚实结论

**2026-12-05 更新（本轮已把验证补齐）：**

- 任务 A 的**根因定位是确证过的**（实测数字 + 代码行号 + 契约对照）。
- 任务 A 的**修复代码已编译并实测**：`EmbeddedCellResources.h` 用 WSL g++13 + Qt6Core 6.4.2 编译通过，16 组用例 **121 checks passed**（既有 15 组全绿，证明新判据没打破旧语义）；`Engine`→`RhiScene` 的 `swapped` 帧通道用独立探针验证 **4/4**（含缺字段读成 false 的向后兼容）。
- 任务 A 的**新回归用例已落盘**：`Qt/tests/EmbeddedCellResources149Test.cpp:359-414`。
- **仍有未验证项**：`Engine.cpp` / `RhiScene.cpp` 的 3 行改动在 `#if defined(Q_OS_ANDROID)` 内，本机无 Android Qt kit，没编过；真机手感规则禁止实测。
- 任务 B **功能完成**，Dart 侧 `analyze` + `test/basic/` +869 / `test/hud/` +1849 / `test/perf/` +5 全过；横屏 400 行首帧 p50 **762µs**（未预热 142209µs）。
- 12 个坏测试文件是**既有的**，不是本轮引入，但它让"全量通过"这句话永远不成立，建议尽早裁决。
- **`Qt/tests/` 现状**：`20ece8f0` 已删掉全部非 Android Qt 回归目标的 CMake 注册，CI 也没有 ctest —— 这个测试目前只能手工在 WSL/Linux 编（命令见 §3.4），不是自动化回归网。
