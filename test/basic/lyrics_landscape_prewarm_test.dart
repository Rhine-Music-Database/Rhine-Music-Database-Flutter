// 横屏歌词预热的生命周期：预热任务必须随 BasicHudSurface 一起收掉。
//
// 横屏预热在「歌词已到、用户还没进歌词页」时就开始了（资料库/详情阶段），
// 这时退出页面很常见；没取消的话定时器会在 dispose 之后继续折过期歌词，
// 并把结果写进进程级缓存。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/hud/input/hit_layer.dart';
import 'package:rhine_music_database/hud/modals/lyrics_panel.dart';
import 'package:rhine_music_database/hud/protocol/hud_frame.dart';
import 'package:rhine_music_database/hud/text/glyph_font.dart';
import 'package:rhine_music_database/hud/text/glyph_run.dart';

SirenSong _song(String id, String title) => SirenSong(
      id: id,
      title: title,
      artist: '塞壬唱片',
      album: '专辑',
      albumId: 'album-1',
      cover: '',
      sourceUrl: 'https://example.invalid/$id.mp3',
      lyricUrl: '',
      durationMs: 180000,
    );

BasicGlyphPorts _ports() {
  final GlyphFontSet fonts = GlyphFontSet.empty;
  return BasicGlyphPorts(glyphs: fonts, text: GlyphText.resourceOnly(fonts));
}

BasicViewState _detailWithLyrics(int lineCount, {String prefix = ''}) => BasicViewState(
      phase: BasicPhase.detail,
      songs: <SirenSong>[_song('s1', '第一首')],
      albums: const <SirenAlbum>[],
      catalogLoaded: true,
      dark: true,
      song: _song('s1', '第一首'),
      lyrics: <BasicLyricLine>[
        for (int i = 0; i < lineCount; i += 1)
          BasicLyricLine(startMs: i * 1000.0, text: '$prefix第 $i 句歌词用来把分片拖长一点', translation: ''),
      ],
      lyricIndex: 0,
    );

Widget _surface(BasicViewState state) => MaterialApp(
      home: Scaffold(
        body: BasicHudSurface(
          state: state,
          ports: _ports(),
          onAction: (String action) {},
          geometry: const StageGeometry(logicalWidth: 1920.0, logicalHeight: 1080.0),
          stage: const HudStage(scale: 1.0, width: 1920.0, height: 1080.0),
        ),
      ),
    );

void main() {
  testWidgets('横屏详情页挂载后预热会自己跑起来', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final int fillsAtStart = lyricsWrapMemoFills;
    await tester.pumpWidget(_surface(_detailWithLyrics(60, prefix: '跑起来·')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(lyricsWrapMemoFills, greaterThan(fillsAtStart));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dispose 之后预热分片不再继续折行', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_surface(_detailWithLyrics(60, prefix: 'dispose·')));
    // 只挂载不推进时间：预热的定时器还排着队，此时销毁。
    await tester.pumpWidget(const SizedBox());
    final int fillsAfterDispose = lyricsWrapMemoFills;
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      lyricsWrapMemoFills,
      fillsAfterDispose,
      reason: 'dispose 之后分片还在折过期歌词',
    );
  });
}
