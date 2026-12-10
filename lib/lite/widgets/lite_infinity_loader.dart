// [file] lite_infinity_loader.dart - 区块索引: [lite-infinity-loader]
/// Lite 的无限符号加载动画：Full 初始化页 logo 段的循环版。
///
/// 语义来自 Full 启动动画（lib/basic/basic_startup_view.dart 对
/// Qt/src/NativeHudBoot.cpp:16-41 与 :172-212 的移植）：闭合的 ∞ 轮廓
/// （RHINE 的 R 与 H 连成的那条）上开一道断口，断口起点沿轨迹循环。
/// boot 的 movingCut 是匀速循环（约 3.5s/圈）；Lite 按用户定制改为
/// 「起点（− 环左上角，见 [_kRestFraction]）停 200ms → 匀加速出发 →
/// 行程中点达峰值速度 → 匀减速回到起点（无巡航段，见 [_travelEase]）」，
/// 一圈行程 1.75s（boot 对齐值 3.5s 按用户要求速度翻倍，见
/// [LiteInfinityLoader.cycle]）。拖动阶段缺口跟手：从开始下拉到触发阈值
/// 正好行进一圈。
///
/// Lite 装配不引 boot/glyph 那条重依赖链，这一段几何在此自包含复刻；
/// 轮廓数据与采样口径不得单方面改动（要与 Full 的观感保持一致）。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 逐曲线控制点（Qt/src/NativeHudBoot.cpp:35-41，与轮廓里的 C 指令一一对应）。
///
/// 轮廓 SVG 原文（Qt:16-19，R-H 连体的闭合 ∞）：
/// `M295 73C295 41 273 15 240 15C221 15 207 23 192 38C186 43 181 47 176 52
/// C127 96 103 128 70 128C38 128 15 101 15 70C15 39 37 15 70 15
/// C103 15 127 48 156 75C182 99 208 128 240 128C273 128 295 105 295 73Z`
const List<List<double>> _kContourPoints = <List<double>>[
  <double>[295, 41, 273, 15, 240, 15],
  <double>[221, 15, 207, 23, 192, 38],
  <double>[186, 43, 181, 47, 176, 52],
  <double>[127, 96, 103, 128, 70, 128],
  <double>[38, 128, 15, 101, 15, 70],
  <double>[15, 39, 37, 15, 70, 15],
  <double>[103, 15, 127, 48, 156, 75],
  <double>[182, 99, 208, 128, 240, 128],
  <double>[273, 128, 295, 105, 295, 73],
];

/// 逐曲线 512 次采样（不得改小：弧长参数化影响断口位置的均匀度）。
const int _kContourSamples = 512;

/// 断口长度（占整条轮廓的比例）：boot 原值 0.0275（frame>=420 段
/// start = cut + 0.0275）。曾按当时观感放宽到两倍（0.055），后按用户要求
/// 减半回原值。
const double _kCutLength = 0.0275;

/// 缺口起点/停驻点在轮廓上的弧长占比：**− 环（右环）的左上角**——右环
/// 圆心 (240,71.5) 左上 45° 方向的轮廓点（约 (199.5, 31.0)，位于第 2 段
/// 贝塞尔 t≈0.83，与对角线方向对齐度 1.0）。数值由逐曲线弧长积分求得
/// （轮廓总长 771.28）。（曾误定为 + 环左上角 0.5589，按用户指正改到这里。）
const double _kRestFraction = 0.1736;

/// 每圈在起点（− 环左上角）停顿时长（用户定值）。
const Duration _kRestPause = Duration(milliseconds: 200);

/// 巡航段行程曲线：无巡航段——前半程匀加速、后半程匀减速（三角形速度
/// 曲线，峰值速度在行程中点，端点速度为零；用户定值「不用中段巡航」）。
double _travelEase(double t) {
  // 前半程匀加速到峰值、后半程匀减速：s(t) = 2t² (t ≤ ½)；1 − 2(1−t)² (t ≥ ½)。
  return t <= 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t);
}

/// 一段三次贝塞尔 + 它在整条轮廓上的弧长区间。
class _ContourPiece {
  const _ContourPiece({
    required this.from,
    required this.controlA,
    required this.controlB,
    required this.to,
    required this.begin,
    required this.end,
  });

  final ui.Offset from;
  final ui.Offset controlA;
  final ui.Offset controlB;
  final ui.Offset to;
  final double begin;
  final double end;
}

List<_ContourPiece>? _piecesCache;
double? _contourLengthCache;
ui.Rect? _contourBoundsCache;

(List<_ContourPiece>, double, ui.Rect) _contourGeometry() {
  final List<_ContourPiece>? cached = _piecesCache;
  final double? length = _contourLengthCache;
  final ui.Rect? bounds = _contourBoundsCache;
  if (cached != null && length != null && bounds != null) {
    return (cached, length, bounds);
  }
  final List<_ContourPiece> pieces = <_ContourPiece>[];
  double accumulated = 0;
  ui.Offset cursor = const ui.Offset(295, 73);
  double minX = cursor.dx;
  double minY = cursor.dy;
  double maxX = minX;
  double maxY = minY;
  void visit(ui.Offset point) {
    minX = math.min(minX, point.dx);
    minY = math.min(minY, point.dy);
    maxX = math.max(maxX, point.dx);
    maxY = math.max(maxY, point.dy);
  }

  for (final List<double> points in _kContourPoints) {
    final ui.Offset from = cursor;
    final ui.Offset controlA = ui.Offset(points[0], points[1]);
    final ui.Offset controlB = ui.Offset(points[2], points[3]);
    final ui.Offset to = ui.Offset(points[4], points[5]);
    visit(from);
    visit(controlA);
    visit(controlB);
    visit(to);
    final double begin = accumulated;
    ui.Offset sampleCursor = cursor;
    for (int sample = 1; sample <= _kContourSamples; sample++) {
      final double t = sample / _kContourSamples;
      final double inverse = 1 - t;
      final ui.Offset next =
          from * (inverse * inverse * inverse) +
          controlA * (3 * inverse * inverse * t) +
          controlB * (3 * inverse * t * t) +
          to * (t * t * t);
      accumulated += (next - sampleCursor).distance;
      sampleCursor = next;
    }
    pieces.add(
      _ContourPiece(
        from: from,
        controlA: controlA,
        controlB: controlB,
        to: to,
        begin: begin,
        end: accumulated,
      ),
    );
    cursor = to;
  }
  _piecesCache = pieces;
  _contourLengthCache = accumulated;
  _contourBoundsCache = ui.Rect.fromLTRB(minX, minY, maxX, maxY);
  return (pieces, accumulated, _contourBoundsCache!);
}

/// Qt `contourSegment(startFraction, lengthFraction)` 的 Path 版：在参数区间
/// [start, start+length] 上切出**连续开路径**（跨闭合点时用两圈扫描拼一段），
/// 两端就是断口的平头端点——与 boot 描边一致（Qt 不用虚线避免发丝缝）。
ui.Path _segmentPath(double startFraction, double lengthFraction) {
  final (List<_ContourPiece> pieces, double size, _) = _contourGeometry();
  final ui.Path path = ui.Path();
  if (pieces.isEmpty || size <= 0 || lengthFraction <= 0) {
    return path;
  }
  final double epsilon = 1e-9 * size;
  double begin = (startFraction * size) % size;
  if (begin < 0) {
    begin += size;
  }
  final double end = begin + lengthFraction.clamp(0.0, 1.0) * size;
  bool started = false;
  for (int lap = 0; lap < 2; lap++) {
    for (final _ContourPiece piece in pieces) {
      final double shift = lap * size;
      final double low = math.max(begin, shift + piece.begin);
      final double high = math.min(end, shift + piece.end);
      final double span = piece.end - piece.begin;
      if (high <= low + epsilon || span <= 0) {
        continue;
      }
      final double from = ((low - shift - piece.begin) / span).clamp(0.0, 1.0);
      final double to = ((high - shift - piece.begin) / span).clamp(0.0, 1.0);
      if (to <= from) {
        continue;
      }
      // De Casteljau：与 Full 的 _subContour 同式，切出几何一致的子曲线。
      ui.Offset mix(ui.Offset a, ui.Offset b, double t) => a + (b - a) * t;
      final ui.Offset a1 = mix(piece.from, piece.controlA, from);
      final ui.Offset a2 = mix(piece.controlA, piece.controlB, from);
      final ui.Offset a3 = mix(piece.controlB, piece.to, from);
      final ui.Offset b1 = mix(a1, a2, from);
      final ui.Offset b2 = mix(a2, a3, from);
      final ui.Offset head = mix(b1, b2, from);
      final double local = from >= 1 ? 1.0 : (to - from) / (1 - from);
      final ui.Offset d1 = mix(head, b2, local);
      final ui.Offset d2 = mix(b2, a3, local);
      final ui.Offset d3 = mix(a3, piece.to, local);
      final ui.Offset e1 = mix(d1, d2, local);
      final ui.Offset e2 = mix(d2, d3, local);
      final ui.Offset tail = mix(e1, e2, local);
      if (!started) {
        path.moveTo(head.dx, head.dy);
        started = true;
      }
      path.cubicTo(d1.dx, d1.dy, e1.dx, e1.dy, tail.dx, tail.dy);
    }
  }
  return path;
}

/// 左圆 + / 右圆 − 的半臂长（轮廓坐标）：环半径约 55、内径约 40，
/// 26 让横杠端角（26,15）离环还有余量。
const double _kGlyphArm = 26;

/// +/− 符号笔画粗细 = 外圈线宽的比例
const double _kGlyphStrokeRatio = 0.6;

/// 拖动中 − 方块边长的起点（占线宽比例）：0.3 → 1.0 随拉距长满。
const double _kMinusSquareFrom = 0.3;

/// 第二阶段（+ 旋转、− 延伸）在下拉行程中的起点占比：只占最后 25%
/// （用户定值），前 75% 是 − 方块长大。
const double _kPhaseTwoFrom = 0.75;

/// 拖动中整体放大的起点：0.55 → 1.0 随拉距长满（刷新时保持满幅）。
const double _kLoaderScaleFrom = 0.55;

// [lite-infinity-loader] LiteInfinityLoader
/// 无限符号加载动画：整条 ∞ 轮廓上，一道 [_kCutLength] 长的断口沿轨迹循环。
///
/// [progress] 非空时缺口停在给定行程（0..1 圈，0 = 起点「− 环左上角」，
/// 1 = 恰好跑满一圈回到起点；下拉跟手反馈用），组件不自己跑动画；为 null
/// 时按内部时间轴循环：起点停 [_kRestPause] → 匀加速出发 → 行程中点达
/// 峰值速度 → 匀减速回到起点（一圈行程时长 = [cycle]，完整周期 = cycle + 停顿）。
///
/// 符号动画（第二阶段占下拉行程的最后 25%，随拉距驱动）：
/// - 拖动中整体随拉距放大（[_kLoaderScaleFrom] → 1.0）；前 75% − 方块
///   长大（[_kMinusSquareFrom] → 1 倍符号线宽）；最后 25%（[_kPhaseTwoFrom]）
///   第二阶段：+ 逆时针旋转 90°、− 左右延伸成横杠。
/// - 松手触发刷新（progress 转 null）时符号已是终态，直接贴住不重播；
///   缺口循环从起点停顿段重新开演。
class LiteInfinityLoader extends StatefulWidget {
  const LiteInfinityLoader({
    super.key,
    this.width = 56,
    this.color,
    this.strokeWidth = 6,
    this.cycle = const Duration(milliseconds: 1750),
    this.progress,
  });

  /// 绘制宽度（高按轮廓 280:113 的比例自动得出）。
  final double width;

  final Color? color;

  /// 目标线宽（以最终渲染尺寸计；绘制时按缩放折回轮廓坐标系）。
  final double strokeWidth;

  /// 一圈行程的时长（不含起点停顿；一圈完整周期 = cycle + [_kRestPause]）。
  final Duration cycle;

  /// 外部驱动的缺口行程（0..1 圈，0 = 起点「正左上角」）；null = 内部循环。
  final double? progress;

  @override
  State<LiteInfinityLoader> createState() => _LiteInfinityLoaderState();
}

class _LiteInfinityLoaderState extends State<LiteInfinityLoader>
    with TickerProviderStateMixin {
  /// 循环时间轴控制器：周期 = 一圈行程（[LiteInfinityLoader.cycle]）+
  /// 起点停顿（[_kRestPause]）；[value] 0..1 经 [_loopCut] 映射为
  /// 「停顿 → 加速 → 减速」的缺口行程。
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.cycle + _kRestPause,
  );

  /// 符号姿态占位（0 = 拖动初态：+ 直立、− 小方块；1 = 终态：+ 已逆时针
  /// 转 90°、− 为横杠）。第二阶段动画随下拉由 [pull] 驱动后，这个控制器
  /// 不再播放动画——只在松手时贴 1、回到拖动态时归 0；born-null（程序化
  /// 刷新态）在 initState 里直接置 1。
  late final AnimationController _glyph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 840),
  );

  @override
  void initState() {
    super.initState();
    if (widget.progress == null) {
      // 出生即刷新态（程序化 show / 父层保持刷新态收头）：符号已是
      // 延伸/旋转后的样子，缺口直接进循环。
      _glyph.value = 1;
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant LiteInfinityLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool driven = widget.progress != null;
    final bool wasDriven = oldWidget.progress != null;
    if (!driven && wasDriven) {
      // 松手触发刷新：符号第二阶段已随下拉走完（拉满时就是终态），这里
      // 只需贴到终态，不重播动画。拖满一圈缺口正好回到起点；循环从停顿
      // 段重新开演（停 200ms 再出发）。
      _glyph.value = 1;
      _controller
        ..stop()
        ..value = 0;
    } else if (driven && !wasDriven) {
      // 回到拖动态：符号复位（方块、直立），下次刷新重新演。
      _glyph.value = 0;
    }
    if (driven == _controller.isAnimating) {
      if (driven) {
        _controller.stop();
      } else {
        _controller.repeat();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _glyph.dispose();
    super.dispose();
  }

  /// 循环时间轴（0..1，含停顿段）→ 缺口行程（0..1 圈）：
  /// [0, 停顿] 缺口停在起点（− 环左上角）；之后 [_travelEase] 出发/回场——
  /// 前半程匀加速、后半程匀减速（无巡航段），与停顿衔接成
  /// 「停 200ms → 加速 → 减速 → 停」的完整节奏。
  double _loopCut(double timeline) {
    final double pauseFrac =
        _kRestPause.inMilliseconds /
        (widget.cycle + _kRestPause).inMilliseconds;
    if (timeline <= pauseFrac) {
      return 0;
    }
    final double travel = ((timeline - pauseFrac) / (1 - pauseFrac)).clamp(
      0.0,
      1.0,
    );
    return _travelEase(travel);
  }

  @override
  Widget build(BuildContext context) {
    final (List<_ContourPiece> _, double _, ui.Rect bounds) =
        _contourGeometry();
    final double height = widget.width * bounds.height / bounds.width;
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_controller, _glyph]),
      builder: (BuildContext context, Widget? child) {
        final double? pull = widget.progress;
        final double refreshT = Curves.easeOutCubic.transform(_glyph.value);
        Widget loader = CustomPaint(
          size: Size(widget.width, height),
          painter: _InfinityPainter(
            cut: pull ?? _loopCut(_controller.value),
            color: widget.color ?? const Color(0xff101410),
            strokeWidth: widget.strokeWidth,
            pull: pull,
            refreshT: refreshT,
          ),
        );
        if (pull != null) {
          // 拖动中整体跟随拉距放大；刷新态保持满幅。
          loader = Transform.scale(
            scale: _kLoaderScaleFrom + (1 - _kLoaderScaleFrom) * pull,
            child: loader,
          );
        }
        return loader;
      },
    );
  }
}

class _InfinityPainter extends CustomPainter {
  const _InfinityPainter({
    required this.cut,
    required this.color,
    required this.strokeWidth,
    required this.pull,
    required this.refreshT,
  });

  /// 缺口行程（0..1 圈，0 = 起点「− 环左上角」；经 [_kRestFraction] 相位
  /// 偏移落到轮廓坐标，跨闭合点时 wrap）。
  final double cut;
  final Color color;
  final double strokeWidth;

  /// 拖动进度（0..1）；null = 刷新态（符号姿态由 [refreshT] 驱动）。
  final double? pull;

  /// 刷新态符号姿态值（0..1，已过缓动）：拖动中不使用（姿态随 [pull]），
  /// 循环中恒为 1（终态：+ 已转 90°、− 为横杠）。
  final double refreshT;

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    final (_, double length, ui.Rect bounds) = _contourGeometry();
    if (length <= 0 || bounds.width <= 0) {
      return;
    }
    final double scale = math.min(
      size.width / bounds.width,
      size.height / bounds.height,
    );
    // 缺口起点 = 行程值 + 起点相位（[_kRestFraction]，行程 0 = 正左上角）。
    // 整条线 = [gapStart + 断口, gapStart + 1]，断口 [gapStart, gapStart +
    // _kCutLength] 留空——与 boot frame>=420 段同式（start = cut + cutLength）。
    final double gapStart = (cut + _kRestFraction) % 1.0;
    final ui.Path segment = _segmentPath(
      gapStart + _kCutLength,
      1 - _kCutLength,
    );
    canvas.save();
    canvas.translate(
      (size.width - bounds.width * scale) / 2 - bounds.left * scale,
      (size.height - bounds.height * scale) / 2 - bounds.top * scale,
    );
    canvas.scale(scale, scale);
    final double strokeUnits = strokeWidth / scale;
    final ui.Paint paint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      // Qt QPainter 的默认平头端点：断口两端就是两道干净的切口。
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = strokeUnits
      ..color = color;
    canvas.drawPath(segment, paint);
    // 左圆 + / 右圆 −：直角平头笔画（与轮廓的 butt 端点同款，用户要求直角）。
    // 粗细取外圈线宽的 50%（用户定值）；圆心取轮廓坐标
    // （左 70,71.5 / 右 240,71.5，环半径约 55、内径约 40）。
    final double glyphUnits = strokeUnits * _kGlyphStrokeRatio;
    final ui.Paint glyph = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = glyphUnits
      ..color = color;
    // +：第二阶段（逆时针 90°）只占下拉行程的最后 25%——前 75% 直立
    // 跟随，后 25% 随拉距转满；刷新态（循环中）由 refreshT 驱动（终态）。
    // canvas.rotate 正角在 y 向下坐标系里是顺时针，逆时针取负角。
    final double? dragPull = pull;
    final double glyphT = dragPull == null
        ? refreshT
        : ((dragPull - _kPhaseTwoFrom) / (1 - _kPhaseTwoFrom)).clamp(0.0, 1.0);
    canvas.save();
    canvas.translate(70, 71.5);
    if (glyphT > 0) {
      canvas.rotate(-math.pi / 2 * glyphT);
    }
    canvas.drawLine(
      const ui.Offset(-_kGlyphArm, 0),
      const ui.Offset(_kGlyphArm, 0),
      glyph,
    );
    canvas.drawLine(
      const ui.Offset(0, -_kGlyphArm),
      const ui.Offset(0, _kGlyphArm),
      glyph,
    );
    canvas.restore();
    // −：前 75% 是方块长大（边长 0.3 → 1 倍符号线宽，butt 端点下
    // 「长度 == 厚度」即标准方块）；最后 25% 第二阶段，左右延伸成横杠
    // （半长 ½边长 → _kGlyphArm）。刷新态由 refreshT 驱动（恒为终态）。
    double minusSide;
    double minusHalf;
    if (dragPull != null) {
      final double squareT = (dragPull / _kPhaseTwoFrom).clamp(0.0, 1.0);
      minusSide =
          glyphUnits * (_kMinusSquareFrom + (1 - _kMinusSquareFrom) * squareT);
      minusHalf = minusSide / 2 + (_kGlyphArm - minusSide / 2) * glyphT;
    } else {
      minusSide = glyphUnits;
      minusHalf = glyphUnits / 2 + (_kGlyphArm - glyphUnits / 2) * refreshT;
    }
    final ui.Paint minus = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = minusSide
      ..color = color;
    canvas.drawLine(
      ui.Offset(240 - minusHalf, 71.5),
      ui.Offset(240 + minusHalf, 71.5),
      minus,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InfinityPainter oldDelegate) =>
      oldDelegate.cut != cut ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.pull != pull ||
      oldDelegate.refreshT != refreshT;
}
