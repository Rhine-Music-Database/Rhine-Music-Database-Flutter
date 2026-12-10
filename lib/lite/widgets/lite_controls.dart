// [file] lite_controls.dart - 区块索引: [glyph] [heading] [tabs] [gesture] [refresh]
// [glyph]
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../debug/lite_perf.dart';
import '../app/lite_theme.dart';
import 'lite_infinity_loader.dart';

enum LiteGlyph {
  search,
  person,
  chevronRight,
  chevronDown,
  swap,
  music,
  album,
  playlist,
  plus,
  close,
  play,
  pause,
  next,
  previous,
  queue,
  more,
  back,
  download,
  arrowRight,
}

// [icons] 自绘字形，避免依赖未打包的 Material Icons。
class LiteIcon extends StatelessWidget {
  const LiteIcon(this.glyph, {this.size = 20, this.color, super.key});

  final LiteGlyph glyph;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _LiteIconPainter(glyph, color ?? LitePalette.of(context).ink),
    ),
  );
}

class _LiteIconPainter extends CustomPainter {
  const _LiteIconPainter(this.glyph, this.color);

  final LiteGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, size.shortestSide * .075)
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    final Paint fill = Paint()..color = color;
    final double w = size.width;
    final double h = size.height;
    switch (glyph) {
      case LiteGlyph.search:
        canvas.drawCircle(Offset(w * .43, h * .42), w * .25, stroke);
        canvas.drawLine(
          Offset(w * .61, h * .61),
          Offset(w * .82, h * .82),
          stroke,
        );
      case LiteGlyph.person:
        canvas.drawCircle(Offset(w * .5, h * .3), w * .16, stroke);
        canvas.drawArc(
          Rect.fromLTRB(w * .2, h * .46, w * .8, h * .98),
          math.pi,
          math.pi,
          false,
          stroke,
        );
      case LiteGlyph.chevronRight:
        canvas.drawLine(
          Offset(w * .37, h * .22),
          Offset(w * .66, h * .5),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .66, h * .5),
          Offset(w * .37, h * .78),
          stroke,
        );
      case LiteGlyph.chevronDown:
        canvas.drawLine(
          Offset(w * .22, h * .37),
          Offset(w * .5, h * .66),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .5, h * .66),
          Offset(w * .78, h * .37),
          stroke,
        );
      case LiteGlyph.swap:
        canvas.drawLine(
          Offset(w * .18, h * .34),
          Offset(w * .79, h * .34),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .66, h * .18),
          Offset(w * .82, h * .34),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .82, h * .66),
          Offset(w * .21, h * .66),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .34, h * .5),
          Offset(w * .18, h * .66),
          stroke,
        );
      case LiteGlyph.music:
        canvas.drawLine(
          Offset(w * .42, h * .24),
          Offset(w * .42, h * .7),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .42, h * .24),
          Offset(w * .76, h * .17),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .76, h * .17),
          Offset(w * .76, h * .61),
          stroke,
        );
        canvas.drawCircle(Offset(w * .31, h * .72), w * .12, fill);
        canvas.drawCircle(Offset(w * .65, h * .63), w * .12, fill);
      case LiteGlyph.album:
        canvas.drawCircle(Offset(w * .5, h * .5), w * .34, stroke);
        canvas.drawCircle(Offset(w * .5, h * .5), w * .1, stroke);
      case LiteGlyph.playlist:
        for (final double y in <double>[.25, .5, .75]) {
          canvas.drawLine(
            Offset(w * .16, h * y),
            Offset(w * .58, h * y),
            stroke,
          );
        }
        canvas.drawCircle(Offset(w * .76, h * .68), w * .12, fill);
        canvas.drawLine(
          Offset(w * .76, h * .31),
          Offset(w * .76, h * .68),
          stroke,
        );
      case LiteGlyph.plus:
        canvas.drawLine(
          Offset(w * .5, h * .18),
          Offset(w * .5, h * .82),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .18, h * .5),
          Offset(w * .82, h * .5),
          stroke,
        );
      case LiteGlyph.close:
        canvas.drawLine(Offset(w * .2, h * .2), Offset(w * .8, h * .8), stroke);
        canvas.drawLine(Offset(w * .8, h * .2), Offset(w * .2, h * .8), stroke);
      case LiteGlyph.play:
        canvas.drawPath(
          Path()
            ..moveTo(w * .31, h * .18)
            ..lineTo(w * .82, h * .5)
            ..lineTo(w * .31, h * .82)
            ..close(),
          fill,
        );
      case LiteGlyph.pause:
        canvas.drawRect(
          Rect.fromLTWH(w * .24, h * .18, w * .18, h * .64),
          fill,
        );
        canvas.drawRect(
          Rect.fromLTWH(w * .58, h * .18, w * .18, h * .64),
          fill,
        );
      case LiteGlyph.next:
        canvas.drawPath(
          Path()
            ..moveTo(w * .18, h * .2)
            ..lineTo(w * .58, h * .5)
            ..lineTo(w * .18, h * .8)
            ..close(),
          fill,
        );
        canvas.drawRect(Rect.fromLTWH(w * .66, h * .2, w * .12, h * .6), fill);
      case LiteGlyph.previous:
        canvas.drawPath(
          Path()
            ..moveTo(w * .82, h * .2)
            ..lineTo(w * .42, h * .5)
            ..lineTo(w * .82, h * .8)
            ..close(),
          fill,
        );
        canvas.drawRect(Rect.fromLTWH(w * .22, h * .2, w * .12, h * .6), fill);
      case LiteGlyph.queue:
        for (final double y in <double>[.24, .46, .68]) {
          canvas.drawLine(
            Offset(w * .18, h * y),
            Offset(w * .62, h * y),
            stroke,
          );
          canvas.drawCircle(Offset(w * .75, h * y), w * .07, fill);
        }
      case LiteGlyph.more:
        for (final double x in <double>[.25, .5, .75]) {
          canvas.drawCircle(Offset(w * x, h * .5), w * .055, fill);
        }
      case LiteGlyph.back:
        canvas.drawLine(
          Offset(w * .78, h * .2),
          Offset(w * .28, h * .5),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .28, h * .5),
          Offset(w * .78, h * .8),
          stroke,
        );
      case LiteGlyph.download:
        canvas.drawLine(
          Offset(w * .5, h * .16),
          Offset(w * .5, h * .65),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .32, h * .48),
          Offset(w * .5, h * .66),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .68, h * .48),
          Offset(w * .5, h * .66),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .2, h * .84),
          Offset(w * .8, h * .84),
          stroke,
        );
      case LiteGlyph.arrowRight:
        canvas.drawLine(
          Offset(w * .18, h * .5),
          Offset(w * .82, h * .5),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .62, h * .28),
          Offset(w * .82, h * .5),
          stroke,
        );
        canvas.drawLine(
          Offset(w * .62, h * .72),
          Offset(w * .82, h * .5),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_LiteIconPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}

// [heading] 页面标题、索引与分隔线。
class LitePageHeading extends StatelessWidget {
  const LitePageHeading({
    required this.title,
    required this.index,
    required this.caption,
    this.trailing,
    super.key,
  });

  final String title;
  final String index;
  final String caption;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    height: 1,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              ColoredBox(
                color: LitePalette.amber,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    index,
                    style: TextStyle(
                      color: palette.paper,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                caption.toUpperCase(),
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 8,
                  letterSpacing: .8,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Divider(height: 1, thickness: .7, color: palette.ink),
        ],
      ),
    );
  }
}

// [tabs] 固定等宽标签条；资料库与发现页共用。
class LiteTabItem {
  const LiteTabItem(this.label, this.value);

  final String label;
  final Object value;
}

class LiteSegmentedTabs extends StatelessWidget {
  const LiteSegmentedTabs({
    required this.items,
    required this.selected,
    required this.onSelected,
    this.onDoubleTap,
    this.height = 43,
    this.translucent = false,
    super.key,
  });

  final List<LiteTabItem> items;
  final Object selected;
  final ValueChanged<Object> onSelected;

  // [tabs] 连点同一选项卡：把该项下的列表送回顶部。
  final ValueChanged<Object>? onDoubleTap;
  final double height;

  /// [frost] 亚克力模式：格子透明、只留分隔线与选中下划线，调用方用
  /// [LiteFrostedPanel] 做底（和底部导航同一套材料）。
  final bool translucent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Row(
        children: <Widget>[
          for (int index = 0; index < items.length; index++)
            Expanded(
              child: LiteCardTabCell(
                label: items[index].label,
                selected: items[index].value == selected,
                onTap: () => onSelected(items[index].value),
                onDoubleTap: onDoubleTap == null
                    ? null
                    : () => onDoubleTap!(items[index].value),
                drawLeftBorder: index > 0,
                translucent: translucent,
              ),
            ),
        ],
      ),
    );
  }
}

// [tabs] 选项卡连点回顶的共用动画；未挂载或已在顶部时不动。
// 调试构建下用性能探针单独结算这次动画的帧：长列表的构建/光栅尖峰都记在窗口里。
void liteScrollToTop(
  ScrollController controller, {
  String target = '',
  int rows = 0,
}) {
  if (!controller.hasClients || controller.position.pixels <= 0) return;
  if (kDebugMode) {
    LitePerfMonitor.count('scroll_to_top');
    LitePerfMonitor.beginWindow('scroll_to_top', <String, Object?>{
      'target': target,
      'rows': rows,
      'from': controller.position.pixels.round(),
    }, 'lite_row');
  }
  final Future<void> animation = controller.animateTo(
    0,
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
  );
  if (kDebugMode) {
    unawaited(animation.whenComplete(LitePerfMonitor.endWindow));
  }
}

// [tabs] 单元格自行判定连点，单击立即生效，不受 GestureDetector 双击延迟影响。
class LiteCardTabCell extends StatefulWidget {
  const LiteCardTabCell({
    required this.label,
    required this.selected,
    required this.onTap,
    this.onDoubleTap,
    this.drawLeftBorder = false,
    this.horizontalPadding = 12,
    this.translucent = false,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final bool drawLeftBorder;
  final double horizontalPadding;

  /// [frost] 亚克力模式：不画格子底色和外框，只留分隔线与选中下划线。
  final bool translucent;

  @override
  State<LiteCardTabCell> createState() => _LiteCardTabCellState();
}

class _LiteCardTabCellState extends State<LiteCardTabCell> {
  static const Duration _doubleTapWindow = Duration(milliseconds: 320);
  DateTime? _lastTapAt;

  void _handleTap() {
    final DateTime now = DateTime.now();
    final DateTime? previous = _lastTapAt;
    _lastTapAt = now;
    widget.onTap();
    final VoidCallback? onDoubleTap = widget.onDoubleTap;
    if (onDoubleTap == null ||
        previous == null ||
        now.difference(previous) > _doubleTapWindow) {
      return;
    }
    _lastTapAt = null;
    onDoubleTap();
  }

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final bool selected = widget.selected;
    final bool translucent = widget.translucent;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: _handleTap,
        child: Container(
          height: double.infinity,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
          decoration: BoxDecoration(
            // [frost] 亚克力模式下底色交给 LiteFrostedPanel，格子只画分隔线。
            color: translucent
                ? Colors.transparent
                : (selected ? palette.paper : palette.surface),
            border: Border(
              left: widget.drawLeftBorder
                  ? BorderSide(color: palette.line, width: .7)
                  : BorderSide.none,
              top: translucent
                  ? BorderSide.none
                  : BorderSide(color: palette.line, width: .7),
              right: translucent
                  ? BorderSide.none
                  : BorderSide(color: palette.line, width: .7),
              bottom: selected
                  ? const BorderSide(color: LitePalette.amber, width: 2)
                  : (translucent
                        ? BorderSide.none
                        : BorderSide(color: palette.line, width: .7)),
            ),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected ? palette.ink : palette.muted,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

// [gesture] 内层分页越界后，按阈值和位移将手势交给外层导航。
class LiteEdgeSwipeBridge extends StatefulWidget {
  const LiteEdgeSwipeBridge({
    required this.child,
    this.onPrevious,
    this.onNext,
    this.threshold = 42,
    this.consume = false,
    this.pointerHandoff = false,
    super.key,
  });

  final Widget child;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final double threshold;
  final bool consume;
  final bool pointerHandoff;

  @override
  State<LiteEdgeSwipeBridge> createState() => _LiteEdgeSwipeBridgeState();
}

class _LiteEdgeSwipeBridgeState extends State<LiteEdgeSwipeBridge> {
  double _distance = 0;
  int _direction = 0;
  Offset? _pointerStart;
  bool _handoffCalled = false;

  bool _notification(ScrollNotification notification) {
    final Axis axis = switch (notification.metrics.axisDirection) {
      AxisDirection.left || AxisDirection.right => Axis.horizontal,
      AxisDirection.up || AxisDirection.down => Axis.vertical,
    };
    if (notification is OverscrollNotification &&
        axis == Axis.horizontal &&
        notification.dragDetails != null &&
        notification.overscroll != 0) {
      final int direction = notification.overscroll < 0 ? -1 : 1;
      if (_direction != 0 && _direction != direction) {
        _distance = 0;
      }
      _direction = direction;
      _distance += notification.overscroll.abs();
    } else if (notification is ScrollUpdateNotification &&
        axis == Axis.horizontal &&
        notification.dragDetails != null) {
      final ScrollMetrics metrics = notification.metrics;
      final double delta =
          notification.dragDetails?.delta.dx.abs() ??
          notification.scrollDelta?.abs() ??
          0;
      final bool beyondStart = metrics.pixels < metrics.minScrollExtent;
      final bool beyondEnd = metrics.pixels > metrics.maxScrollExtent;
      if (!beyondStart && !beyondEnd) {
        _distance = 0;
        _direction = 0;
      } else {
        final int direction = beyondStart ? -1 : 1;
        if (_direction != 0 && _direction != direction) {
          _distance = 0;
        }
        _direction = direction;
        _distance += delta;
      }
    } else if (notification is ScrollEndNotification) {
      final bool crossed = !_handoffCalled && _distance >= widget.threshold;
      final int direction = _direction;
      _distance = 0;
      _direction = 0;
      if (crossed) {
        if (direction < 0) {
          widget.onPrevious?.call();
        } else {
          widget.onNext?.call();
        }
      }
    }
    return widget.consume;
  }

  void _handoff(Offset delta) {
    if (_handoffCalled ||
        delta.dx.abs() < widget.threshold ||
        delta.dy.abs() > delta.dx.abs()) {
      return;
    }
    final VoidCallback? action = delta.dx < 0
        ? widget.onNext
        : widget.onPrevious;
    if (action == null) return;
    _handoffCalled = true;
    action();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _notification,
        child: Listener(
          onPointerDown: (PointerDownEvent event) {
            _pointerStart = widget.pointerHandoff ? event.position : null;
            _handoffCalled = false;
          },
          onPointerUp: (PointerUpEvent event) {
            final Offset? start = _pointerStart;
            _pointerStart = null;
            if (start != null) _handoff(event.position - start);
          },
          onPointerCancel: (_) {
            _pointerStart = null;
            _handoffCalled = false;
          },
          child: widget.child,
        ),
      );
}

class LiteTerminalButton extends StatelessWidget {
  const LiteTerminalButton({
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.icon,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final LiteGlyph? icon;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final Color foreground = primary ? palette.paper : palette.ink;
    return InkWell(
      onTap: onPressed,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: primary ? LitePalette.amber : palette.surface,
          border: Border.all(
            color: primary ? LitePalette.amber : palette.line,
            width: .8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (icon case final LiteGlyph glyph) ...<Widget>[
              LiteIcon(glyph, size: 16, color: foreground),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LiteSurfaceCard extends StatelessWidget {
  const LiteSurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.accent = false,
    super.key,
  });

  final Widget child;
  final EdgeInsets padding;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(
          left: BorderSide(
            color: accent ? LitePalette.amber : palette.line,
            width: accent ? 2 : .8,
          ),
          top: BorderSide(color: palette.line, width: .8),
          right: BorderSide(color: palette.line, width: .8),
          bottom: BorderSide(color: palette.line, width: .8),
        ),
      ),
      child: child,
    );
  }
}

class LiteSectionHeading extends StatelessWidget {
  const LiteSectionHeading({
    required this.index,
    required this.title,
    required this.caption,
    super.key,
  });

  final String index;
  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            color: palette.ink,
            child: Text(
              index,
              style: TextStyle(
                color: palette.paper,
                fontSize: 9,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          // 标题与右侧 caption 都必须可收缩：紧凑屏（360 宽）下两者按固有宽度排
          // 会横向溢出（实测 73px）。标题吃剩余宽度并省略，caption 封顶 160。
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: TextStyle(
                color: palette.muted,
                fontSize: 7,
                letterSpacing: .8,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class LiteSettingRow extends StatelessWidget {
  const LiteSettingRow({
    required this.title,
    required this.value,
    this.subtitle = '',
    this.onTap,
    this.icon = LiteGlyph.chevronRight,
    this.control,
    this.last = false,
    // 默认自带 20px 水平留白用于裸排在页面上；放进 LiteSurfaceCard 等已有
    // 内边距的容器时传 EdgeInsets.symmetric(vertical: 8)，避免双重缩进。
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
    super.key,
  });

  final String title;
  final String subtitle;
  final String value;
  final VoidCallback? onTap;
  final LiteGlyph icon;
  final Widget? control;
  final bool last;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        // [row] 内容距上下分割线的留白 = (minHeight-按钮)/2；10.5px 是 14px 的 3/4。
        constraints: const BoxConstraints(minHeight: 55),
        padding: padding,
        decoration: BoxDecoration(
          border: Border(
            bottom: last
                ? BorderSide.none
                : BorderSide(color: palette.line, width: .7),
          ),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      color: onTap == null ? palette.muted : palette.ink,
                      fontSize: 14,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(color: palette.muted, fontSize: 9),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 14),
            if (control != null)
              control!
            else if (onTap != null)
              Container(
                constraints: const BoxConstraints(minWidth: 116, minHeight: 34),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                color: palette.surface,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(color: palette.muted, fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 10),
                    LiteIcon(icon, size: 14, color: palette.muted),
                  ],
                ),
              ),
            if (control == null && onTap == null)
              Flexible(
                flex: 2,
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(color: palette.muted, fontSize: 11),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// [refresh] 页面刷新代次；LiteCover 监听它，刷新后重新入队失败封面。
class LiteCoverRefreshScope extends InheritedWidget {
  const LiteCoverRefreshScope({
    required this.revision,
    required super.child,
    super.key,
  });

  final ValueListenable<int> revision;

  static ValueListenable<int>? revisionOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LiteCoverRefreshScope>()
      ?.revision;

  @override
  bool updateShouldNotify(LiteCoverRefreshScope oldWidget) =>
      !identical(revision, oldWidget.revision);
}

// [refresh] 统一下拉重载；调试模式记录整次请求耗时。
// [refresh] 下拉刷新头：∞ 加载动画（LiteInfinityLoader）替代 Material 的
// RefreshIndicator——它不支持自定义 spinner，而刷新圈要与 Full 启动动画的
// logo 段一致。触发口径对齐 RefreshIndicator：顶部向下拖过阈值松手即刷新，
// 未过阈值弹回；刷新期间动画吸附在顶部，完成（或失败）后收起。
class LitePullToRefresh extends StatefulWidget {
  const LitePullToRefresh({
    required this.name,
    required this.onRefresh,
    required this.child,
    super.key,
  });

  final String name;
  final Future<void> Function()? onRefresh;
  final Widget child;

  @override
  LitePullToRefreshState createState() => LitePullToRefreshState();
}

class LitePullToRefreshState extends State<LitePullToRefresh>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  /// 刷新头当前高度（px）：拖动时跟手，松手/收尾由 [_settle] 动画接管。
  final ValueNotifier<double> _pull = ValueNotifier<double>(0);

  late final AnimationController _settle =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 220),
      )..addListener(() {
        final double value =
            _settleFrom +
            (_settleTarget - _settleFrom) *
                Curves.easeOutCubic.transform(_settle.value);
        _pull.value = value;
        _dragOffset = value;
      });

  double _settleFrom = 0;
  double _settleTarget = 0;
  double _dragOffset = 0;
  bool _refreshing = false;

  /// 触发阈值：用户手感调校值（曾对齐 RefreshIndicator 的 150，逐步下调）。
  static const double _triggerDistance = 60;

  /// 刷新时动画吸附的 header 高度。
  static const double _snapHeight = 40;

  /// 拖动时 header 跟手的最大高度（超过后只涨进度、不再涨高度）。
  static const double _maxDrag = 120;

  @override
  void dispose() {
    _settle.dispose();
    _pull.dispose();
    _revision.dispose();
    super.dispose();
  }

  /// 程序化触发一次刷新（测试/入口用），语义对齐 `RefreshIndicatorState.show`。
  Future<void> show() => _show();

  Future<void> _settleTo(double target) {
    _settleFrom = _pull.value;
    _settleTarget = target;
    return _settle.forward(from: 0).whenComplete(() {
      _pull.value = target;
      _dragOffset = target;
    });
  }

  Future<void> _show() async {
    final Future<void> Function()? refresh = widget.onRefresh;
    if (refresh == null || _refreshing) {
      return;
    }
    _refreshing = true;
    unawaited(_settleTo(_snapHeight));
    try {
      if (kDebugMode) {
        await LitePerfMonitor.measure(
          'refresh:${widget.name}',
          refresh,
          data: <String, Object?>{'page': widget.name},
        );
      } else {
        await refresh();
      }
    } finally {
      if (mounted) _revision.value++;
      if (mounted) {
        // 收头全程保持刷新态：∞ 缺口继续循环、+/− 保持延伸后的样子，
        // 落底（header 归零、符号退场）后才退出刷新态——不然收起途中
        // 符号会闪回拖动态（− 弹回方块）。
        await _settleTo(0);
        if (mounted) {
          _refreshing = false;
        }
      }
    }
  }

  bool _handleNotification(ScrollNotification notification) {
    if (widget.onRefresh == null || _refreshing) {
      return false;
    }
    // 与 RefreshIndicator 的 notificationPredicate 同口径：只认竖轴。
    // 不按 depth 过滤——列表外面常套着 PageView（横向 Scrollable），
    // 竖直通知经过它时 depth 已 >0。
    switch (notification.metrics.axisDirection) {
      case AxisDirection.up || AxisDirection.down:
        break;
      case AxisDirection.left || AxisDirection.right:
        return false;
    }
    if (notification is ScrollUpdateNotification) {
      final double? scrollDelta = notification.scrollDelta;
      if (notification.dragDetails != null &&
          scrollDelta != null &&
          scrollDelta < 0 &&
          notification.metrics.pixels <= 0) {
        // Bouncing 物理下顶部跟手拖动：pixels 越过 0 向负方向走，
        // scrollDelta 就是负的增量（内容被拖出顶界）。
        // 进度累计不封顶（触发判定要用），视觉高度单独封顶。
        if (_settle.isAnimating) {
          _settle.stop();
        }
        _dragOffset -= scrollDelta;
        _pull.value = math.min(_dragOffset, _maxDrag);
        return false;
      }
      if (notification.dragDetails == null && _dragOffset > 0) {
        // 非拖动帧 = 松手后的第一拍（Bouncing 回弹开始）。对齐
        // RefreshIndicator 的 iOS 行为：越过阈值立即起刷，没越过就弹回。
        if (_dragOffset >= _triggerDistance) {
          unawaited(_show());
        } else if (!_settle.isAnimating) {
          unawaited(_settleTo(0));
        }
        return false;
      }
      if (notification.metrics.pixels > 0 && _dragOffset > 0) {
        // 拖离顶部：已拉出的量作废。
        _dragOffset = 0;
        _pull.value = 0;
        return false;
      }
    }
    if (notification is OverscrollNotification && notification.overscroll < 0) {
      // Clamping 物理的顶部越界兜底（越界增量是负的 start 侧 overscroll）。
      if (_settle.isAnimating) {
        _settle.stop();
      }
      _dragOffset -= notification.overscroll;
      _pull.value = math.min(_dragOffset, _maxDrag);
      return false;
    }
    if (notification is ScrollEndNotification && _dragOffset > 0) {
      if (_dragOffset >= _triggerDistance) {
        unawaited(_show());
      } else {
        unawaited(_settleTo(0));
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final Widget child = LiteCoverRefreshScope(
      revision: _revision,
      child: widget.child,
    );
    if (widget.onRefresh == null) {
      return child;
    }
    return NotificationListener<ScrollNotification>(
      onNotification: _handleNotification,
      child: Stack(
        children: <Widget>[
          child,
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ValueListenableBuilder<double>(
              valueListenable: _pull,
              builder: (BuildContext context, double height, Widget? _) {
                if (height <= 0) {
                  return const SizedBox.shrink();
                }
                return SizedBox(
                  height: height,
                  child: IgnorePointer(
                    child: Center(
                      child: Opacity(
                        opacity: (height / _snapHeight).clamp(0.0, 1.0),
                        child: LiteInfinityLoader(
                          //  基于 56 调整
                          width: 65,
                          color: LitePalette.of(context).ink,
                          // 拖动中缺口位置跟手（0..1）；刷新中交给循环动画。
                          progress: _refreshing
                              ? null
                              : (_dragOffset / _triggerDistance).clamp(
                                  0.0,
                                  1.0,
                                ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class LiteChoiceBox extends StatelessWidget {
  const LiteChoiceBox({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? palette.surface : Colors.transparent,
          border: Border.all(
            color: selected ? palette.muted : palette.line,
            width: .8,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? palette.ink : palette.muted,
            fontSize: 11,
          ),
        ),
      ),
    );
  }
}

class LiteDialogAction<T> {
  const LiteDialogAction(this.label, this.value, {this.primary = false});

  final String label;
  final T value;
  final bool primary;
}

Future<T?> showLiteDialog<T>({
  required BuildContext context,
  required String title,
  required Widget child,
  required List<LiteDialogAction<T>> actions,
}) {
  final LitePalette palette = LitePalette.of(context);
  return showDialog<T>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      backgroundColor: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        decoration: BoxDecoration(
          color: palette.paper,
          border: Border.all(color: palette.line, width: .8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(18, 15, 18, 13),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(
                  bottom: BorderSide(color: palette.line, width: .7),
                ),
              ),
              child: Text(
                title,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: child,
              ),
            ),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.line, width: .7)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final LiteDialogAction<T> action in actions)
                    LiteTerminalButton(
                      label: action.label,
                      primary: action.primary,
                      onPressed: () =>
                          Navigator.of(dialogContext).pop(action.value),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
