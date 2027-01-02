import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/lite/status_bar_lyrics/status_bar_lyrics_source.dart';
import 'package:rhine_music_database/platform/lyrics_output.dart';

void main() {
  const List<BasicLyricLine> lines = <BasicLyricLine>[
    BasicLyricLine(startMs: 0, text: '第一句', translation: 'First'),
    BasicLyricLine(startMs: 1000, text: '第二句', translation: 'Second'),
  ];

  test('projects the canonical snapshot into the official line payload', () {
    LyricsOutputSnapshot snapshot = LyricsOutputSnapshot(
      trackKey: 'track-1',
      title: 'Title',
      artist: 'Artist',
      durationMs: 2000,
      positionMs: 1100,
      offsetMs: 0,
      playing: true,
      document: LyricsOutputDocument(lines),
      lyricIndex: 1,
      lyricsPreviewId: '',
    );

    final StatusBarLyricsDisplayLine line = statusBarLyricsDisplayLine(
      snapshot,
    );
    expect(line.primary, '第二句');
    expect(line.translation, 'Second');
    expect(line.playing, isTrue);
  });

  test('does not leak preview or missing-track text to the status bar', () {
    LyricsOutputSnapshot preview = LyricsOutputSnapshot(
      trackKey: 'track-1',
      title: 'Title',
      artist: 'Artist',
      durationMs: 2000,
      positionMs: 0,
      offsetMs: 0,
      playing: true,
      document: LyricsOutputDocument(lines),
      lyricIndex: 0,
      lyricsPreviewId: 'preview-1',
    );
    expect(statusBarLyricsDisplayLine(preview).primary, isEmpty);
    expect(
      statusBarLyricsDisplayLine(LyricsOutputSnapshot.empty),
      StatusBarLyricsDisplayLine.empty,
    );
  });

  test('clamps an out-of-range lyric index to the first line', () {
    LyricsOutputSnapshot snapshot = LyricsOutputSnapshot(
      trackKey: 'track-1',
      title: 'Title',
      artist: 'Artist',
      durationMs: 2000,
      positionMs: 0,
      offsetMs: 0,
      playing: false,
      document: LyricsOutputDocument(lines),
      lyricIndex: 99,
      lyricsPreviewId: '',
    );
    expect(statusBarLyricsDisplayLine(snapshot).primary, '第一句');
  });

  test('snapshot freezes line and nested rich document collections', () {
    final List<BasicLyricLine> mutableLines = <BasicLyricLine>[lines.first];
    final Map<String, Object?> mutableDocument = <String, Object?>{
      'nested': <String, Object?>{
        'words': <Object?>[
          <String, Object?>{'text': 'word'},
        ],
      },
    };
    final LyricsOutputSnapshot snapshot = LyricsOutputSnapshot(
      trackKey: 'track-1',
      title: 'Title',
      artist: 'Artist',
      durationMs: 1000,
      positionMs: 0,
      offsetMs: 0,
      playing: true,
      document: LyricsOutputDocument(
        mutableLines,
        richDocument: mutableDocument,
      ),
      lyricIndex: 0,
      lyricsPreviewId: '',
    );

    mutableLines.clear();
    (mutableDocument['nested']! as Map<String, Object?>)['words'] = <Object?>[];
    expect(snapshot.lyrics, <BasicLyricLine>[lines.first]);
    final Map<String, Object?> frozenNested =
        snapshot.richDocument!['nested']! as Map<String, Object?>;
    expect(frozenNested['words'], <Object?>[
      <String, Object?>{'text': 'word'},
    ]);
    expect(() => snapshot.lyrics.add(lines.last), throwsUnsupportedError);
    expect(() => frozenNested['words'] = <Object?>[], throwsUnsupportedError);
    expect(
      () => (frozenNested['words']! as List<Object?>).add('changed'),
      throwsUnsupportedError,
    );
  });
}
