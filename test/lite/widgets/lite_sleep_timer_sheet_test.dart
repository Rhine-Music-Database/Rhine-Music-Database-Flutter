import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/domain/player/sleep_timer_controller.dart';
import 'package:rhine_music_database/lite/widgets/lite_sleep_timer_sheet.dart';

/// 固定时钟：面板里的 ticker 不会把倒计时推走，断言只看显式调用结果。
DateTime _frozen() => DateTime(2026, 12, 13, 12, 0, 0);

Widget _host(SleepTimerController timer) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (BuildContext context) => Center(
          child: ElevatedButton(
            onPressed: () => showLiteSleepTimerSheet(context, timer),
            child: const Text('打开定时'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openSheet(WidgetTester tester, SleepTimerController timer) async {
  await tester.pumpWidget(_host(timer));
  await tester.tap(find.text('打开定时'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('点击「定时」弹出面板，点 15 分钟会 startSleepTimer(15)', (
    WidgetTester tester,
  ) async {
    final SleepTimerController timer = SleepTimerController(now: _frozen);
    addTearDown(timer.dispose);
    await _openSheet(tester, timer);

    expect(find.text('定时停止播放'), findsOneWidget);
    expect(find.text('15 分钟'), findsOneWidget);
    expect(timer.mode, SleepTimerMode.off);

    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();

    expect(timer.mode, SleepTimerMode.countdown);
    expect(timer.remainingSeconds, 15 * 60);
    expect(find.text('定时停止播放'), findsNothing, reason: '选择后应关闭面板');
    timer.dispose();
  });

  testWidgets('自定义非法输入不触发定时', (WidgetTester tester) async {
    final SleepTimerController timer = SleepTimerController(now: _frozen);
    addTearDown(timer.dispose);
    await _openSheet(tester, timer);

    await tester.enterText(find.byType(TextField), 'abc');
    await tester.tap(find.text('开始'));
    await tester.pumpAndSettle();

    expect(timer.mode, SleepTimerMode.off);
    expect(timer.remainingSeconds, -1);
    expect(find.text('定时停止播放'), findsOneWidget, reason: '非法输入不关闭面板');
  });

  testWidgets('自定义合法输入 7 分钟生效', (WidgetTester tester) async {
    final SleepTimerController timer = SleepTimerController(now: _frozen);
    addTearDown(timer.dispose);
    await _openSheet(tester, timer);

    await tester.enterText(find.byType(TextField), '7');
    await tester.tap(find.text('开始'));
    await tester.pumpAndSettle();

    expect(timer.mode, SleepTimerMode.countdown);
    expect(timer.remainingSeconds, 7 * 60);
    expect(find.text('定时停止播放'), findsNothing);
    timer.dispose();
  });

  testWidgets('激活态显示「取消定时」，点击后 cancelSleepTimer 等价生效', (
    WidgetTester tester,
  ) async {
    final SleepTimerController timer = SleepTimerController(now: _frozen);
    addTearDown(timer.dispose);
    timer.startMinutes(15);
    await _openSheet(tester, timer);

    expect(find.text('取消定时'), findsOneWidget);
    expect(find.text('剩余 15:00'), findsOneWidget);

    await tester.tap(find.text('取消定时'));
    await tester.pumpAndSettle();

    expect(timer.mode, SleepTimerMode.off);
    expect(timer.badgeText(), '');
    expect(find.text('定时停止播放'), findsNothing);
  });

  testWidgets('「播完当前歌曲」勾选写回控制器', (WidgetTester tester) async {
    final SleepTimerController timer = SleepTimerController(now: _frozen);
    addTearDown(timer.dispose);
    await _openSheet(tester, timer);

    expect(timer.finishCurrentTrack, isFalse);
    await tester.tap(find.text('播完当前歌曲后停止'));
    await tester.pumpAndSettle();
    expect(timer.finishCurrentTrack, isTrue);
  });
}
