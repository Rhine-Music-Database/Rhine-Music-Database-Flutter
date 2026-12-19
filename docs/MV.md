# 关联 MV

行动模式的关联 MV 由 Flutter 调起，视频通过 `video_player` 在
[`LiteMvPage`](../lib/lite/player/lite_mv_player.dart) 全屏呈现；其他 Flutter 宿主使用
[`BasicMvPlayer`](../lib/basic/basic_mv_player.dart)。Android 使用 ExoPlayer，Linux 使用
GStreamer 并渲染到 Flutter 纹理。驻派模式移交原生 Qt 宿主后，由 `MvController` 使用
`QMediaPlayer` 管理 MV 窗口与壁纸，不使用 Flutter 视频纹理。

入口包括竖屏歌曲的“更多 → 关联 MV”和横屏播放条的 MV 键。横屏播放条入口要求当前有
正在播放的曲目；打开时按宿主传入的曲目查询 MV。视频始终静音，播放/暂停和进度跟随音乐
播放器，不改变音频音质或播放队列。若打开前正在播放的音乐被视频抢占，关闭后会恢复播放。

面板优先使用歌曲记住的手动版本，其次使用歌曲明确关联的 MV；没有明确关联时，可按来源
返回的视频搜索结果手动选择。版本列表标明歌曲关联或搜索结果、标题、歌手和标识。自动查找
开关会写入 `mv-auto`，手动选择会写入 `mv-versions`。

视频页底部提供 `画面 -0.5s`、`画面 +0.5s` 和“重新对齐”，用于校准 MV 与音频的片头或
剪辑差异。偏移按 MV 保存，并可重新归零；视频播放中允许 400 ms 的漂移，超过阈值才重新
seek，避免持续跳转造成画面抖动。

搜索结果不保证与当前歌曲完全一致，选择前应核对标题和歌手。视频可用性取决于来源能力、
地区、账号权限和上游是否提供可解码地址。
