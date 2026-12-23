import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/platform/lyricon.dart';

Map<String, Object?> timeline(
  String timing,
  List<Object?> lines, {
  int offset = 0,
}) => {'version': 1, 'timing': timing, 'lines': lines, 'offsetMs': offset};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('combines offsets and keeps native position on the playback clock', () {
    final document = timeline('line', [
      {'startMs': 3200, 'text': '第二句', 'translation': 'second'},
      {'startMs': 200, 'text': '第一句'},
    ], offset: 150);
    expect(lyriconLines(document, durationMs: 6000, offsetMs: 350), [
      {'beginMs': 0, 'endMs': 2700, 'text': '第一句'},
      {'beginMs': 2700, 'endMs': 6000, 'text': '第二句', 'translation': 'second'},
    ]);
  });

  test('preserves actual word spans and skips invalid timestamps', () {
    final document = timeline('word', [
      {
        'startMs': 1000,
        'endMs': 2400,
        'text': 'alpha beta',
        'words': [
          {'startMs': 1000, 'endMs': 1500, 'text': 'alpha '},
          {'startMs': 1700, 'text': 'beta'},
          {'startMs': double.nan, 'text': 'invalid'},
        ],
      },
      {'startMs': 3200, 'text': 'next'},
    ]);
    final converted = lyriconLines(document, durationMs: 0, offsetMs: -300);
    expect(converted.first, {
      'beginMs': 1300,
      'endMs': 2700,
      'text': 'alpha beta',
      'words': [
        {'beginMs': 1300, 'endMs': 1800, 'text': 'alpha '},
        {'beginMs': 2000, 'endMs': 2700, 'text': 'beta'},
      ],
    });
    expect(converted.last, {'beginMs': 3500, 'endMs': 7500, 'text': 'next'});
  });

  test('does not assign timestamps to untimed lyrics', () {
    final document = timeline('none', [
      {'startMs': 0, 'text': 'untimed'},
    ]);
    expect(lyriconLines(document, durationMs: 8000, offsetMs: 0), isEmpty);
  });

  test('channel is opt-in and sends timeline only on changes', () async {
    const channel = MethodChannel('rhine.music.database/lyricon');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final publisher = LyriconPublisher(const MethodChannelLyricon());
    const track = (id: 'siren:a', title: 'A', artist: 'Artist');
    final document = timeline('line', [
      {'startMs': 200, 'text': 'line'},
    ]);
    publisher.sync(track: track, document: document);
    expect(calls, isEmpty);
    publisher.setEnabled(true);
    publisher.sync(track: null);
    publisher.sync(track: track, playing: true, positionMs: 345);
    publisher.sync(
      track: track,
      document: document,
      playing: true,
      positionMs: 345,
    );
    publisher.sync(
      track: track,
      document: document,
      playing: true,
      positionMs: 961,
    );
    publisher.sync(
      track: track,
      document: document,
      playing: true,
      positionMs: 961,
    );
    publisher.sync(track: track, document: document, positionMs: 961);
    publisher.sync(track: null);
    publisher.sync(track: null);
    publisher.setEnabled(false);
    publisher.sync(track: track);
    await Future<void>.delayed(Duration.zero);
    expect(calls.map((call) => call.method), [
      'setEnabled',
      'setSong',
      'setPlayback',
      'setSong',
      'setPlayback',
      'setPlayback',
      'setPlayback',
      'setSong',
      'setEnabled',
    ]);
    expect(calls.first.arguments, true);
    expect(calls[2].arguments, {'playing': true, 'positionMs': 345});
    expect(calls[6].arguments, {'playing': false, 'positionMs': 961});
    expect(calls[7].arguments, isNull);
    expect(calls.last.arguments, false);
  });
}
