import 'package:flutter/material.dart';

import '../../domain/player/sleep_timer_controller.dart';
import '../app/lite_theme.dart';

/// 播放条「定时」按钮弹出的底部面板（issue #198）。
Future<void> showLiteSleepTimerSheet(
  BuildContext context,
  SleepTimerController timer,
) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => _SleepTimerSheet(timer: timer),
  );
}

class _SleepTimerSheet extends StatefulWidget {
  const _SleepTimerSheet({required this.timer});

  final SleepTimerController timer;

  @override
  State<_SleepTimerSheet> createState() => _SleepTimerSheetState();
}

class _SleepTimerSheetState extends State<_SleepTimerSheet> {
  static const List<int> _presets = <int>[15, 30, 45, 60, 90, 120];

  final TextEditingController _custom = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.timer.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.timer.removeListener(_refresh);
    _custom.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) {
      setState(() {});
    }
  }

  void _apply(int minutes) {
    widget.timer.startMinutes(minutes);
    Navigator.of(context).pop();
  }

  void _applyCustom() {
    final int? minutes = int.tryParse(_custom.text.trim());
    if (minutes == null) {
      return;
    }
    _apply(minutes);
  }

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final SleepTimerController timer = widget.timer;
    final bool counting = timer.mode == SleepTimerMode.countdown;
    final String state = counting
        ? '剩余 ${SleepTimerController.formatCountdown(timer.remainingSeconds)}'
        : (timer.waitingForTrackEnd
              ? '等待当前歌曲播完后停止'
              : timer.statusMessage);

    return Container(
      decoration: BoxDecoration(
        color: palette.paper,
        border: Border(top: BorderSide(color: palette.line, width: .8)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '定时停止播放',
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  customBorder: const CircleBorder(),
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.close, size: 20),
                  ),
                ),
              ],
            ),
            if (state.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                state,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              '倒计时',
              style: TextStyle(
                color: palette.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                for (final int minutes in _presets)
                  _TimerChoice(
                    label: '$minutes 分钟',
                    selected: false,
                    onTap: () => _apply(minutes),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _custom,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: palette.ink, fontSize: 14),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '自定义分钟数（1–999）',
                      hintStyle: TextStyle(
                        color: palette.muted,
                        fontSize: 13,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: BorderSide(color: palette.line, width: 1),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: BorderSide(color: palette.line, width: 1),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.zero,
                        borderSide: const BorderSide(
                          color: LitePalette.amber,
                          width: 1.2,
                        ),
                      ),
                    ),
                    onSubmitted: (_) => _applyCustom(),
                  ),
                ),
                const SizedBox(width: 10),
                _TimerChoice(label: '开始', selected: false, onTap: _applyCustom),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: () =>
                  widget.timer.setFinishCurrentTrack(!timer.finishCurrentTrack),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: <Widget>[
                    Icon(
                      timer.finishCurrentTrack
                          ? Icons.check_box_outlined
                          : Icons.check_box_outline_blank,
                      size: 20,
                      color: timer.finishCurrentTrack
                          ? LitePalette.amber
                          : palette.ink,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '播完当前歌曲后停止',
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (timer.active) ...<Widget>[
              const SizedBox(height: 8),
              InkWell(
                onTap: () {
                  widget.timer.cancel();
                  Navigator.of(context).pop();
                },
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border.all(color: palette.line, width: 1),
                  ),
                  child: Text(
                    '取消定时',
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimerChoice extends StatelessWidget {
  const _TimerChoice({
    required this.label,
    required this.selected,
    required this.onTap,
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? palette.surface : Colors.transparent,
          border: Border.all(
            color: selected ? LitePalette.amber : palette.line,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? LitePalette.amber : palette.ink,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
