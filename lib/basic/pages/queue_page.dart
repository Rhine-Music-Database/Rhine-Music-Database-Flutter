/// 横屏播放队列面板：外壳（遮罩 + 836 面板底 + 返回按钮）走共享 ModalShell，
/// 内容走 `queue_modal.renderQueueModal`。
///
/// Qt 对应 `NativeHudModal.cpp:163-186` 的 `modal == "player"` 分支：全舞台遮罩 +
/// `{left,122,width,836}` 面板底，然后 `playerPanel()` 直接画卡片，**不走标题区**。
///
/// 这是「一个页面一个文件」的样板：页面只接收上下文、sink 与自己那份负载，
/// 不再从 `BasicHudFrame.build` 的九十多个参数里挑。
library;

import '../../hud/modals/modal_shell.dart';
import '../../hud/modals/queue_modal.dart' as queue_modal;
import '../../hud/protocol/hud_hit.dart';
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_models.dart';
import '../basic_view_context.dart';

/// [SirenSong] → 队列面板条目（时长取毫秒，供 `queueModalTime` 同口径取整）。
queue_modal.QueueModalTrack queuePageTrackOf(SirenSong song) =>
    queue_modal.QueueModalTrack(
      title: song.title,
      artist: song.artist,
      duration: song.durationMs,
    );

void paintQueuePage(
  BasicViewContext context,
  BasicHudSink sink,
  int queueOffset,
) {
  final BasicGlyphPorts ports = context.ports;
  final BasicViewState state = context.state;
  final double width = context.width;
  final bool dark = context.dark;
  final int count = state.queue.length;
  final int offset = queueOffset.clamp(0, queue_modal.queueModalMaximumOffset(count));
  final SirenSong? playing = state.playingTrack;
  // 面板矩形由 ModalShell 算（Qt NativeHud::modalBounds 通用分支 = 顶 122 / 高 836 /
  // 居中 1260），内容用真实矩形重算卡片：queue_modal 内部再按 bounds.x+53 / width-106 收缩。
  final ModalShellResult result = ModalShell(
    sink: sink,
    text: ports,
    spec: ModalShellSpec(
      modalId: kModalShellPlayerModal,
      stageWidth: width,
      stageHeight: kModalShellStageHeight,
      dark: dark,
      content: (ModalShellBody body) {
        final ModalShellBounds bounds = body.bounds;
        final queue_modal.QueueModalDrawing drawing = queue_modal.renderQueueModal(
          queue_modal.QueueModalState(
            bounds: queue_modal.QueueModalRect(
              bounds.left,
              bounds.top,
              bounds.width,
              bounds.height,
            ),
            tracks: <queue_modal.QueueModalTrack>[
              for (final SirenSong song in state.queue) queuePageTrackOf(song),
            ],
            // Qt 的 current 是空对象时才显示「暂无播放歌曲」（PlaybackQueueCard.cpp:51）。
            current: playing == null ? null : queuePageTrackOf(playing),
            cover: playing?.cover ?? '',
            mode: state.queueMode,
            status: state.playerStatus,
            currentIndex: state.queueIndex,
            offset: offset,
            playing: state.playing,
            dark: dark,
          ),
          _QueuePageGlyphs(ports),
        );
        for (final List<Object?> command in drawing.commands) {
          body.sink.op(command);
        }
        // 卡片命中是六键 map（无 fixed）：解码成 HudHit 后并入外壳的命中表，
        // 保持与 Qt hits 相同的 append 顺序。
        for (final HudHit hit in decodeHudHits(drawing.hits).hits) {
          body.hits.hit(hit);
        }
      },
    ),
  ).build();
  sink.hits.addAll(result.hits);
}

class _QueuePageGlyphs implements queue_modal.QueueModalGlyphs {
  const _QueuePageGlyphs(this.ports);

  final BasicGlyphPorts ports;

  @override
  double width(String value, double size, String weight) =>
      ports.width(value, size, weight);
}
