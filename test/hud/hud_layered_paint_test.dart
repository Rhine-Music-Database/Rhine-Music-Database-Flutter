// 分层绘制的保真门禁：同一帧按层画与整帧画必须给出同一张图。
//
// 分层只是把命令按段录成 Picture 复用（绘制成本的大头是文字轮廓），一旦某层的
// 裁剪/变换施加方式与整帧不同，屏幕上就是错位或错色，而命令流测试看不出来。
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_hud.dart';
import 'package:rhine_music_database/basic/basic_hud_resources.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/hud/protocol/hud_frame.dart';
import 'package:rhine_music_database/hud/protocol/hud_hit.dart';
import 'package:rhine_music_database/hud/render/hud_painter.dart';

const ui.Size _portraitSize = ui.Size(1080, 1920);
const ui.Size _landscapeSize = ui.Size(1920, 1080);

SirenSong _song(int i) => SirenSong(
      id: 's$i',
      title: '曲目标题 $i',
      artist: '塞壬唱片',
      album: '专辑 ${i % 6}',
      albumId: 'album-${i % 6}',
      cover: '',
      sourceUrl: 'https://example.invalid/s$i.mp3',
      lyricUrl: '',
      durationMs: 180000 + i * 137,
    );

BasicViewState _library() => BasicViewState(
      phase: BasicPhase.library,
      songs: <SirenSong>[for (int i = 0; i < 12; i += 1) _song(i)],
      albums: <SirenAlbum>[
        for (int i = 0; i < 3; i += 1)
          SirenAlbum(
            id: 'album-$i',
            name: '专辑 $i',
            artist: '塞壬唱片',
            cover: '',
            songCount: 4,
            songs: <SirenSong>[for (int j = 0; j < 4; j += 1) _song(i * 4 + j)],
          ),
      ],
      catalogLoaded: true,
      dark: true,
    );

BasicViewState _lyrics() => BasicViewState(
      phase: BasicPhase.lyrics,
      songs: <SirenSong>[for (int i = 0; i < 12; i += 1) _song(i)],
      albums: const <SirenAlbum>[],
      catalogLoaded: true,
      dark: true,
      song: _song(0),
      playingTrack: _song(0),
      lyrics: <BasicLyricLine>[
        for (int i = 0; i < 30; i += 1)
          BasicLyricLine(startMs: i * 3200.0, text: '第 $i 句歌词用来测量换行与字形绘制', translation: ''),
      ],
      lyricIndex: 5,
      positionMs: 20000,
      durationMs: 180000,
    );

Map<String, Object?> _payload(BasicHudFrame frame) => <String, Object?>{
      'generation': frame.generation,
      'frame': <String, Object?>{},
      'commands': frame.commands,
      'hits': <Object?>[for (final HudHit hit in frame.hits) hit.toJson()],
      'state': <String, Object?>{},
    };

Future<Uint8List> _render(ui.Size size, void Function(ui.Canvas canvas) body) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  body(ui.Canvas(recorder));
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(
    (size.width / 2).round(),
    (size.height / 2).round(),
  );
  final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

String _diff(Uint8List a, Uint8List b) {
  int differing = 0;
  int maxDelta = 0;
  int first = -1;
  for (int i = 0; i < a.length && i < b.length; i += 1) {
    final int d = (a[i] - b[i]).abs();
    if (d != 0) {
      differing += 1;
      if (first < 0) {
        first = i;
      }
      if (d > maxDelta) {
        maxDelta = d;
      }
    }
  }
  return '(diffBytes=$differing maxDelta=$maxDelta first=$first)';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('分层绘制与整帧绘制像素一致', () async {
    final BasicHudResources resources = await BasicHudResources.load();
    expect(resources.glyphs.hasOutline('曲'), isTrue, reason: '真实字形表未加载');

    final HudPainterPorts ports = HudPainterPorts(
      text: resources.ports.draw,
      path: resources.ports.pathFor,
      image: resources.ports.imageFor,
    );

    for (final bool portrait in <bool>[true, false]) {
      final ui.Size size = portrait ? _portraitSize : _landscapeSize;
      final HudStage stage =
          HudStage.fromLogicalSize(width: size.width, height: size.height);
      for (final BasicViewState state in <BasicViewState>[_library(), _lyrics()]) {
        final String label = '${portrait ? '竖屏' : '横屏'} ${state.phase}';
        final BasicHudFrame frame = BasicHudFrame.build(
          state: state,
          ports: resources.ports,
          width: size.width,
          height: size.height,
          portrait: portrait,
        );
        expect(frame.commands, isNotEmpty, reason: '$label 帧没有命令');

        final HudFrameEnvelope envelope = HudFrameEnvelope.decode(_payload(frame));
        final Uint8List whole = await _render(size, (ui.Canvas canvas) {
          HudStagePainter(envelope: envelope, ports: ports, stage: stage)
              .paint(canvas, size);
        });

        final List<HudLayerSlot> slots = <HudLayerSlot>[];
        final HudStagePainter layered = HudStagePainter(
          envelope: envelope,
          ports: ports,
          stage: stage,
          layerSlots: slots,
          rawCommands: frame.commands,
        );
        final Uint8List pieces = await _render(size, (ui.Canvas canvas) {
          layered.paint(canvas, size);
        });
        // 同一帧再画一次走的是 Picture 复用，结果必须还是同一张图。
        final Uint8List reused = await _render(size, (ui.Canvas canvas) {
          layered.paint(canvas, size);
        });

        expect(
          pieces,
          equals(whole),
          reason: '$label：分段与整帧绘制不一致 ${_diff(whole, pieces)}',
        );
        expect(
          reused,
          equals(whole),
          reason: '$label：复用缓存后绘制结果变了 ${_diff(whole, reused)}',
        );
      }
    }
  });
}
