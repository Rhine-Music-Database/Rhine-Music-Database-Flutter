import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/domain/player/sleep_timer_controller.dart';

/// 固定时钟：控制器内部 250ms ticker 与测试共用同一 now，时间不前进，
/// 因此只有显式 [SleepTimerController.advanceMs] 会推动倒计时。
DateTime _frozen() => DateTime(2026, 12, 13, 12, 0, 0);

SleepTimerController _build() {
  final SleepTimerController timer = SleepTimerController(now: _frozen);
  addTearDown(timer.dispose);
  return timer;
}

/// 记录 onPauseRequest 次数，并统计 listener 触发次数。
final class _Probe {
  int pauses = 0;
  int emits = 0;

  void attach(SleepTimerController timer) {
    timer.onPauseRequest = () => pauses++;
    timer.addListener(() => emits++);
  }
}

void main() {
  group('startMinutes 边界', () {
    test('0 与 -3 钳到 minMinutes(1)', () {
      for (final int minutes in <int>[0, -3]) {
        final SleepTimerController timer = _build();
        timer.startMinutes(minutes);
        expect(timer.mode, SleepTimerMode.countdown, reason: 'minutes=$minutes');
        expect(timer.remainingSeconds, 60, reason: 'minutes=$minutes');
        expect(timer.badgeText(), '01:00', reason: 'minutes=$minutes');
      }
    });

    test('1000 钳到 maxMinutes(999)', () {
      final SleepTimerController timer = _build();
      timer.startMinutes(1000);
      expect(timer.mode, SleepTimerMode.countdown);
      expect(timer.remainingSeconds, 999 * 60);
      expect(timer.badgeText(), '999:00');
    });

    test('1 与 999 原样生效', () {
      final SleepTimerController timer = _build();
      timer.startMinutes(1);
      expect(timer.remainingSeconds, 60);
      timer.startMinutes(999);
      expect(timer.remainingSeconds, 59940);
    });
  });

  group('remainingSeconds 向上取整', () {
    test('60000 → 60，剩 1500ms → 2，剩 1ms → 1', () {
      final SleepTimerController timer = _build();
      timer.startMinutes(1);
      expect(timer.remainingSeconds, 60);
      timer.advanceMs(58500);
      expect(timer.remainingSeconds, 2);
      timer.advanceMs(1499);
      expect(timer.remainingSeconds, 1);
    });

    test('归零即开火：mode 离开 countdown，remainingSeconds 转 -1', () {
      final SleepTimerController timer = _build();
      timer.startMinutes(1);
      timer.advanceMs(60000);
      expect(timer.mode, SleepTimerMode.off);
      // 产品语义：m_remainingMs 归零的同一刻就 _triggerStop，countdown 分支
      // 不再可达，因此对外永远是 -1；不存在“countdown 且剩 0 返回 0”的状态。
      expect(timer.remainingSeconds, -1);
    });

    test('非倒计时返回 -1', () {
      final SleepTimerController timer = _build();
      expect(timer.remainingSeconds, -1);
      timer.startMinutes(5);
      timer.cancel();
      expect(timer.remainingSeconds, -1);
    });
  });

  group('badgeText', () {
    test('MM:SS 两位补零，999 分钟为 999:00', () {
      final SleepTimerController timer = _build();
      timer.startMinutes(1);
      expect(timer.badgeText(), '01:00');
      timer.startMinutes(999);
      expect(timer.badgeText(), '999:00');
      timer.startMinutes(2);
      timer.advanceMs(61000);
      expect(timer.badgeText(), '00:59');
    });

    test('formatCountdown 负数按 0 处理', () {
      expect(SleepTimerController.formatCountdown(0), '00:00');
      expect(SleepTimerController.formatCountdown(-5), '00:00');
      expect(SleepTimerController.formatCountdown(59), '00:59');
      expect(SleepTimerController.formatCountdown(59940), '999:00');
    });

    test('非倒计时为空串', () {
      final SleepTimerController timer = _build();
      expect(timer.badgeText(), '');
      timer.startMinutes(5);
      timer.cancel();
      expect(timer.badgeText(), '');
    });
  });

  group('cancel 幂等', () {
    test('连按两次只发一次通知，状态停在 off', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.startMinutes(5);
      final int afterStart = probe.emits;
      timer.cancel();
      expect(probe.emits, afterStart + 1);
      timer.cancel();
      expect(probe.emits, afterStart + 1, reason: 'off 状态下第二次 cancel 不得再通知');
      expect(timer.mode, SleepTimerMode.off);
      expect(timer.remainingSeconds, -1);
      expect(timer.badgeText(), '');
      expect(timer.statusMessage, '');
    });

    test('未启动时 cancel 无副作用', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.cancel();
      expect(probe.emits, 0);
      expect(timer.active, isFalse);
    });
  });

  group('advanceMs 非正数忽略', () {
    test('0 与负数都不推动倒计时', () {
      final SleepTimerController timer = _build();
      timer.startMinutes(1);
      timer.advanceMs(0);
      timer.advanceMs(-5000);
      expect(timer.remainingSeconds, 60);
      expect(timer.mode, SleepTimerMode.countdown);
    });

    test('非倒计时下 advanceMs 不影响状态', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.advanceMs(60000);
      expect(timer.mode, SleepTimerMode.off);
      expect(probe.pauses, 0);
    });
  });

  group('到点', () {
    test('onPauseRequest 恰好一次，之后 advanceMs 不再回调', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.startMinutes(1);
      timer.advanceMs(60000);
      expect(probe.pauses, 1);
      expect(timer.mode, SleepTimerMode.off);
      expect(timer.statusMessage, SleepTimerController.firedMessage);
      timer.advanceMs(60000);
      timer.advanceMs(1000);
      expect(probe.pauses, 1, reason: '开火后不得重复暂停');
    });

    test('超量推进仍只回调一次', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.startMinutes(1);
      timer.advanceMs(999999);
      expect(probe.pauses, 1);
      expect(timer.mode, SleepTimerMode.off);
    });
  });

  group('完成后停（AfterTrack）', () {
    test('勾选且在播：到点进 afterTrack、不立即暂停，ended 序号上升才暂停', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.setFinishCurrentTrack(true);
      timer.observePlayback(
        hasTrack: true,
        playing: true,
        trackSerial: 7,
        remainingTrackMs: 20000,
      );
      timer.startMinutes(1);
      timer.advanceMs(60000);

      expect(timer.mode, SleepTimerMode.afterTrack);
      expect(timer.waitingForTrackEnd, isTrue);
      expect(probe.pauses, 0, reason: '进 afterTrack 时不得暂停');
      expect(timer.statusMessage, SleepTimerController.waitingMessage);
      expect(timer.remainingSeconds, -1);
      expect(timer.badgeText(), '');

      // 仅 id 变化：BasicController 手动切歌不改 ended 序号，serial 不变。
      timer.observePlayback(
        hasTrack: true,
        playing: true,
        trackSerial: 7,
        remainingTrackMs: 180000,
      );
      expect(probe.pauses, 0, reason: '仅 id 变化（serial 不变）不得暂停');
      expect(timer.mode, SleepTimerMode.afterTrack);

      // 自然曲终：ended 序号上升 → serial 变化。
      timer.observePlayback(
        hasTrack: true,
        playing: true,
        trackSerial: 8,
        remainingTrackMs: 180000,
      );
      expect(probe.pauses, 1);
      expect(timer.mode, SleepTimerMode.off);
      expect(timer.statusMessage, SleepTimerController.firedMessage);
    });

    test('取消后不再等待消失；再次 advanceMs 不重复暂停', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.setFinishCurrentTrack(true);
      timer.observePlayback(
        hasTrack: true,
        playing: true,
        trackSerial: 1,
        remainingTrackMs: 5000,
      );
      timer.startMinutes(1);
      timer.advanceMs(60000);
      timer.observePlayback(
        hasTrack: true,
        playing: true,
        trackSerial: 2,
        remainingTrackMs: 5000,
      );
      expect(probe.pauses, 1);
      timer.advanceMs(60000);
      expect(probe.pauses, 1);
    });

    test('勾选但未在播：到点直接暂停', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = _build();
      probe.attach(timer);
      timer.setFinishCurrentTrack(true);
      timer.observePlayback(
        hasTrack: true,
        playing: false,
        trackSerial: 1,
        remainingTrackMs: 5000,
      );
      timer.startMinutes(1);
      timer.advanceMs(60000);
      expect(probe.pauses, 1);
      expect(timer.mode, SleepTimerMode.off);
    });

    test('transitionGuarded 只在最后 15 秒且曲目剩余更长时为真', () {
      final SleepTimerController timer = _build();
      timer.setFinishCurrentTrack(true);
      timer.observePlayback(
        hasTrack: true,
        playing: true,
        trackSerial: 1,
        remainingTrackMs: 30000,
      );
      timer.startMinutes(1);
      expect(timer.transitionGuarded, isFalse, reason: '剩 60s 尚未进闸门');
      timer.advanceMs(52000); // 剩 8000ms
      expect(timer.transitionGuarded, isTrue);
      timer.advanceMs(6000); // 剩 2000ms，曲目剩余仍更长
      expect(timer.transitionGuarded, isTrue);
      timer.setFinishCurrentTrack(false);
      expect(timer.transitionGuarded, isFalse);
    });
  });

  group('dispose', () {
    test('dispose 后 advanceMs 不回调、不抛', () {
      final _Probe probe = _Probe();
      final SleepTimerController timer = SleepTimerController(now: _frozen);
      probe.attach(timer);
      timer.startMinutes(1);
      timer.dispose();
      expect(() => timer.advanceMs(60000), returnsNormally);
      expect(probe.pauses, 0);
      // dispose 只停 ticker 与监听，不重置已置位的状态；此后的入口全是空操作。
      expect(() => timer.startMinutes(1), returnsNormally);
      expect(timer.mode, SleepTimerMode.countdown);
      expect(timer.remainingSeconds, 60);
      expect(() => timer.cancel(), returnsNormally);
      expect(() => timer.dispose(), returnsNormally);
    });
  });
}
