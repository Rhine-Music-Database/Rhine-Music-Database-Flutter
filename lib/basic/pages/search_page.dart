/// 横屏检索弹层：面板外壳 + 检索条 + 分类/分组 tab + 结果行 + 页脚。
///
/// Qt 对应 `Qt/src/NativeHudModal.cpp:163-202` 的通用弹层路径（全舞台轻遮罩 +
/// 贴右面板 + 标题带）；面板内内容见 `Qt/src/NativeHudSearch.cpp:176-214` 的
/// `resultListRow`。几何口径见 `docs/flutter-migration/contracts/layout.md`
/// §4.1（search 宽度与贴右内缩 59）与 §4.3（列表 `bounds.x+53 / +328 / 430`）。
///
/// 行来自 [BasicViewState.searchRows]（竖屏检索页同一份投影），因此横屏不再依赖
/// `basicLibraryItems` 的 lane 投影——远端检索时 lane 里没有命中行，这就是之前
/// 横屏检索列表恒空的原因。
library;

import '../../hud/modals/modal_shell.dart';
import '../../hud/modals/search_panel.dart' as search_panel;
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_models.dart';
import '../basic_view_context.dart';

/// 检索行的明细口径（Qt `NativeHudSearch.cpp:196-202` 的 `searchRowDetail`）：
/// 优先艺人，否则专辑；有条目播放数时追加 ` / N 次播放`。
///
/// 横屏面板与竖屏检索页共用这一份口径：这里是唯一实现，`basic_hud.dart` 的竖屏
/// 投影（`_portraitSearchRows`）也调它。
String searchPageRowDetail(Map<String, Object?> item) {
  final String artist = (item['artist'] ?? '').toString();
  final String detail = artist.isNotEmpty
      ? artist
      : (item['album'] ?? '').toString();
  final Object? playCount = item['playCount'];
  if (playCount is num && playCount > 0) {
    return '$detail / ${playCount.round()} 次播放';
  }
  return detail;
}

/// 检索行的动作串（Qt `NativeHudSearch.cpp:208-211` 的 `music:result` 分派，
/// 本仓库用语义动作替代 lane/index 二元组）。
String searchPageRowAction(
  BasicViewState state,
  Map<String, Object?> item,
  int index,
) {
  final String kind = (item['kind'] ?? '').toString();
  final String title = (item['title'] ?? '').toString();
  return switch (kind) {
    // 远端（插件平台）的行不在本地 lane 里：`music:index:<i>` 会指到塞壬曲库，
    // 所以换成专用动作，由宿主向插件要播放地址再打开。
    'song' => state.searchRemote
        ? 'music:search-open:$index'
        : 'music:index:$index',
    'album' => 'music:search-album:${Uri.encodeComponent(title)}',
    'playlist' => 'music:search-playlist:${Uri.encodeComponent(item['id']?.toString() ?? '')}',
    _ => 'music:search-artist:${Uri.encodeComponent(title)}',
  };
}

/// 横屏检索面板的行：Qt 的列式口径（编号 / 标题 / 分类标签 / 明细 / 查看），
/// 见 `Qt/src/NativeHudSearch.cpp:176-214` 的 `resultListRow`。
List<search_panel.SearchPanelRow> searchPageRows(BasicViewState state) {
  final List<search_panel.SearchPanelRow> rows = <search_panel.SearchPanelRow>[];
  for (final Map<String, Object?> item in state.searchRows) {
    final String kind = (item['kind'] ?? '').toString().toUpperCase();
    rows.add((
      id: (item['id'] ?? '').toString(),
      title: (item['title'] ?? '').toString(),
      detail: searchPageRowDetail(item),
      kind: kind.isEmpty ? 'SONG' : kind,
      action: searchPageRowAction(state, item, rows.length),
    ));
  }
  return rows;
}

/// 横屏检索弹层：面板外壳 + 检索条 + 分类/分组 tab + 结果行 + 页脚。
///
/// [scroll] 是检索列表的滚动量（舞台 px 的相对偏移，由宿主每帧传入）；
/// 「本地音乐」开关从 [BasicViewContext.localMusicEnabled] 取，不在签名里重复。
void paintSearchPage(
  BasicViewContext context,
  BasicHudSink sink,
  double scroll,
) {
  final BasicGlyphPorts ports = context.ports;
  final BasicViewState state = context.state;
  final double width = context.width;
  final bool dark = context.dark;
  final List<search_panel.SearchPanelRow> rows = searchPageRows(state);
  final ModalShellResult result = search_panel.SearchPanel(
    width: width,
    dark: dark,
    query: state.query,
    searchKind: state.searchKind,
    groupBy: state.searchGroup,
    status: state.searchStatus,
    total: state.searchTotal,
    rows: rows,
    localMusic: context.localMusicEnabled,
    // Qt `NativeHudSearch.cpp:85-88`：只有结果里含曲目才画分组 tab。
    hasSongs: state.searchRows.any((Map<String, Object?> item) =>
        (item['kind'] ?? '').toString() == 'song'),
    scroll: scroll,
  ).build(sink, ports);
  sink.hits.addAll(result.hits);
}
