// 页面身份解析的验收：判据必须和 build 里的分支一一对应。
import 'package:flutter_test/flutter_test.dart';
import 'package:rhine_music_database/basic/basic_models.dart';
import 'package:rhine_music_database/basic/basic_page_id.dart';

SirenSong _song(String id) => SirenSong(
      id: id,
      title: '曲目 $id',
      artist: '塞壬唱片',
      album: '专辑',
      albumId: 'album-1',
      cover: '',
      sourceUrl: 'https://example.invalid/$id.mp3',
      lyricUrl: '',
      durationMs: 180000,
    );

BasicViewState _state({
  BasicPhase phase = BasicPhase.library,
  SirenSong? song,
  SirenAlbum? album,
  BasicDirectory? directory,
  int lane = 0,
}) =>
    BasicViewState(
      phase: phase,
      catalogLoaded: true,
      songs: <SirenSong>[_song('s1')],
      song: song,
      album: album,
      directory: directory,
      selectedLane: lane,
    );

void main() {
  test('资料库页：相位 library 且无当前曲目', () {
    final BasicPageId id = basicPageIdOf(_state(lane: 2), portrait: true, modal: '');
    expect(id.kind, BasicPageKind.library);
    expect(id.portrait, isTrue);
    expect(id.lane, 2);
    expect(id.modal, isEmpty);
  });

  test('详情页：有当前曲目且相位 detail', () {
    final BasicPageId id = basicPageIdOf(
      _state(phase: BasicPhase.detail, song: _song('s1')),
      portrait: false,
      modal: '',
    );
    expect(id.kind, BasicPageKind.songDetail);
    expect(id.subjectId, 's1');
    expect(id.portrait, isFalse);
  });

  test('歌词页：相位 lyrics 且��当前曲目', () {
    final BasicPageId id = basicPageIdOf(
      _state(phase: BasicPhase.lyrics, song: _song('s2')),
      portrait: true,
      modal: '',
    );
    expect(id.kind, BasicPageKind.lyrics);
    expect(id.subjectId, 's2');
  });

  test('歌手目录不是详情卡：directory.kind == artist 时仍算资料库', () {
    final BasicPageId id = basicPageIdOf(
      _state(
        phase: BasicPhase.detail,
        song: _song('s3'),
        directory: const BasicDirectory(
          provider: 'siren',
          kind: 'artist',
          id: 'a1',
          key: 'a1',
          title: '歌手',
          artist: '',
          cover: '',
          description: '',
          trackCount: 1,
          songs: <SirenSong>[],
          ids: <String>[],
          cursor: 0,
          index: 0,
        ),
      ),
      portrait: false,
      modal: '',
    );
    expect(id.kind, BasicPageKind.library);
  });

  test('弹层优先于相位，且带上主体身份', () {
    final BasicPageId id = basicPageIdOf(
      _state(phase: BasicPhase.lyrics, song: _song('s4')),
      portrait: true,
      modal: 'search',
    );
    expect(id.kind, BasicPageKind.search);
    expect(id.modal, 'search');
    expect(id.subjectId, 's4');
  });

  test('未知弹层名落到 emptyModal', () {
    final BasicPageId id =
        basicPageIdOf(_state(), portrait: true, modal: 'some-future-modal');
    expect(id.kind, BasicPageKind.emptyModal);
  });

  test('身份相等性：只由种类与内容维度决定，与每帧数据无关', () {
    final BasicPageId a = basicPageIdOf(_state(lane: 1), portrait: true, modal: '');
    final BasicPageId b = basicPageIdOf(_state(lane: 1), portrait: true, modal: '');
    final BasicPageId c = basicPageIdOf(_state(lane: 2), portrait: true, modal: '');
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));
  });
}
