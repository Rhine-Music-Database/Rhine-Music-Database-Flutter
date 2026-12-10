// [file] lite_audio_ports.dart - 区块索引: [lite-ir-file-selection] [lite-uac2-port]
library;

import 'package:flutter/services.dart';

import 'lite_audio_dsp.dart';
import 'lite_audio_models.dart';

const String liteAudioChannelName = 'rhine.music.database/lite_audio';

// [lite-ir-file-selection] LiteIrFileSelection
class LiteIrFileSelection {
  const LiteIrFileSelection({required this.path, required this.name});

  final String path;
  final String name;
}

abstract interface class LiteAudioPort {
  Future<int?> audioSessionId();

  Future<LiteEngineStatus> configureEngine(
    LiteAudioEngine engine, {
    String? deviceId,
  });

  Future<LiteDspStatus> apply(LiteAudioPayload payload);

  Future<void> release();
}

abstract interface class LiteAudioOptionsPort {
  Future<void> applyOptions(LiteUac2Settings settings);
}

/// 播放引擎的实时流信息查询（当前音频链路真值，不是曲目元数据）。
///
/// 实现（Flick 引擎端口）直读运行中引擎的输出配置与解码器 codec 参数；
/// 引擎未初始化/未起播时返回 null，调用方据此回落空串。
abstract interface class LiteStreamInfoPort {
  /// 引擎当前输出采样率（Hz）；不可用时为 null。
  int? engineSampleRate();

  /// 引擎当前输出声道数；不可用时为 null。
  int? engineChannels();

  /// 当前源的位深（bit，解码器 codec 参数真值）；未知（如 MP3 不上报）为 null。
  int? engineBitDepth();

  /// 当前源的平均码率（bps，解码器上报）；未知为 null。
  int? engineBitrate();
}

class MethodChannelLiteAudio implements LiteAudioPort {
  MethodChannelLiteAudio({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(liteAudioChannelName);

  final MethodChannel _channel;

  @override
  Future<int?> audioSessionId() async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'audioSessionId',
      );
      return value is int && value > 0 ? value : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<LiteEngineStatus> configureEngine(
    LiteAudioEngine engine, {
    String? deviceId,
  }) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'configureEngine',
        <String, Object?>{
          'engine': engine.name,
          'deviceId': deviceId,
        },
      );
      return LiteEngineStatus.fromMap(value);
    } on MissingPluginException {
      return LiteEngineStatus(engine: engine, error: 'Lite 音频通道不可用');
    } on PlatformException catch (error) {
      return LiteEngineStatus(
        engine: engine,
        error: error.message ?? error.code,
      );
    }
  }

  @override
  Future<LiteDspStatus> apply(LiteAudioPayload payload) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'apply',
        payload.toJson(),
      );
      return LiteDspStatus.fromMap(value);
    } on MissingPluginException {
      return const LiteDspStatus(message: 'Lite 音频通道不可用');
    } on PlatformException {
      return const LiteDspStatus(message: 'Lite 音频效果应用失败');
    }
  }

  @override
  Future<void> release() async {
    try {
      await _channel.invokeMethod<void>('release');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  Future<LiteIrFileSelection?> pickIrFile() async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>('pickIrFile');
      if (value is! Map) return null;
      final String path = value['path'] is String ? value['path']! as String : '';
      if (path.isEmpty) return null;
      return LiteIrFileSelection(
        path: path,
        name: value['name'] is String ? value['name']! as String : path,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

// [lite-uac2-port] LiteUac2Port
abstract interface class LiteUac2Port {
  Future<List<LiteUac2Device>> devices();

  Future<bool> requestPermission(String deviceId);

  Future<LiteUac2Status> route(String deviceId, LiteUac2Settings settings);

  Future<LiteUac2Status> clearRoute();

  Future<void> updateSettings(LiteUac2Settings settings);
}

abstract interface class LiteUac2EventPort {
  void setDeviceChangeHandler(void Function(List<LiteUac2Device>)? handler);
}

abstract interface class LiteUac2ControlPort {
  Future<bool> setVolume(
    double volume, {
    bool hardwareOnly = false,
    bool sliderCurve = false,
  });

  Future<double?> volume({bool hardwareOnly = false});

  Future<bool> setMuted(bool muted, {bool hardwareOnly = false});

  Future<bool?> muted({bool hardwareOnly = false});

  Future<bool> setPlaybackActive(bool active);

  Future<bool> setExclusiveMode(bool enabled);
}

class MethodChannelLiteUac2
    implements LiteUac2Port, LiteUac2EventPort, LiteUac2ControlPort {
  MethodChannelLiteUac2({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(liteAudioChannelName) {
    _channel.setMethodCallHandler(_handlePlatformCall);
  }

  final MethodChannel _channel;
  void Function(List<LiteUac2Device>)? _deviceChangeHandler;

  Future<Object?> _handlePlatformCall(MethodCall call) async {
    if (call.method != 'uac2Changed') return null;
    final Object? arguments = call.arguments;
    final List<LiteUac2Device> devices = arguments is Map
        ? _devicesFrom(arguments['devices'])
        : const <LiteUac2Device>[];
    _deviceChangeHandler?.call(devices);
    return null;
  }

  static LiteUac2Device deviceFromMap(Object? value) =>
      LiteUac2Device.fromMap(value);

  @override
  Future<List<LiteUac2Device>> devices() async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>('uac2Devices');
      return _devicesFrom(value);
    } on MissingPluginException {
      return const <LiteUac2Device>[];
    } on PlatformException {
      return const <LiteUac2Device>[];
    }
  }

  @override
  Future<bool> requestPermission(String deviceId) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2Permission',
        <String, Object?>{'deviceId': deviceId},
      );
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2Route',
        <String, Object?>{'deviceId': deviceId, 'settings': settings.toJson()},
      );
      return LiteUac2Status.fromMap(value);
    } on MissingPluginException {
      return LiteUac2Status.disconnected;
    } on PlatformException catch (error) {
      return LiteUac2Status(error: error.message ?? error.code);
    }
  }

  @override
  Future<LiteUac2Status> clearRoute() async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2ClearRoute',
      );
      return LiteUac2Status.fromMap(value);
    } on MissingPluginException {
      return LiteUac2Status.disconnected;
    } on PlatformException catch (error) {
      return LiteUac2Status(error: error.message ?? error.code);
    }
  }

  @override
  Future<void> updateSettings(LiteUac2Settings settings) async {
    try {
      await _channel.invokeMethod<void>('uac2Settings', settings.toJson());
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  @override
  void setDeviceChangeHandler(
    void Function(List<LiteUac2Device>)? handler,
  ) {
    _deviceChangeHandler = handler;
  }

  @override
  Future<bool> setVolume(
    double volume, {
    bool hardwareOnly = false,
    bool sliderCurve = false,
  }) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2SetVolume',
        <String, Object?>{
          'volume': volume.clamp(0, 1),
          'hardwareOnly': hardwareOnly,
          'sliderCurve': sliderCurve,
        },
      );
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<double?> volume({bool hardwareOnly = false}) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2GetVolume',
        <String, Object?>{'hardwareOnly': hardwareOnly},
      );
      return value is num ? value.toDouble() : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> setMuted(bool muted, {bool hardwareOnly = false}) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2SetMuted',
        <String, Object?>{'muted': muted, 'hardwareOnly': hardwareOnly},
      );
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool?> muted({bool hardwareOnly = false}) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2GetMuted',
        <String, Object?>{'hardwareOnly': hardwareOnly},
      );
      return value is bool ? value : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> setPlaybackActive(bool active) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2SetPlaybackActive',
        <String, Object?>{'active': active},
      );
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> setExclusiveMode(bool enabled) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>(
        'uac2SetExclusiveMode',
        <String, Object?>{'enabled': enabled},
      );
      return value == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static List<LiteUac2Device> _devicesFrom(Object? value) {
    if (value is! List) return const <LiteUac2Device>[];
    return <LiteUac2Device>[
      for (final Object? item in value)
        if (item is Map) deviceFromMap(item),
    ];
  }
}
