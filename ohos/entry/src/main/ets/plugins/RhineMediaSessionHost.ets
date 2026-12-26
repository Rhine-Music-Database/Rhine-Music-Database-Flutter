import avSession from '@ohos.multimedia.avsession';
import common from '@ohos.app.ability.common';
import image from '@ohos.multimedia.image';
import hilog from '@ohos.hilog';
import { EventSink, StreamHandler } from '@ohos/flutter_ohos';
import { LOG_DOMAIN, LOG_TAG } from '../common/QtAppConstants';

const SESSION_TAG = 'rhine_media';
const SEEK_PREFIX = 'rhine.media.SEEK:';

export interface MediaSessionUpdate {
  playing: boolean;
  positionMs: number;
  durationMs: number;
  title: string | null;
  artist: string | null;
  album: string | null;
  coverPath: string | null;
  volume: number;
  loopStatus: string;
  shuffle: boolean;
}

export class MediaActionStream implements StreamHandler {
  private sink: EventSink | null = null;

  onListen(args: Object | null, events: EventSink): void {
    this.sink = events;
  }

  onCancel(args: Object | null): void {
    this.sink = null;
  }

  emit(action: string): void {
    const sink = this.sink;
    if (sink !== null) {
      try {
        sink.success(action);
      } catch (error) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'media action sink failed: %{public}s', `${error}`);
        this.sink = null;
      }
    }
  }

  clear(): void {
    this.sink = null;
  }
}

function fixedNumber(value: Object | null | undefined, fallback: number): number {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value;
  }
  return fallback;
}

function stringOrEmpty(value: Object | null | undefined): string {
  return typeof value === 'string' ? value : '';
}

function loopModeOf(status: string, shuffle: boolean): avSession.LoopMode {
  if (shuffle) return avSession.LoopMode.LOOP_MODE_SHUFFLE;
  if (status === 'None' || status === 'off') return avSession.LoopMode.LOOP_MODE_SEQUENCE;
  if (status === 'Track' || status === 'one') return avSession.LoopMode.LOOP_MODE_SINGLE;
  return avSession.LoopMode.LOOP_MODE_LIST;
}

export default class RhineMediaSessionHost {
  private context: common.UIAbilityContext;
  private stream: MediaActionStream;
  private session: avSession.AVSession | null = null;
  private pending: MediaSessionUpdate | null = null;
  private creating: Promise<avSession.AVSession | null> | null = null;
  private coverPath = '';
  private cover: image.PixelMap | null = null;
  private metadataKey = '';
  private active = false;
  private disposed = false;

  constructor(context: common.UIAbilityContext, stream: MediaActionStream) {
    this.context = context;
    this.stream = stream;
  }

  async ensureStarted(): Promise<boolean> {
    if (this.disposed) {
      return false;
    }
    const session = await this.ensureSession();
    if (session == null) {
      return false;
    }
    if (!this.active) {
      try {
        await session.activate();
        this.active = true;
      } catch (error) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession activate failed: %{public}s', `${error}`);
        return false;
      }
    }
    if (this.pending !== null) {
      await this.publish(this.pending, session);
    }
    return true;
  }

  async update(raw: Object): Promise<void> {
    if (this.disposed || raw === null || typeof raw !== 'object') {
      return;
    }
    const values = raw as Record<string, Object | null | undefined>;
    const update: MediaSessionUpdate = {
      playing: values['playing'] === true,
      positionMs: Math.max(0, fixedNumber(values['positionMs'], 0)),
      durationMs: Math.max(0, fixedNumber(values['durationMs'], 0)),
      title: stringOrEmpty(values['title']),
      artist: stringOrEmpty(values['artist']),
      album: stringOrEmpty(values['album']),
      coverPath: stringOrEmpty(values['coverPath']),
      volume: Math.max(0, Math.min(1, fixedNumber(values['volume'], 1))),
      loopStatus: stringOrEmpty(values['loopStatus']) || 'Playlist',
      shuffle: values['shuffle'] === true,
    };
    this.pending = update;
    const session = await this.ensureSession();
    if (session !== null) {
      await this.publish(update, session);
    }
  }

  async stop(): Promise<void> {
    this.pending = null;
    await this.releaseCover();
    const session = this.session;
    if (session === null) {
      return;
    }
    try {
      if (this.metadataKey.length > 0) {
        await session.setAVMetadata({ assetId: 'rhine.idle', title: '', artist: '', album: '' });
        this.metadataKey = '';
      }
      await session.setAVPlaybackState({
        state: avSession.PlaybackState.PLAYBACK_STATE_STOP,
        position: { elapsedTime: 0, updateTime: Date.now() },
        speed: 0,
        loopMode: avSession.LoopMode.LOOP_MODE_LIST,
      });
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession stop publish failed: %{public}s', `${error}`);
    }
  }

  async dispose(): Promise<void> {
    if (this.disposed) {
      return;
    }
    this.disposed = true;
    this.pending = null;
    this.active = false;
    this.stream.clear();
    await this.releaseCover();
    const session = this.session;
    this.session = null;
    if (session !== null) {
      this.unregister(session);
      try {
        await session.deactivate();
      } catch (error) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession deactivate failed: %{public}s', `${error}`);
      }
      try {
        await session.destroy();
      } catch (error) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession destroy failed: %{public}s', `${error}`);
      }
    }
  }

  private async ensureSession(): Promise<avSession.AVSession | null> {
    if (this.disposed) {
      return null;
    }
    if (this.session !== null) {
      return this.session;
    }
    if (this.creating !== null) {
      return this.creating;
    }
    this.creating = this.createSession();
    try {
      return await this.creating;
    } finally {
      this.creating = null;
    }
  }

  private async createSession(): Promise<avSession.AVSession | null> {
    try {
      const session = await avSession.createAVSession(this.context, SESSION_TAG, 'audio');
      if (this.disposed) {
        await session.destroy().catch(() => {});
        return null;
      }
      this.session = session;
      this.register(session);
      return session;
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession create failed: %{public}s', `${error}`);
      return null;
    }
  }

  private async coverPixelMap(path: string): Promise<image.PixelMap | undefined> {
    if (path.length === 0) {
      await this.releaseCover();
      return undefined;
    }
    if (path === this.coverPath && this.cover !== null) {
      return this.cover;
    }
    await this.releaseCover();
    try {
      const source = image.createImageSource(path);
      const pixelMap = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
      await source.release();
      this.coverPath = path;
      this.cover = pixelMap;
      return pixelMap;
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession cover decode failed: %{public}s', `${error}`);
      return undefined;
    }
  }

  private async releaseCover(): Promise<void> {
    const cover = this.cover;
    this.cover = null;
    this.coverPath = '';
    if (cover !== null) {
      try {
        await cover.release();
      } catch (error) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession cover release failed: %{public}s', `${error}`);
      }
    }
  }

  private async publish(update: MediaSessionUpdate, session: avSession.AVSession): Promise<void> {
    if (this.disposed || this.session !== session) {
      return;
    }
    const title = update.title ?? '';
    const artist = update.artist ?? '';
    const album = update.album ?? '';
    const hasMedia = title.length > 0 && update.durationMs > 0;
    if (!hasMedia) {
      await this.stop();
      return;
    }
    const cover = await this.coverPixelMap(update.coverPath ?? '');
    const metadataKey = [title, artist, album, `${update.durationMs}`, cover !== undefined ? '1' : '0'].join('\u001f');
    const metadata: avSession.AVMetadata = {
      assetId: 'rhine:' + title + ':' + artist,
    };
    if (title.length > 0) {
      metadata.title = title;
    }
    if (artist.length > 0) {
      metadata.artist = artist;
    }
    if (album.length > 0) {
      metadata.album = album;
    }
    if (update.durationMs > 0) {
      metadata.duration = update.durationMs;
    }
    if (cover !== undefined) {
      metadata.mediaImage = cover;
    }
    const playback: avSession.AVPlaybackState = {
      state: update.playing
        ? avSession.PlaybackState.PLAYBACK_STATE_PLAY
        : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      speed: update.playing ? 1 : 0,
      position: { elapsedTime: update.positionMs, updateTime: Date.now() },
      volume: update.volume,
      maxVolume: 1,
      loopMode: loopModeOf(update.loopStatus, update.shuffle),
      duration: update.durationMs,
    };
    try {
      if (metadataKey !== this.metadataKey) {
        await session.setAVMetadata(metadata);
        this.metadataKey = metadataKey;
      }
      await session.setAVPlaybackState(playback);
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession publish failed: %{public}s', `${error}`);
    }
  }

  private register(session: avSession.AVSession): void {
    const play = () => this.stream.emit('resume');
    const pause = () => this.stream.emit('pause');
    const stop = () => this.stream.emit('stop');
    const next = () => this.stream.emit('next');
    const previous = () => this.stream.emit('prev');
    const seek = (time: number) => this.stream.emit(SEEK_PREFIX + Math.max(0, Math.round(time)));
    const loop = (mode: avSession.LoopMode) => {
      if (mode === avSession.LoopMode.LOOP_MODE_SINGLE) {
        this.stream.emit('mode:one');
      } else if (mode === avSession.LoopMode.LOOP_MODE_SHUFFLE) {
        this.stream.emit('mode:shuffle');
      } else if (mode === avSession.LoopMode.LOOP_MODE_SEQUENCE) {
        this.stream.emit('mode:off');
      } else {
        this.stream.emit('mode:all');
      }
    };
    try {
      session.on('play', play);
      session.on('pause', pause);
      session.on('stop', stop);
      session.on('playNext', next);
      session.on('playPrevious', previous);
      session.on('seek', seek);
      session.on('setLoopMode', loop);
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession callback registration failed: %{public}s', `${error}`);
    }
  }

  private unregister(session: avSession.AVSession): void {
    try {
      session.off('play');
      session.off('pause');
      session.off('stop');
      session.off('playNext');
      session.off('playPrevious');
      session.off('seek');
      session.off('setLoopMode');
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVSession callback cleanup failed: %{public}s', `${error}`);
    }
  }
}
