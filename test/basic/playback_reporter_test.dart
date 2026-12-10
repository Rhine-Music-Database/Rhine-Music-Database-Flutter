import 'package:flutter_test/flutter_test.dart';

import 'package:rhine_music_database/basic/playback_reporter.dart';
import 'package:rhine_music_database/basic/platform_playback.dart';
import 'package:rhine_music_database/provider/provider_gateway.dart';

import '../domain/provider_gateway_stub.dart';

class _Gateway with ProviderGatewayStub implements ProviderGateway {
  final List<Map<String, Object?>> reports = <Map<String, Object?>>[];

  @override
  String get providerId => 'netease';

  @override
  bool operation(String key, {bool fallback = false}) =>
      key == 'playbackReport';

  @override
  Future<Map<String, Object?>> playbackReport(
    Map<String, Object?> payload,
  ) async {
    reports.add(payload);
    return <String, Object?>{'reported': true, 'sessionId': 'S1'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  BasicAudioState state(bool playing, {double position = 0}) => BasicAudioState(
    playing: playing,
    positionMs: position,
    durationMs: 200000,
  );

  test(
    'reports real Lite playback lifecycle and excludes pause time',
    () async {
      final _Gateway gateway = _Gateway();
      final BasicPlaybackReporter reporter = BasicPlaybackReporter();
      reporter.attach(gateway, 'netease');
    expect(gateway.operation('playbackReport'), isTrue);
    expect(reporter.canReport, isTrue);
      final Map<String, Object?> track = <String, Object?>{
        'id': '518066366',
        'title': 'test',
        'duration': 200000,
      };

      reporter.tick(
        track: track,
        audio: state(true),
        nowSeconds: 0,
        mode: 'all',
      );
      reporter.tick(
        track: track,
        audio: state(true, position: 3000),
      nowSeconds: 2,
        mode: 'all',
      );
    reporter.tick(
      track: track,
      audio: state(true, position: 3000),
      nowSeconds: 3,
      mode: 'all',
    );
    expect(reporter.playedMs, 3000);
      await Future<void>.delayed(Duration.zero);
      expect(
        gateway.reports.map((Map<String, Object?> value) => value['event']),
        <Object?>['start'],
      );

      reporter.tick(
        track: track,
        audio: state(false, position: 3000),
        nowSeconds: 30,
        mode: 'all',
      );
      reporter.tick(
        track: track,
        audio: state(false, position: 3000),
        nowSeconds: 60,
        mode: 'all',
      );
    expect(gateway.reports.length, 2);

      reporter.finish(reason: 'stopped');
      await Future<void>.delayed(Duration.zero);
      expect(
        gateway.reports.map((Map<String, Object?> value) => value['event']),
      <Object?>['start', 'state', 'finish'],
      );
      expect(gateway.reports.last['playedSeconds'], 3);
      expect(
        (gateway.reports.last['track']! as Map<String, Object?>)['provider'],
        'netease',
      );
    },
  );
}
