import '../basic/basic_models.dart' show BasicLyricLine;

/// Both the status-bar overlay and the rich Lyricon transport consume this event.
abstract interface class LyricsOutputSink {
  void publish(LyricsOutputSnapshot snapshot);
}

/// Freeze once when lyrics arrive, never on the 100 ms playback path.
final class LyricsOutputDocument {
  LyricsOutputDocument(
    List<BasicLyricLine> lines, {
    Map<String, Object?>? richDocument,
  }) : lines = List<BasicLyricLine>.unmodifiable(lines),
       richDocument = richDocument == null
           ? null
           : _freezeOutputMap(richDocument);

  const LyricsOutputDocument._empty() : lines = const [], richDocument = null;
  static const empty = LyricsOutputDocument._empty();

  final List<BasicLyricLine> lines;
  final Map<String, Object?>? richDocument;
}

/// Playback metadata and the immutable document for this track, never a preview.
final class LyricsOutputSnapshot {
  const LyricsOutputSnapshot({
    required this.trackKey,
    required this.title,
    required this.artist,
    required this.durationMs,
    required this.positionMs,
    required this.offsetMs,
    required this.playing,
    required this.document,
    required this.lyricIndex,
    required this.lyricsPreviewId,
  });

  static const empty = LyricsOutputSnapshot(
    trackKey: '',
    title: '',
    artist: '',
    durationMs: 0,
    positionMs: 0,
    offsetMs: 0,
    playing: false,
    document: LyricsOutputDocument.empty,
    lyricIndex: -1,
    lyricsPreviewId: '',
  );

  final String trackKey;
  final String title;
  final String artist;
  final int durationMs;
  final int positionMs;
  final double offsetMs;
  final bool playing;
  final LyricsOutputDocument document;
  final int lyricIndex;
  final String lyricsPreviewId;

  bool get hasTrack => trackKey.isNotEmpty;
  List<BasicLyricLine> get lyrics => document.lines;
  Map<String, Object?>? get richDocument => document.richDocument;
}

Map<String, Object?> _freezeOutputMap(Map<String, Object?> value) =>
    Map<String, Object?>.unmodifiable(<String, Object?>{
      for (final MapEntry<String, Object?> entry in value.entries)
        entry.key: _freezeOutputValue(entry.value),
    });

Object? _freezeOutputValue(Object? value) {
  if (value is Map<String, Object?>) {
    return _freezeOutputMap(value);
  }
  if (value is Map) {
    return Map<Object?, Object?>.unmodifiable(<Object?, Object?>{
      for (final MapEntry<Object?, Object?> entry in value.entries)
        entry.key: _freezeOutputValue(entry.value),
    });
  }
  if (value is List) {
    return List<Object?>.unmodifiable(value.map<Object?>(_freezeOutputValue));
  }
  if (value is Set) {
    return Set<Object?>.unmodifiable(value.map<Object?>(_freezeOutputValue));
  }
  return value;
}
