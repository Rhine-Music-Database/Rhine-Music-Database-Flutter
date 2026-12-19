import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_dsp.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_models.dart';
import 'package:rhine_music_database/lite/audio/lite_audio_ports.dart';

class _RecordingUac2Port implements LiteUac2Port {
  List<LiteUac2Device> values = const <LiteUac2Device>[];
  String? routeId;
  Object? settingsSent;

  @override
  Future<List<LiteUac2Device>> devices() async => values;

  @override
  Future<bool> requestPermission(String deviceId) async => true;

  @override
  Future<LiteUac2Status> route(
    String deviceId,
    LiteUac2Settings settings,
  ) async {
    routeId = deviceId;
    settingsSent = settings;
    return LiteUac2Status(
      deviceId: deviceId,
      connected: true,
      active: true,
      state: LiteUac2State.streaming,
    );
  }

  @override
  Future<LiteUac2Status> clearRoute() async => LiteUac2Status.disconnected;

  @override
  Future<bool> updateSettings(LiteUac2Settings settings) async {
    settingsSent = settings;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('payload', () {
    test('audio payload includes anti-clipping limiter', () {
      final LiteAudioPayload payload = buildLiteAudioPayload(
        const LiteAudioConfig(extendedVolume: 1.5, antlClip: true),
        audioSessionId: 1,
      );
      expect(payload.toJson()['extendedVolumeMb'], 352);
      expect(payload.limiter['enabled'], isTrue);
    });

    test('device payloads parse cleanly', () {
      final LiteUac2Device device = LiteUac2Device.fromMap(
        MethodChannelLiteUac2.deviceFromMap(<String, Object?>{'id': 'usb'}),
      );
      expect(device.id, 'usb');
      expect(device.sampleRates, isEmpty);
    });
  });

  group('MethodChannel ports', () {
    const MethodChannel channel = MethodChannel(liteAudioChannelName);

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('missing platform returns safe values', () async {
      final MethodChannelLiteAudio audio = MethodChannelLiteAudio();
      final MethodChannelLiteUac2 uac2 = MethodChannelLiteUac2();
      expect(await audio.audioSessionId(), isNull);
      expect(
        (await audio.configureEngine(LiteAudioEngine.lowLatency)).error,
        isNotEmpty,
      );
      expect(await uac2.devices(), isEmpty);
      expect(
        (await uac2.route('', const LiteUac2Settings())).connected,
        isFalse,
      );
      expect(await audio.pickIrFile(), isNull);
    });

    test('parses a picked IR file from the shared lite audio channel', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'pickIrFile') {
          return <String, Object?>{
            'path': '/home/rhine/ir/studio.wav',
            'name': 'studio.wav',
          };
        }
        return null;
      });
      final MethodChannelLiteAudio audio = MethodChannelLiteAudio(
        channel: channel,
      );

      final LiteIrFileSelection? picked = await audio.pickIrFile();
      expect(picked?.path, '/home/rhine/ir/studio.wav');
      expect(picked?.name, 'studio.wav');
    });

    test('handles empty IR paths and defaults a missing display name', () async {
      Object? response;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'pickIrFile') {
          return response;
        }
        return null;
      });
      final MethodChannelLiteAudio audio = MethodChannelLiteAudio(
        channel: channel,
      );

      response = <String, Object?>{'path': ''};
      expect(await audio.pickIrFile(), isNull);

      response = <String, Object?>{'path': '/music/room.flac'};
      final LiteIrFileSelection? picked = await audio.pickIrFile();
      expect(picked?.path, '/music/room.flac');
      expect(picked?.name, '/music/room.flac');
    });

    test('parses engine, DSP and UAC2 responses', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        switch (call.method) {
          case 'audioSessionId':
            return 12;
          case 'configureEngine':
            final Map<Object?, Object?> args =
                call.arguments as Map<Object?, Object?>;
            return <String, Object?>{
              'engine': args['engine'],
              'active': true,
              'deviceId': args['deviceId'] ?? '',
              'sessionId': 12,
            };
          case 'apply':
            return <String, Object?>{
              'sessionId': 12,
              'applied': <String>['图形均衡器', '限制器'],
              'skipped': <String>[],
            };
          case 'uac2Devices':
            return <Map<String, Object?>>[
              <String, Object?>{
                'id': 'dac',
                'productName': 'Rhine DAC',
                'sampleRates': <int>[48000, 96000],
                'bitDepths': <int>[16, 24],
                'channels': 2,
                'formats': <Map<String, Object?>>[
                  <String, Object?>{
                    'sampleRate': 96000,
                    'bitDepth': 24,
                    'channels': 2,
                  },
                ],
              },
            ];
          case 'uac2Route':
            return <String, Object?>{
              'deviceId': 'dac',
              'active': true,
              'connected': true,
              'state': 'streaming',
              'routeLabel': '系统首选 USB 路由',
              'directUsbRegistered': false,
            };
          case 'uac2Status':
            return <String, Object?>{
              'deviceId': 'dac',
              'active': true,
              'connected': true,
              'state': 'streaming',
              'currentFormat': <String, Object?>{
                'sampleRate': 96000,
                'bitDepth': 24,
                'channels': 2,
              },
            };
        }
        return null;
      });
      final MethodChannelLiteAudio audio = MethodChannelLiteAudio(
        channel: channel,
      );
      final MethodChannelLiteUac2 uac2 = MethodChannelLiteUac2(
        channel: channel,
      );
      final LiteEngineStatus engine = await audio.configureEngine(
        LiteAudioEngine.usbDac,
        deviceId: 'dac',
      );
      expect(engine.active, isTrue);
      expect(engine.engine, LiteAudioEngine.usbDac);
      expect(engine.sessionId, 12);
      final LiteDspStatus dsp = await audio.apply(
        buildLiteAudioPayload(
          const LiteAudioConfig(antlClip: true),
          audioSessionId: 12,
        ),
      );
      expect(dsp.sessionId, 12);
      expect(dsp.applied, contains('限制器'));
      final List<LiteUac2Device> devices = await uac2.devices();
      expect(devices.single.formats.single.label, contains('96 kHz'));
      final LiteUac2Status route = await uac2.route(
        'dac',
        const LiteUac2Settings(),
      );
      expect(route.state, LiteUac2State.streaming);
      expect(route.directUsbRegistered, isFalse);
      final LiteUac2Status status = await uac2.status();
      expect(status.currentFormat?.sampleRate, 96000);
      expect(status.currentFormat?.bitDepth, 24);
    });

    test('uac2 settings are sent verbatim to native', () async {
      Object? sent;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'uac2Settings') sent = call.arguments;
        return null;
      });
      const LiteUac2Settings settings = LiteUac2Settings(
        formatPreference: LiteUac2FormatPreference.custom,
        customSampleRate: 96000,
        bitPerfect: true,
        dsdOutputMode: LiteDsdOutputMode.forceDop,
      );
      await MethodChannelLiteUac2(channel: channel).updateSettings(settings);
      expect(sent, settings.toJson());
    });

    test('recording UAC2 port receives selected settings', () async {
      final _RecordingUac2Port uac2 = _RecordingUac2Port();
      const LiteUac2Settings settings = LiteUac2Settings(bitPerfect: true);
      final LiteUac2Status status = await uac2.route('dac', settings);
      expect(uac2.routeId, 'dac');
      expect(uac2.settingsSent, settings);
      expect(status.active, isTrue);
    });

    test('UAC2 control methods use the direct route channel', () async {
      final List<String> calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        return switch (call.method) {
          'uac2GetVolume' => 0.42,
          'uac2GetMuted' => false,
          'uac2Status' => <String, Object?>{
            'deviceId': 'dac',
            'active': true,
            'connected': true,
            'state': 'streaming',
            'currentFormat': <String, Object?>{
              'sampleRate': 96000,
              'bitDepth': 24,
              'channels': 2,
            },
          },
          _ => true,
        };
      });
      final MethodChannelLiteUac2 uac2 = MethodChannelLiteUac2(channel: channel);
      expect(await uac2.setVolume(.42, hardwareOnly: true), isTrue);
      expect(await uac2.volume(hardwareOnly: true), .42);
      expect(await uac2.setMuted(true, hardwareOnly: true), isTrue);
      expect(await uac2.muted(hardwareOnly: true), isFalse);
      expect(await uac2.setPlaybackActive(true), isTrue);
      expect(await uac2.setExclusiveMode(true), isTrue);
      expect(
        (await uac2.status()).currentFormat?.sampleRate,
        96000,
      );
      expect(calls, containsAll(<String>[
        'uac2SetVolume',
        'uac2GetVolume',
        'uac2SetMuted',
        'uac2GetMuted',
        'uac2SetPlaybackActive',
        'uac2SetExclusiveMode',
        'uac2Status',
      ]));
    });

    testWidgets('UAC2 hot-plug events publish fresh devices', (
      WidgetTester tester,
    ) async {
      final MethodChannelLiteUac2 uac2 = MethodChannelLiteUac2(
        channel: channel,
      );
      List<LiteUac2Device>? observed;
      uac2.setDeviceChangeHandler((List<LiteUac2Device> devices) {
        observed = devices;
      });
      final ByteData payload = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('uac2Changed', <String, Object?>{
          'reason': 'attached',
          'devices': <Map<String, Object?>>[
            <String, Object?>{
              'id': 'dac-2',
              'productName': 'Portable DAC',
              'sampleRates': <int>[48000, 192000],
              'bitDepths': <int>[24, 32],
              'channels': 2,
            },
          ],
        }),
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        liteAudioChannelName,
        payload,
        (_) {},
      );
      expect(observed?.single.id, 'dac-2');
      expect(observed?.single.sampleRates, contains(192000));
      uac2.setDeviceChangeHandler(null);
    });
  });
}
