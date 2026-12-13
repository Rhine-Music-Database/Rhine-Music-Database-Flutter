// [file] sleep_timer_controller.dart - 区块索引: [timer] [mode] [guard] [listeners]
//
// 定时停止播放：固定分钟倒计时，可选「到点后播完当前歌曲再停止」。
// 纯 Dart（不依赖 Flutter）：Qt 侧见 Qt/src/SleepTimerController.cpp，语义逐条对齐：
//   - 倒计时按毫秒推进，[remainingSeconds] 向上取整；非倒计时返回 -1。
//   - 到点且勾选「播完当前歌曲」、当前确有在播曲目 → 进 [SleepTimerMode.afterTrack]，
//     等 [observePlayback] 报告的曲目切换序号变化（一曲结束）再暂停。
//   - 最后 15 秒且当前曲目剩余时长大于剩余倒计时 → [transitionGuarded] 为真
//     （Qt 用它抑制播放核心的自动过渡；Flutter 没有对应端口，只暴露状态）。
import 'dart:async';

/// Qt SleepTimerController::Mode。
enum SleepTimerMode { off, countdown, afterTrack }

class SleepTimerController {
  SleepTimerController({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Qt MinMinutes / MaxMinutes / TransitionGuardMs。
  static const int minMinutes = 1;
  static const int maxMinutes = 999;
  static const int transitionGuardMs = 15 * 1000;

  static const String firedMessage = '定时已到，播放已暂停';
  static const String waitingMessage = '定时已到，等待当前歌曲播完后停止';

  final DateTime Function() _now;
  final List<void Function()> _listeners = <void Function()>[];

  SleepTimerMode _mode = SleepTimerMode.off;
  bool _finishCurrentTrack = false;
  int _remainingMs = 0;
  int _lastNotifiedSecond = -1;
  String _statusMessage = '';

  bool _trackActive = false;
  bool _trackPlaying = false;
  int _trackRemainingMs = -1;
  int _trackSerial = 0;
  int _anchorSerial = 0;

  Timer? _ticker;
  DateTime? _lastTickAt;
  bool _disposed = false;

  /// 到点后请求暂停播放（BasicController 接到 `pause()`）。
  void Function()? onPauseRequest;

  SleepTimerMode get mode => _mode;

  bool get active => _mode != SleepTimerMode.off;

  bool get waitingForTrackEnd => _mode == SleepTimerMode.afterTrack;

  bool get finishCurrentTrack => _finishCurrentTrack;

  String get statusMessage => _statusMessage;

  /// 倒计时读秒（毫秒向上取整）；非倒计时为 -1。
  int get remainingSeconds {
    if (_mode != SleepTimerMode.countdown) {
      return -1;
    }
    return _remainingMs > 0 ? (_remainingMs + 999) ~/ 1000 : 0;
  }

  /// 播放条上的倒计时徽标；非倒计时为空串。
  String badgeText() {
    if (_mode != SleepTimerMode.countdown) {
      return '';
    }
    return formatCountdown(remainingSeconds);
  }

  /// Qt 最后 15 秒的过渡闸门：勾了「播完当前歌曲」、在播、且曲目剩余时长
  /// 大于剩余倒计时时为真。
  bool get transitionGuarded =>
      _mode == SleepTimerMode.countdown &&
      _finishCurrentTrack &&
      _trackActive &&
      _trackPlaying &&
      _remainingMs > 0 &&
      _remainingMs <= transitionGuardMs &&
      _trackRemainingMs > _remainingMs;

  static String formatCountdown(int totalSeconds) {
    final int clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final String minutes = (clamped ~/ 60).toString().padLeft(2, '0');
    final String seconds = (clamped % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void _emit() {
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
  }

  void setFinishCurrentTrack(bool enabled) {
    if (_disposed || _finishCurrentTrack == enabled) {
      return;
    }
    _finishCurrentTrack = enabled;
    _emit();
  }

  void clearStatusMessage() {
    if (_disposed || _statusMessage.isEmpty) {
      return;
    }
    _statusMessage = '';
    _emit();
  }

  void startMinutes(int minutes) {
    if (_disposed) {
      return;
    }
    final int clamped = minutes < minMinutes
        ? minMinutes
        : (minutes > maxMinutes ? maxMinutes : minutes);
    _mode = SleepTimerMode.countdown;
    _remainingMs = clamped * 60 * 1000;
    _lastNotifiedSecond = remainingSeconds;
    _statusMessage = '';
    _syncTicker();
    _emit();
  }

  void cancel() {
    if (_disposed || _mode == SleepTimerMode.off) {
      return;
    }
    _mode = SleepTimerMode.off;
    _remainingMs = 0;
    _lastNotifiedSecond = -1;
    _statusMessage = '';
    _syncTicker();
    _emit();
  }

  /// 推进倒计时（毫秒）；真实 ticker 与测试共用。0 与负数忽略。
  void advanceMs(int elapsedMs) {
    if (_disposed || elapsedMs <= 0 || _mode != SleepTimerMode.countdown) {
      return;
    }
    _remainingMs = _remainingMs - elapsedMs < 0 ? 0 : _remainingMs - elapsedMs;
    if (_remainingMs == 0) {
      if (_finishCurrentTrack && _trackActive && _trackPlaying) {
        _mode = SleepTimerMode.afterTrack;
        _anchorSerial = _trackSerial;
        _lastNotifiedSecond = -1;
        _statusMessage = waitingMessage;
        _syncTicker();
        _emit();
        return;
      }
      _triggerStop(requestPause: true);
      return;
    }
    final int currentSecond = remainingSeconds;
    if (currentSecond != _lastNotifiedSecond) {
      _lastNotifiedSecond = currentSecond;
      _emit();
    }
  }

  /// 曲目播放状态、进度、切换序号变化时调用：有曲目、是否在播、曲目切换序号、
  /// 当前曲目剩余时长（毫秒，未知传 -1）。
  void observePlayback({
    required bool hasTrack,
    required bool playing,
    required int trackSerial,
    required int remainingTrackMs,
  }) {
    if (_disposed) {
      return;
    }
    _trackActive = hasTrack;
    _trackPlaying = playing;
    _trackRemainingMs = hasTrack && remainingTrackMs >= 0 ? remainingTrackMs : -1;
    _trackSerial = trackSerial;
    if (_mode == SleepTimerMode.afterTrack) {
      if (trackSerial != _anchorSerial) {
        _anchorSerial = trackSerial;
        // 一曲结束：曲目已被播放核心切到下一首，这里补上暂停。
        _triggerStop(requestPause: true);
      }
      return;
    }
    _anchorSerial = trackSerial;
  }

  /// 停掉真实 ticker；之后 [advanceMs] 与其它入口都变成空操作。
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _stopTicker();
    _listeners.clear();
  }

  void _triggerStop({required bool requestPause}) {
    _mode = SleepTimerMode.off;
    _remainingMs = 0;
    _lastNotifiedSecond = -1;
    _statusMessage = firedMessage;
    _syncTicker();
    if (requestPause) {
      onPauseRequest?.call();
    }
    _emit();
  }

  void _syncTicker() {
    if (_mode == SleepTimerMode.countdown) {
      if (_ticker != null) {
        return;
      }
      _lastTickAt = _now();
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        final DateTime at = _now();
        final DateTime? last = _lastTickAt;
        _lastTickAt = at;
        if (last == null) {
          return;
        }
        advanceMs(at.difference(last).inMilliseconds);
      });
      return;
    }
    _stopTicker();
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _lastTickAt = null;
  }
}
