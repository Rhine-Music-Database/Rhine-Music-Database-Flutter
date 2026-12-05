// 页面切换里「Dart 侧为 Qt 场景造快照」的成本。
//
// 每次状态变化都会走一遍 qtSceneStateSnapshot（jsonEncode）+ 通道下发；切底栏/
// 换列都会触发。这里量它在真实曲库规模下的开销，用来判断切换卡顿是否出在 Dart。
//
//   flutter test test/perf/scene_snapshot_test.dart -r expanded
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/basic/qt_scene_view.dart';

SirenSong _song(int i) => SirenSong(
      id: 's$i',
      title: '曲目标题 $i',
      artist: '塞壬唱片',
      album: '专辑 ${i % 60}',
      albumId: 'album-${i % 60}',
      cover: 'https://example.invalid/cover-$i.jpg',
      sourceUrl: 'https://example.invalid/s$i.mp3',
      lyricUrl: '',
      durationMs: 180000 + i * 137,
    );

BasicViewState _library(int songs) => BasicViewState(
      phase: BasicPhase.library,
      songs: <SirenSong>[for (int i = 0; i < songs; i += 1) _song(i)],
      albums: <SirenAlbum>[
        for (int i = 0; i < 60; i += 1)
          SirenAlbum(
            id: 'album-$i',
            name: '专辑 $i',
            artist: '塞壬唱片',
            cover: '',
            songCount: 16,
            songs: <SirenSong>[for (int j = 0; j < 16; j += 1) _song(i * 16 + j)],
          ),
      ],
      catalogLoaded: true,
      dark: true,
      listPosition: 12.0,
      selectedLane: 0,
    );

int _pct(List<int> values, double p) {
  final List<int> sorted = List<int>.of(values)..sort();
  return sorted[((sorted.length - 1) * p).round()];
}

String _row(String label, List<int> micros) =>
    '${label.padRight(38)} min ${micros.reduce(math.min).toString().padLeft(6)}  '
    'p50 ${_pct(micros, 0.5).toString().padLeft(6)}  '
    'p95 ${_pct(micros, 0.95).toString().padLeft(6)}';

List<int> _measure(void Function() body, {int warmup = 5, int runs = 40}) {
  for (int i = 0; i < warmup; i += 1) {
    body();
  }
  final List<int> samples = <int>[];
  for (int i = 0; i < runs; i += 1) {
    final Stopwatch watch = Stopwatch()..start();
    body();
    watch.stop();
    samples.add(watch.elapsedMicroseconds);
  }
  return samples;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('scene snapshot cost', () {
    final BasicViewState big = _library(936);
    final BasicViewState small = _library(60);

    // ignore: avoid_print
    print('\n=== qtSceneStateSnapshot (µs) ===');
    // ignore: avoid_print
    print(_row('936 songs, selected', _measure(() => qtSceneStateSnapshot(big))));
    // ignore: avoid_print
    print(_row('60 songs, selected', _measure(() => qtSceneStateSnapshot(small))));

    final String snapshot = qtSceneStateSnapshot(big);
    // ignore: avoid_print
    print('snapshot bytes: ${utf8.encode(snapshot).length}');

    // 下发前的去重键就是「代次 + 整串快照」，拼串也是一份成本。
    // ignore: avoid_print
    print(_row('dedupe key concat', _measure(() => '1\u0000$snapshot')));
  });
}
