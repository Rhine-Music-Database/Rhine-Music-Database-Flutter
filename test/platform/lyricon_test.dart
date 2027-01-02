import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/platform/lyricon.dart';
import 'package:rhine_music_database/platform/media_session.dart';

Map<String, Object?> timeline(
  String timing,
  List<Object?> lines, {
  int offset = 0,
}) => {'version': 1, 'timing': timing, 'lines': lines, 'offsetMs': offset};

const _track = (id: 'siren:a', title: 'A', artist: 'Artist');
const _next = (id: 'siren:b', title: 'B', artist: 'Artist');

const channel = mediaSessionMethodChannel;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late LyriconPublisher publisher;
  late Future<void> Function(MethodCall call)? respond;

  setUp(() {
    calls = [];
    respond = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      await respond?.call(call);
      return true;
    });
    publisher = LyriconPublisher(const MethodChannelLyricon());
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  List<String> methods() => calls.map((call) => call.method).toList();
  Map songAt(int index) => calls[index].arguments as Map;

  testWidgets('Lyricon probe has no side effects and fails closed', (
    tester,
  ) async {
    expect(await publisher.refreshEnvironment(), isTrue);
    expect(methods(), ['lyricon.refreshEnvironment']);
    for (final reply in <Object?>[null, false, 1, 'true']) {
      messenger.setMockMethodCallHandler(channel, (_) async => reply);
      expect(await publisher.refreshEnvironment(), isFalse);
    }
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'unavailable');
    });
    expect(await publisher.refreshEnvironment(), isFalse);
    final blocked = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (_) => blocked.future);
    final result = publisher.refreshEnvironment();
    await tester.pump(const Duration(seconds: 4));
    expect(await result, isFalse);
    blocked.complete(true);
    await tester.pump();
  });

  testWidgets('media controls and lyric updates share one method channel', (
    tester,
  ) async {
    final media = MethodChannelMediaSession();
    await media.update(
      const MediaSessionState(playing: true, positionMs: 20, durationMs: 2000),
    );
    publisher.setEnabled(true);
    publisher.sync(track: _track, playing: true, positionMs: 20);
    await tester.pump();
    await media.stop();
    await media.dispose();
    expect(methods(), [
      'update',
      'lyricon.setEnabled',
      'lyricon.setSong',
      'lyricon.setPlayback',
      'stop',
    ]);
    expect(songAt(0), isNot(contains('document')));
    expect(songAt(2), isNot(contains('coverPath')));
  });

  testWidgets(
    'literal lyrics survive the codec; null and non-text rows never become strings',
    (tester) async {
      const texts = [
        'LR',
        '[00:01.50]literal LRC',
        'plain ASCII 123 !@#',
        r'{"text":"x\ny","lines":[null],"playing":true}',
        'a\rb\nc\r\nd',
        '🎤👩🏽‍🚀🇨🇳e\u0301',
        'one\ntwo',
        'null',
      ];
      final doc = timeline('line', [
        null,
        {'startMs': 2, 'text': null},
        {
          'startMs': 3,
          'text': {'text': 'nested'},
        },
        {
          'startMs': 4,
          'text': [0xFF, 0xFE, 0, 0],
        },
        {'startMs': double.infinity, 'text': 'ignored'},
        for (var i = 0; i < texts.length; ++i)
          {'startMs': i * 2000, 'text': texts[i], 'translation': texts[i]},
      ]);
      publisher.setEnabled(true);
      publisher.sync(track: _track, document: doc);
      await tester.pump();
      final rows = jsonDecode(songAt(1)['document'] as String)['lines'] as List;
      // Dart forwards canonical rows intact (without duplicating Kotlin's field filters)
      // while sanitizing non-JSON doubles like Infinity so jsonEncode never throws.
      final literalRows = rows
          .whereType<Map>()
          .where((r) => r['text'] is String && texts.contains(r['text']))
          .toList();
      expect(literalRows.map((r) => r['text']), texts);
      expect(literalRows.map((r) => r['translation']), texts);
      expect(calls, hasLength(3));
    },
  );

  testWidgets(
    'metadata around 512 passes through for Kotlin grapheme truncation while anti-OOM ceiling avoids splitting surrogates',
    (tester) async {
      final near512 = '${'a' * 511}e\u0301';
      final huge = '${'a' * 2047}🎵z';
      publisher.setEnabled(true);
      publisher.sync(
        track: (id: near512, title: huge, artist: huge),
        document: {'version': 1, 'timing': 'line', 'lines': '{"a":1}'},
        durationMs: double.nan,
        positionMs: double.infinity,
      );
      await tester.pump();
      expect(songAt(1)['id'], near512);
      expect(songAt(1)['title'], 'a' * 2047);
      expect(songAt(1)['artist'], 'a' * 2047);
      expect(songAt(1)['document'], isNull);
      expect(songAt(1)['durationMs'], 0);
      expect(songAt(2)['positionMs'], 0);
    },
  );

  for (final receipt in <Object?>[
    false,
    null,
    1,
    'true',
    {'accepted': true},
  ]) {
    testWidgets('invalid song receipt ($receipt) cannot advance the clock', (
      tester,
    ) async {
      var bad = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (bad && call.method == 'lyricon.setSong') return receipt;
        return true;
      });
      publisher.setEnabled(true);
      publisher.sync(track: _track);
      await tester.pump();
      expect(methods(), ['lyricon.setEnabled', 'lyricon.setSong']);
      bad = false;
      publisher.sync(track: _track, positionMs: 99);
      await tester.pump(const Duration(seconds: 1));
      expect(methods().skip(2), [
        'lyricon.setEnabled',
        'lyricon.setSong',
        'lyricon.setPlayback',
      ]);
      expect(songAt(4)['positionMs'], 99);
    });
  }

  testWidgets(
    'a newer line of the same song replaces a blocked update, not a FIFO',
    (tester) async {
      final gate = Completer<void>();
      respond = (call) async {
        if (call.method == 'lyricon.setSong') await gate.future;
      };
      publisher.setEnabled(true);
      for (var i = 0; i < 300; ++i) {
        publisher.sync(
          track: _track,
          document: timeline('line', [
            {'startMs': i, 'text': 'line $i'},
          ]),
          positionMs: i.toDouble(),
        );
        if (i == 0) await tester.pump();
      }
      expect(calls, hasLength(2));
      gate.complete();
      await tester.pump();
      expect(methods(), [
        'lyricon.setEnabled',
        'lyricon.setSong',
        'lyricon.setSong',
        'lyricon.setPlayback',
      ]);
      expect(
        jsonDecode(songAt(2)['document'] as String)['lines'].single['text'],
        'line 299',
      );
      expect(songAt(3)['positionMs'], 299);
    },
  );

  testWidgets(
    'channel is opt-in; only document and offset changes resend the song',
    (tester) async {
      final document = timeline('line', [
        {'startMs': 3200, 'text': '第二句', 'translation': 'second'},
        {'startMs': 200, 'text': '第一句'},
      ], offset: 150);
      publisher.sync(track: _track, document: document);
      expect(calls, isEmpty);
      publisher.setEnabled(true);
      publisher.sync(
        track: _track,
        document: document,
        positionMs: 345,
        playing: true,
      );
      await tester.pump();
      for (final position in [345.0, 961.0, 961.0]) {
        publisher.sync(
          track: _track,
          document: document,
          positionMs: position,
          playing: true,
        );
        await tester.pump();
      }
      publisher.sync(
        track: _track,
        document: document,
        offsetMs: 350,
        positionMs: 961,
      );
      await tester.pump();
      // Dart forwards raw canonical document + explicit extra offsetMs so Kotlin
      // LyriconDocument performs offset projection in one place.
      final adjusted = jsonDecode(songAt(4)['document'] as String) as Map;
      expect(adjusted['offsetMs'], 150);
      expect(songAt(4)['offsetMs'], 350.0);
      expect(adjusted['lines'], document['lines']);
      expect(document['offsetMs'], 150);
      publisher.sync(track: null);
      await tester.pump();
      publisher.sync(track: null);
      publisher.setEnabled(false);
      publisher.sync(track: _track);
      await tester.pump();
      expect(methods(), [
        'lyricon.setEnabled',
        'lyricon.setSong',
        'lyricon.setPlayback',
        'lyricon.setPlayback',
        'lyricon.setSong',
        'lyricon.setPlayback',
        'lyricon.setSong',
        'lyricon.setEnabled',
      ]);
      expect(calls.first.arguments, true);
      expect(calls[2].arguments, {
        'playing': true,
        'positionMs': 345,
        'seq': 2,
      });
      expect(calls[5].arguments, {
        'playing': false,
        'positionMs': 961,
        'seq': 5,
      });
      expect(calls[6].arguments, {'clear': true, 'seq': 6});
      expect(calls.last.arguments, false);
    },
  );

  testWidgets(
    'sends complete v1 rows, drops unrelated fields and never sends partial JSON',
    (tester) async {
      final huge = 'x' * 600000;
      final document = timeline('word', [
        {
          'startMs': 0,
          'text': 'alpha beta',
          'raw': huge,
          'words': [
            {'startMs': 0, 'endMs': 500, 'text': 'alpha '},
            {'startMs': 500, 'text': 'beta'},
          ],
        },
        {
          'startMs': 1000,
          'text': 'line',
          'translation': huge,
          'words': List.filled(97, {}),
        },
        {
          'startMs': 1500,
          'text': 'intact',
          'words': [
            {'startMs': 1500, 'text': 'intact'},
            {'startMs': double.nan, 'text': 'invalid'},
          ],
        },
        for (var n = 2; n < 5000; n++) {'startMs': n * 1000, 'text': '词' * 512},
      ])..['plainText'] = huge;
      publisher.setEnabled(true);
      publisher.sync(track: _track, document: document, offsetMs: -300);
      await tester.pump();
      final json = songAt(1)['document'] as String;
      expect(json.length, lessThanOrEqualTo(512 * 1024));
      final data = jsonDecode(json) as Map;
      expect(data['offsetMs'], 0);
      expect(songAt(1)['offsetMs'], -300.0);
      expect(data.containsKey('plainText'), isFalse);
      final rows = data['lines'] as List;
      expect(rows.length, inInclusiveRange(384, 4999));
      expect(rows.first.containsKey('raw'), isFalse);
      expect(rows.first['words'], [
        {'startMs': 0, 'endMs': 500, 'text': 'alpha '},
        {'startMs': 500, 'text': 'beta'},
      ]);
      expect(rows[1]['text'], 'line');
      expect(rows[1].containsKey('translation'), isFalse);
      expect(rows[2]['text'], 'intact');
      expect(rows.last['text'], '词' * 512);
      publisher.sync(track: _track, document: timeline('none', []));
      await tester.pump();
      expect(songAt(3)['document'], isNull);
    },
  );

  testWidgets(
    'does not commit a failed song or let position updates bypass backoff',
    (tester) async {
      final warnings = <String>[];
      final previous = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) =>
          warnings.add(message ?? '');
      try {
        var attempts = 0;
        respond = (call) async {
          if (call.method == 'lyricon.setSong' && attempts++ == 0) {
            throw PlatformException(
              code: 'rejected',
              message: 'private lyrics',
            );
          }
        };
        publisher.setEnabled(true);
        publisher.sync(track: _track);
        await tester.pump();
        for (var i = 1; i <= 100; i++) {
          publisher.sync(track: _track, positionMs: i.toDouble());
        }
        await tester.pump(const Duration(milliseconds: 999));
        expect(methods(), ['lyricon.setEnabled', 'lyricon.setSong']);
        await tester.pump(const Duration(milliseconds: 1));
        expect(methods(), [
          'lyricon.setEnabled',
          'lyricon.setSong',
          'lyricon.setSong',
          'lyricon.setPlayback',
        ]);
        expect(songAt(2)['seq'], greaterThan(songAt(1)['seq'] as int));
        expect(
          Map.of(songAt(2))..remove('seq'),
          Map.of(songAt(1))..remove('seq'),
        );
        expect(calls.last.arguments, {
          'playing': false,
          'positionMs': 100,
          'seq': 3,
        });
        expect(warnings.single, contains('setSong'));
        expect(warnings.single, isNot(contains('private lyrics')));
      } finally {
        debugPrint = previous;
      }
    },
  );

  testWidgets('superseded in-flight receipts cannot publish stale playback', (
    tester,
  ) async {
    final pending = Completer<void>();
    respond = (call) async {
      if (call.method == 'lyricon.setSong') await pending.future;
    };
    publisher.setEnabled(true);
    publisher.sync(track: _track, positionMs: 500);
    await tester.pump();
    publisher.sync(track: _next, positionMs: 40);
    publisher.sync(track: _next, positionMs: 70);
    expect(methods(), ['lyricon.setEnabled', 'lyricon.setSong']);
    pending.complete();
    await tester.pump();
    expect(methods(), [
      'lyricon.setEnabled',
      'lyricon.setSong',
      'lyricon.setSong',
      'lyricon.setPlayback',
    ]);
    expect(songAt(2)['id'], _next.id);
    expect(calls.last.arguments, {
      'playing': false,
      'positionMs': 70,
      'seq': 3,
    });
  });

  testWidgets('late receipt after timeout cannot replace the active song', (
    tester,
  ) async {
    final pending = Completer<void>();
    respond = (call) async {
      if (call.method == 'lyricon.setSong' &&
          (call.arguments as Map)['id'] == _next.id) {
        await pending.future;
      }
    };
    publisher.setEnabled(true);
    publisher.sync(track: _track);
    await tester.pump();
    publisher.sync(track: _next);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    // The lost receipt might hide a successful update to B. Re-send A, even
    // though A was the last song that the host explicitly acknowledged.
    publisher.sync(track: _track, positionMs: 270);
    await tester.pump();
    pending.complete();
    await tester.pump(const Duration(minutes: 1));
    expect(methods(), [
      'lyricon.setEnabled',
      'lyricon.setSong',
      'lyricon.setPlayback',
      'lyricon.setSong',
      'lyricon.setSong',
      'lyricon.setPlayback',
    ]);
    expect(songAt(4)['id'], _track.id);
    expect(calls.last.arguments, {
      'playing': false,
      'positionMs': 270,
      'seq': 5,
    });
  });

  testWidgets(
    'failed clear retries without another tick; disable cancels pending retry',
    (tester) async {
      publisher.setEnabled(true);
      publisher.sync(track: _track);
      await tester.pump();
      respond = (call) async {
        if (call.method == 'lyricon.setSong') {
          throw PlatformException(code: 'rejected');
        }
      };
      publisher.sync(track: null);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        calls.where(
          (c) =>
              c.method == 'lyricon.setSong' &&
              (c.arguments as Map?)?['clear'] == true,
        ),
        hasLength(2),
      );
      publisher.setEnabled(false);
      await tester.pump();
      await tester.pump(const Duration(minutes: 1));
      expect(methods().last, 'lyricon.setEnabled');
      expect(calls.last.arguments, false);
    },
  );

  testWidgets('a missing native owner invalidates the prior enable receipt', (
    tester,
  ) async {
    respond = (call) async {
      if (call.method == 'lyricon.setPlayback') {
        respond = null;
        throw PlatformException(code: 'lyricon_unavailable');
      }
    };
    publisher.setEnabled(true);
    publisher.sync(track: _track);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(methods(), [
      'lyricon.setEnabled',
      'lyricon.setSong',
      'lyricon.setPlayback',
      'lyricon.setEnabled',
      'lyricon.setSong',
      'lyricon.setPlayback',
    ]);
  });

  testWidgets('confirmed disable resets the sequence for a new enable epoch', (
    tester,
  ) async {
    publisher.setEnabled(true);
    publisher.sync(track: _track, playing: true, positionMs: 7);
    await tester.pump();

    publisher.setEnabled(false);
    await tester.pump();
    final disabledIndex = calls.lastIndexWhere(
      (call) => call.method == 'lyricon.setEnabled' && call.arguments == false,
    );
    expect(disabledIndex, greaterThanOrEqualTo(0));

    publisher.setEnabled(true);
    publisher.sync(track: _track, playing: true, positionMs: 9);
    await tester.pump();
    final epoch = calls.sublist(disabledIndex + 1);
    expect(epoch.map((call) => call.method), [
      'lyricon.setEnabled',
      'lyricon.setSong',
      'lyricon.setPlayback',
    ]);
    expect((epoch[1].arguments as Map)['seq'], 1);
    expect((epoch[2].arguments as Map)['seq'], 2);
  });
}
