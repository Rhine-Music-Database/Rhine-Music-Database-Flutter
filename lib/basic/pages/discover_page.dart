/// 横屏发现页弹层（Qt `NativeHudDiscover` + `NativeHudModal`）。
///
/// 只做两件事：全舞台遮罩（Qt `NativeHudModal.cpp:163` 非检索弹层先铺一层暗罩），
/// 以及把 [BasicDiscoverSnapshot] 折成 [DiscoverModel] 交给 [DiscoverCard] 画。
/// 面板内的几何、配色、截断、命中全部由 `discover_card.dart` 负责，本文件不复制。
library;

import 'dart:ui' show Rect;

import '../../hud/modals/discover_modal.dart' show discoverModalBounds;
import '../../hud/pages/chrome.dart';
import '../../hud/portrait/portrait_discover_page.dart';
import '../../hud/widgets/discover_card.dart';
import '../basic_discover_mapper.dart';
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_view_context.dart';

void paintDiscoverPage(
  BasicViewContext context,
  BasicHudSink sink,
  BasicDiscoverSnapshot? snapshot,
  double scroll, {
  /// 相邻行预热方向（-1/0/1）；0 = 不动，不报任何 key。
  int scrollDirection = 0,
  /// 收集相邻行封面 key 的回调；null = 不预热。
  void Function(String key)? onPrefetchImage,
}) {
  final BasicGlyphPorts ports = context.ports;
  final double width = context.width;
  final double height = context.height;
  final bool dark = context.dark;
  final BasicDiscoverSnapshot page = snapshot ?? BasicDiscoverSnapshot.empty;
  final Rect bounds = discoverModalBounds(width);
  // 遮罩：Qt 桌面端 0.42 黑，横屏点「发现音乐」后底下的资料库仍在原处。
  hudFill(sink, const <Object?>[0.0, 0.0, 0.0, 0.42], 0, 0, width, height);
  final int total = page.entries.length;
  final DiscoverLayout geometry = DiscoverCard.layout(bounds, total);
  final double offset = scroll.clamp(0.0, geometry.maximumScroll).toDouble();
  final List<DiscoverEntry> entries = <DiscoverEntry>[];
  for (final int index in DiscoverCard.visibleIndices(bounds, total, offset)) {
    if (index < 0 || index >= total) {
      continue;
    }
    final PortraitDiscoverEntry entry = page.entries[index];
    entries.add(DiscoverEntry(
      title: entry.title,
      artist: entry.artist,
      kind: entry.kind,
      image: entry.image,
      index: index,
    ));
  }
  DiscoverCard.paint(
    DiscoverModel(
      bounds: bounds,
      dark: dark,
      tab: page.tab,
      status: page.status,
      loading: page.loadingMore,
      more: page.more,
      tabs: _discoverPageChoices(page.tabs),
      tools: _discoverPageChoices(page.tools),
      categories: _discoverPageChoices(page.categories),
      entries: entries,
      scroll: offset,
      categoryPicker: page.categoryPicker,
      loadedCount: total,
    ),
    _DiscoverPageCanvas(sink, ports, dark),
  );
  // 相邻行预热：横屏面板的分页几何（特殊卡 + 五列常规行）由 DiscoverCard 自己算，
  // 这里只把「可见行之外的那一行」的封面 key 报给宿主，不画、不发命令。
  if (scrollDirection != 0 && onPrefetchImage != null) {
    final Set<String> seen = <String>{};
    for (final int index
        in DiscoverCard.adjacentIndices(bounds, total, offset, scrollDirection)) {
      if (index < 0 || index >= total) {
        continue;
      }
      final String key = page.entries[index].image;
      if (key.isNotEmpty && seen.add(key)) {
        onPrefetchImage(key);
      }
    }
  }
}

List<DiscoverChoice> _discoverPageChoices(List<PortraitDiscoverChip> chips) {
  return <DiscoverChoice>[
    for (final PortraitDiscoverChip chip in chips)
      DiscoverChoice(label: chip.label, action: chip.action, selected: chip.selected),
  ];
}

/// 把 [DiscoverCanvas] 接到 HUD 命令流：所有几何原样落 op，命中原样落 hit，
/// 所以绘制与点击共用同一份坐标（Qt 的 `NativeHud::fill/text/hit/op` 语义）。
class _DiscoverPageCanvas implements DiscoverCanvas {
  _DiscoverPageCanvas(this.sink, this.ports, this.dark);

  final BasicHudSink sink;
  final BasicGlyphPorts ports;
  final bool dark;

  List<Object?> _color(List<double> value) => <Object?>[for (final double v in value) v];

  @override
  void fill(double x, double y, double width, double height, List<double> color) =>
      hudFill(sink, _color(color), x, y, width, height, dark: dark);

  @override
  void text(String value, double x, double y, double size, String weight, List<double> color) =>
      hudText(sink, value, x, y, size, weight: weight, color: _color(color), dark: dark);

  @override
  String fit(String value, double size, double available, String weight) =>
      ports.fit(value, size, available, weight);

  @override
  List<String> wrap(String value, double width, double size, String weight) =>
      ports.wrap(value, width, size, weight);

  @override
  void hit(double x, double y, double width, double height, String action, String label) =>
      hudHitRegion(sink, x, y, width, height, action, label);

  @override
  void image(String key, double x, double y, double width, double height) {
    if (key.isEmpty) {
      return;
    }
    sink.op(<Object?>['image', key, x, y, width, height]);
  }

  @override
  void circle(double cx, double cy, double radius, List<double> color) =>
      sink.op(<Object?>['ellipse', _color(color), cx - radius, cy - radius, radius * 2, radius * 2]);

  @override
  double measure(String value, double size, String weight) => ports.glyphWidth(value, size, weight);

  @override
  void command(List<Object?> command) => sink.op(command);
}
