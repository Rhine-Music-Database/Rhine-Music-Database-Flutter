/// 横屏 MV 弹层（Qt 移动端从不进 MV，几何按桌面 `MvWindow.qml` 的等价实现）。
///
/// 与 `queue_page.dart` 同一形状：外壳与内容都由 `mv_modal.MvModal` 一次画完，
/// 页面这里只负责把上下文译成它的入参。
library;

import '../../hud/modals/modal_shell.dart';
import '../../hud/modals/mv_modal.dart' as mv_modal;
import '../../hud/portrait/portrait_pages_mv.dart';
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_view_context.dart';

void paintMvPage(
  BasicViewContext context,
  BasicHudSink sink,
  MvPanelModel model,
  double positionMs,
) {
  final BasicGlyphPorts ports = context.ports;
  final double width = context.width;
  final bool dark = context.dark;
  final ModalShellResult result = mv_modal.MvModal(
    width: width,
    dark: dark,
    model: model,
    position: positionMs,
    pictureOffsetMs: positionMs.round(),
  ).build(sink, ports);
  sink.hits.addAll(result.hits);
}
