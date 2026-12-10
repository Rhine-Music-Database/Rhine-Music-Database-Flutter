// [file] lite_audio_controls.dart - 区块索引: [lite-audio-guide] [lite-audio-toggle-row] [lite-audio-section-heading] [lite-audio-status-line] [lite-audio-eq-graph]
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/lite_theme.dart';
import '../../widgets/lite_controls.dart';

// [lite-audio-guide] LiteAudioGuide
class LiteAudioGuide extends StatelessWidget {
  const LiteAudioGuide({
    required this.title,
    required this.body,
    this.status = '',
    this.accent = false,
    super.key,
  });

  final String title;
  final String body;
  final String status;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: LiteSurfaceCard(
        accent: accent,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(width: 3, height: 12, color: LitePalette.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (status.isNotEmpty)
                  Text(
                    status,
                    style: TextStyle(color: palette.muted, fontSize: 9),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              body,
              style: TextStyle(
                color: palette.muted,
                fontSize: 10,
                height: 1.55,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// [lite-audio-toggle-row] LiteAudioToggleRow
class LiteAudioToggleRow extends StatelessWidget {
  const LiteAudioToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.description = '',
    this.enabled = true,
    this.last = false,
    super.key,
  });

  final String title;
  final String subtitle;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Semantics(
      enabled: enabled,
      button: true,
      toggled: value,
      child: InkWell(
        onTap: enabled ? () => onChanged(!value) : null,
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 11, 0, 11),
          decoration: BoxDecoration(
            border: Border(
              bottom: last
                  ? BorderSide.none
                  : BorderSide(color: palette.line, width: .7),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        color: enabled ? palette.ink : palette.muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        subtitle.toUpperCase(),
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 8,
                          letterSpacing: .75,
                        ),
                      ),
                    ],
                    if (description.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        description,
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 10,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Opacity(
                opacity: enabled ? 1 : .45,
                child: IgnorePointer(
                  ignoring: !enabled,
                  child: LiteChoiceBox(
                    label: value ? '开启' : '关闭',
                    selected: value,
                    onTap: () => onChanged(!value),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// [lite-audio-section-heading] LiteAudioSectionHeading
class LiteAudioSectionHeading extends StatelessWidget {
  const LiteAudioSectionHeading({
    required this.index,
    required this.title,
    required this.caption,
    this.action,
    super.key,
  });

  final String index;
  final String title;
  final String caption;
  final Widget? action;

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
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: palette.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            caption,
            style: TextStyle(
              color: palette.muted,
              fontSize: 7,
              letterSpacing: .8,
            ),
          ),
          if (action != null) ...<Widget>[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}

// [lite-audio-status-line] LiteAudioStatusLine
class LiteAudioStatusLine extends StatelessWidget {
  const LiteAudioStatusLine({
    required this.text,
    this.warning = false,
    super.key,
  });

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(
          left: BorderSide(
            color: warning ? LitePalette.amber : palette.line,
            width: warning ? 2 : .8,
          ),
          top: BorderSide(color: palette.line, width: .7),
          right: BorderSide(color: palette.line, width: .7),
          bottom: BorderSide(color: palette.line, width: .7),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(color: palette.muted, fontSize: 9, height: 1.5),
      ),
    );
  }
}

class LiteAudioSliderRow extends StatelessWidget {
  const LiteAudioSliderRow({
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.description = '',
    this.onChangeEnd,
    super.key,
  });

  final String title;
  final String valueLabel;
  final String description;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final bool enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: enabled ? palette.ink : palette.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                valueLabel,
                style: TextStyle(
                  color: enabled ? palette.ink : palette.muted,
                  fontSize: 10,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          if (description.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              description,
              style: TextStyle(color: palette.muted, fontSize: 9, height: 1.4),
            ),
          ],
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: enabled ? LitePalette.amber : palette.line,
              inactiveTrackColor: palette.line,
              thumbColor: enabled ? palette.ink : palette.muted,
              trackHeight: 2,
              trackShape: const RectangularSliderTrackShape(),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
              overlayShape: SliderComponentShape.noOverlay,
              tickMarkShape: SliderTickMarkShape.noTickMark,
              disabledActiveTrackColor: palette.line,
              disabledInactiveTrackColor: palette.line,
              disabledThumbColor: palette.muted,
            ),
            child: SizedBox(
              height: 30,
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                divisions: divisions,
                semanticFormatterCallback: (_) => valueLabel,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// [lite-audio-eq-graph] LiteAudioEqGraph
class LiteAudioEqGraph extends StatelessWidget {
  const LiteAudioEqGraph({
    required this.gains,
    required this.toneLowDb,
    required this.toneMidDb,
    required this.toneHighDb,
    this.enabled = true,
    super.key,
  });

  final List<double> gains;
  final double toneLowDb;
  final double toneMidDb;
  final double toneHighDb;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    return Semantics(
      label: '图形均衡器曲线',
      child: RepaintBoundary(
        child: SizedBox(
          height: 164,
          child: CustomPaint(
            painter: _LiteAudioEqPainter(
              gains: gains,
              toneLowDb: toneLowDb,
              toneMidDb: toneMidDb,
              toneHighDb: toneHighDb,
              line: enabled ? palette.ink : palette.muted,
              grid: palette.line,
              accent: LitePalette.amber,
              fill: palette.surface,
              enabled: enabled,
            ),
          ),
        ),
      ),
    );
  }
}

class _LiteAudioEqPainter extends CustomPainter {
  const _LiteAudioEqPainter({
    required this.gains,
    required this.toneLowDb,
    required this.toneMidDb,
    required this.toneHighDb,
    required this.line,
    required this.grid,
    required this.accent,
    required this.fill,
    required this.enabled,
  });

  final List<double> gains;
  final double toneLowDb;
  final double toneMidDb;
  final double toneHighDb;
  final Color line;
  final Color grid;
  final Color accent;
  final Color fill;
  final bool enabled;

  static const List<String> _labels = <String>[
    '32',
    '64',
    '125',
    '250',
    '500',
    '1k',
    '2k',
    '4k',
    '8k',
    '16k',
  ];

  double _toneAt(double x) {
    final double low = math.pow(1 - x, 2).toDouble();
    final double high = math.pow(x, 2).toDouble();
    final double mid = (1 - low - high).clamp(0, 1);
    return toneLowDb * low + toneMidDb * mid + toneHighDb * high;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const double bottom = 24;
    final Rect chart = Rect.fromLTWH(
      0,
      4,
      size.width,
      size.height - bottom - 4,
    );
    final Paint fillPaint = Paint()
      ..color = fill.withValues(alpha: .7)
      ..style = PaintingStyle.fill;
    final Paint gridPaint = Paint()
      ..color = grid.withValues(alpha: .75)
      ..strokeWidth = .7;
    canvas.drawRect(chart, fillPaint);
    for (int row = 0; row <= 4; row++) {
      final double y = chart.top + chart.height * row / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
    }
    for (int column = 0; column <= 10; column++) {
      final double x = chart.left + chart.width * column / 10;
      canvas.drawLine(Offset(x, chart.top), Offset(x, chart.bottom), gridPaint);
    }
    final double zeroY = chart.top + chart.height * .5;
    canvas.drawLine(
      Offset(chart.left, zeroY),
      Offset(chart.right, zeroY),
      Paint()
        ..color = line.withValues(alpha: .45)
        ..strokeWidth = 1.2,
    );

    final List<Offset> points = <Offset>[];
    final int count = math.max(2, gains.length);
    for (int index = 0; index < count; index++) {
      final double x = chart.left + chart.width * index / (count - 1);
      final double gain = gains.isEmpty
          ? 0
          : gains[index.clamp(0, gains.length - 1)];
      final double total = (gain + _toneAt(index / (count - 1))).clamp(-24, 24);
      final double y = chart.bottom - chart.height * (total + 24) / 48;
      points.add(Offset(x, y));
    }
    final Path curve = Path()..moveTo(points.first.dx, points.first.dy);
    for (int index = 1; index < points.length; index++) {
      final Offset previous = points[index - 1];
      final Offset current = points[index];
      final double midX = (previous.dx + current.dx) * .5;
      curve.cubicTo(
        midX,
        previous.dy,
        midX,
        current.dy,
        current.dx,
        current.dy,
      );
    }
    final Path area = Path.from(curve)
      ..lineTo(points.last.dx, chart.bottom)
      ..lineTo(points.first.dx, chart.bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            accent.withValues(alpha: .16),
            accent.withValues(alpha: 0),
          ],
        ).createShader(chart),
    );
    canvas.drawPath(
      curve,
      Paint()
        ..color = line
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
    final Paint pointPaint = Paint()..color = accent;
    for (final Offset point in points) {
      canvas.drawCircle(point, 2.2, pointPaint);
    }

    for (int index = 0; index < _labels.length; index++) {
      final TextPainter label = TextPainter(
        text: TextSpan(
          text: _labels[index],
          style: TextStyle(color: grid.withValues(alpha: 1), fontSize: 8),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(
        canvas,
        Offset(
          chart.left +
              chart.width * index / (_labels.length - 1) -
              label.width / 2,
          size.height - bottom + 8,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(_LiteAudioEqPainter oldDelegate) =>
      oldDelegate.gains != gains ||
      oldDelegate.toneLowDb != toneLowDb ||
      oldDelegate.toneMidDb != toneMidDb ||
      oldDelegate.toneHighDb != toneHighDb ||
      oldDelegate.enabled != enabled ||
      oldDelegate.line != line ||
      oldDelegate.grid != grid;
}
