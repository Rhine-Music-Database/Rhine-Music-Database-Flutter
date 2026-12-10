// [file] media_kit.dart - 区块索引: [media-kit-capabilities] [media-kit-port]
/// media-kit 的 Dart 兼容面。
///
/// Kotlin 侧唯一的直接依赖边界是
/// android/app/src/main/kotlin/rhine/music/database/porting/MediaKitBridge.kt。
/// 本文件只翻译 media-kit 的能力快照，不拥有播放器、媒体会话或通知状态。
library;

import 'package:flutter/services.dart';

/// Kotlin 侧 MediaKitChannel.METHOD_CHANNEL 的逐字对应。
const String mediaKitChannelName = 'rhine.music.database/media_kit';

// [media-kit-capabilities] MediaKitCapabilities
/// 可安全跨平台消费的 media-kit 能力快照。
///
/// OEM 和 Hidden API 探测失败时对应字段返回 false/null；未安装或平台缺失时
/// [available] 为 false，不把平台差异冒泡成页面回调错误。
class MediaKitCapabilities {
  const MediaKitCapabilities({
    this.available = false,
    this.serviceLauncher = '',
    this.notificationLifecycle = '',
    this.wakeLock = false,
    this.miPlaySupported = false,
    this.sampleRateHzMin,
    this.sampleRateHzMax,
  });

  static const MediaKitCapabilities unavailable = MediaKitCapabilities();

  final bool available;
  final String serviceLauncher;
  final String notificationLifecycle;
  final bool wakeLock;
  final bool miPlaySupported;
  final int? sampleRateHzMin;
  final int? sampleRateHzMax;

  /// 容错解析通道回包；缺字段按“未知/不支持”处理，非正采样率按 null 处理。
  static MediaKitCapabilities? tryParse(Object? value) {
    if (value is! Map) {
      return null;
    }
    return MediaKitCapabilities(
      available: value['available'] == true,
      serviceLauncher: _string(value['serviceLauncher']),
      notificationLifecycle: _string(value['notificationLifecycle']),
      wakeLock: value['wakeLock'] == true,
      miPlaySupported: value['miPlaySupported'] == true,
      sampleRateHzMin: _positiveInt(value['sampleRateHzMin']),
      sampleRateHzMax: _positiveInt(value['sampleRateHzMax']),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'available': available,
      'serviceLauncher': serviceLauncher,
      'notificationLifecycle': notificationLifecycle,
      'wakeLock': wakeLock,
      'miPlaySupported': miPlaySupported,
      'sampleRateHzMin': sampleRateHzMin,
      'sampleRateHzMax': sampleRateHzMax,
    };
  }

  static String _string(Object? value) => value is String ? value : '';

  static int? _positiveInt(Object? value) {
    if (value is! num || !value.isFinite) {
      return null;
    }
    final int parsed = value.toInt();
    return parsed > 0 ? parsed : null;
  }

  @override
  bool operator ==(Object other) {
    return other is MediaKitCapabilities &&
        other.available == available &&
        other.serviceLauncher == serviceLauncher &&
        other.notificationLifecycle == notificationLifecycle &&
        other.wakeLock == wakeLock &&
        other.miPlaySupported == miPlaySupported &&
        other.sampleRateHzMin == sampleRateHzMin &&
        other.sampleRateHzMax == sampleRateHzMax;
  }

  @override
  int get hashCode {
    return Object.hash(
      available,
      serviceLauncher,
      notificationLifecycle,
      wakeLock,
      miPlaySupported,
      sampleRateHzMin,
      sampleRateHzMax,
    );
  }
}

// [media-kit-port] MediaKitPort
/// 给 UI/诊断层使用的只读端口。
abstract interface class MediaKitPort {
  Future<MediaKitCapabilities> capabilities();

  Future<void> dispose();
}

/// MethodChannel 默认实现。
class MethodChannelMediaKit implements MediaKitPort {
  MethodChannelMediaKit({MethodChannel? methodChannel})
      : _methodChannel =
            methodChannel ?? const MethodChannel(mediaKitChannelName);

  final MethodChannel _methodChannel;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  @override
  Future<MediaKitCapabilities> capabilities() async {
    if (_disposed) {
      return MediaKitCapabilities.unavailable;
    }
    try {
      final Object? reply =
          await _methodChannel.invokeMethod<Object?>('capabilities');
      return MediaKitCapabilities.tryParse(reply) ??
          MediaKitCapabilities.unavailable;
    } on MissingPluginException {
      return MediaKitCapabilities.unavailable;
    } on PlatformException {
      return MediaKitCapabilities.unavailable;
    } catch (_) {
      return MediaKitCapabilities.unavailable;
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
  }
}
