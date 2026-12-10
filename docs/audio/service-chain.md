# Android 音频与插件取源链路

本文描述 Android Flutter 生产链路的音源获取、播放控制、真实状态回报和系统媒体控件。插件 manifest 与适配细节见 [MusicBridge 插件 SDK](../../MusicBridge/plugins/sdk/README.md)。

本文只覆盖**完全模式（FullMode）**。行动模式（LiteMode）不走这条链：它由 `lib/lite/audio/lite_audio_link.dart` 驱动 Flick Rust/Oboe 引擎（`lib/lite/audio/flick/*`），USB DAC 直传走 Kotlin `FlickUac2Backend`，只有系统媒体控件与通知仍复用第 4 节。Lite 侧的架构、DSP 顺序与 UAC2 约束见 [Lite AudioLink 设计](../superpowers/specs/2026-12-05-lite-audiolink-design.md)。

默认路径：

```text
Flutter BasicController
    → ProviderGateway.playback(trackId, quality, alternative)
    → PluginGateway / Siren 分派
    → MusicBridge Node worker / 内置来源
    → 可播放 URL
    → MethodChannelBasicAudio.prepare(url, generation)
    → Kotlin BasicAudioChannel
    → android.media.MediaPlayer
    → Android 系统音频输出

系统媒体控件：

Flutter BasicMediaSessionAdapter
    → Kotlin MediaSessionHost
    → MediaPlaybackService
    → media-kit MediaKit / MediaNotificationPost / WakeLockManager
```

Android 不使用 Qt 桌面播放服务、`QLocalSocket`、`QMediaPlayer`、`QAudioSink` 或随包 FFmpeg。完全模式由独立 Qt Activity 独占窗口与场景，不存在 Flutter PlatformView 内混挂的 Qt 宿主；音频权威是 Kotlin 进程内的 `android.media.MediaPlayer`（行动模式的权威是 Flick Rust 引擎）。媒体服务的启动、通知生命周期和播放期唤醒锁由未修改的 media-kit 子模块承担。

## 1. 责任边界

| 层 | 职责 |
| --- | --- |
| `BasicController` | 决定播放哪首曲目、音质与替代音源，维护队列和可见状态 |
| `ProviderGateway` | 通过 provider descriptor 调用插件或内置来源，取得播放 URL |
| `PluginBridge` / Node worker | 执行插件 transport，返回统一播放结果 |
| `MethodChannelBasicAudio` | Dart 侧命令面，转发 prepare/play/pause/seek/stop/volume |
| Kotlin `BasicAudioChannel` | 唯一音频权威，持有唯一 `MediaPlayer` 并回报真实状态 |
| `BasicMediaSessionAdapter` | 把真实曲目身份与音频读数投给系统媒体控件 |
| `MediaSessionHost` | MediaSession、通知、音频焦点和耳机/蓝牙动作，不产生声音 |
| `MediaKitServiceBridge` | 用 media-kit 管理前台通知生命周期和播放期唤醒锁 |

不得新增第二个播放器、第二份位置推算器或第二个队列。系统媒体控件收到的 play/pause/next/prev/seek 必须回到同一个 `BasicController`。

## 2. 音源获取

### 2.1 插件播放

`PluginGateway.playback` 使用 manifest 声明的位置参数契约：

```text
playback({id}, quality, alternative)
```

- `quality` 为空时使用 descriptor 的 `quality.default`。
- 返回值从 `url`、`src` 或 `source` 归一成一个播放地址。
- 第三方平台由插件 Registry 分派；内置塞壬来源通过 `MusicBridge/client/dispatch.mjs` 的 `native/siren/playback` 路径执行。
- 插件不支持 `playback` 或返回空地址时，控制器显示真实失败状态，不伪造可播放 URL。

调用入口位于 `lib/provider/plugin_gateway.dart`、`lib/provider/provider_gateway.dart` 和 `MusicBridge/client/dispatch.mjs`。

### 2.2 控制器播放时序

`BasicController` 优先使用曲目携带的 `sourceUrl`；没有时向远端 `ProviderGateway` 请求，再调用 `BasicAudioPort`：

```text
gateway.playback
  → audio.prepare(sourceUrl, generation)
  → audio.play(generation)
  → mediaSession.ensureStarted()
  → playbackStarted(generation)
```

`playbackStarted` 只在平台命令成功返回后发布。空 URL、插件异常或平台错误都走可见的播放失败状态。

## 3. Dart 与 Android 音频契约

MethodChannel `rhine.music.database/basic_audio` 提供：

- `prepare(url, generation)`
- `play(generation)`
- `pause(generation)`
- `seekTo(positionMs, generation)`
- `setVolume(fraction)`
- `stop()`
- `dispose()`
- `getState()`

EventChannel `rhine.music.database/basic_audio_state` 推送七个字段：
| 字段 | 语义 |

| --- | --- |
| `playing` | `MediaPlayer.isPlaying()` 的当前真实值 |
| `buffering` | 平台播放器是否正在缓冲 |
| `completed` | 当前实例是否完成一次播放结束 |
| `positionMs` | `MediaPlayer.currentPosition` 的真实读数 |
| `durationMs` | `MediaPlayer.duration` 的真实读数 |
| `generation` | 当前跨语言播放意图代次 |
| `error` | 平台失败消息；空串表示无错误 |

位置不做算术外推。暂停、错误和完成后保留最后一次真实读数。

### 3.1 代次与迟到回调

- Dart 的 `generation` 用于跨语言丢弃旧 `play/pause/seekTo` 和旧状态事件。
- Kotlin 另有内部 `epoch`，每次 prepare 或释放递增，用于拦截旧 `MediaPlayer` 实例迟到的 `onPrepared`、`onError`、`onCompletion`。
- 新 Flutter engine 或新事件客户端接管时，客户端命名空间重新归零，避免上一会话的高代次压住第一次 prepare。

### 3.2 失败与 seek

- 平台缺失、通道异常和 Kotlin 播放错误都写入 `BasicAudioState.error`，不会抛出到 widget 销毁链路。
- seek 在 Dart 与 Kotlin 两侧都夹到 `[0, durationMs]`；时长未知时只夹下界。
- prepare 完成前到达的 play 或 seek 由 Kotlin 暂存，在 `onPrepared` 后执行，不制造假播放状态。

## 4. 系统媒体控件

`BasicMediaSessionAdapter` 只转发真实数据：

- 曲目身份来自 `BasicViewState.playingTrack`，不读取 UI 选中行。
- 封面必须是平台可读取的本地文件路径。
- `playing/position/duration` 来自 `BasicAudioState`。
- 位置上报可节流，但节流只决定是否重发最新真实读数，不计算预计位置。

平台动作 `pause/resume/next/prev/rhine.media.SEEK:<ms>` 回到 `BasicController` 的既有播放、队列和 seek 入口。前台 `MediaPlaybackService` 负责通知与音频焦点，解码与发声仍由 `BasicAudioChannel` 的唯一 `MediaPlayer` 承担。

## 5. 生命周期

- Flutter 页面销毁先调用 `BasicAudioPort.dispose()`；平台同步释放当前播放器。
- 系统 `stop()` 和 Activity 宿主结束同样释放播放器。
- Activity 切后台不释放正在播放的实例，声音可由系统媒体控件继续控制。
- 宿主完整销毁时同时卸载音频、媒体控制器和通知服务，避免没有播放器却仍存在可点击通知。
- 真实播放期间 media-kit 持有 `PARTIAL_WAKE_LOCK`；暂停、停止和宿主销毁时释放。

## 6. 验证入口

```sh
flutter test \
  test/basic/platform_playback_test.dart \
  test/media_session_test.dart \
  test/basic/basic_media_146_test.dart
```

完整 Android 集成验证使用：

```sh
npm run build:flutter:android -- --debug
```

## 7. 关键文件

| 路径 | 职责 |
| --- | --- |
| `lib/basic/platform_playback.dart` | Dart 音频端口、状态模型、Method/EventChannel 实现 |
| `lib/basic/siren_controller.dart` | 曲目、队列、音质与播放时序 |
| `lib/provider/plugin_gateway.dart` | 插件 `playback` 调用与结果归一 |
| `android/app/src/main/kotlin/rhine/music/database/basic/BasicAudioChannel.kt` | Android 唯一音频权威 |
| `lib/basic/basic_media_session.dart` | 真实播放状态到系统媒体控件的适配 |
| `android/app/src/main/kotlin/rhine/music/database/porting/MediaSessionHost.kt` | MediaSession、通知与音频焦点 |
