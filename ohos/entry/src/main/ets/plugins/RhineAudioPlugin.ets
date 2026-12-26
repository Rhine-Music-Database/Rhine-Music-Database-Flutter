import media from '@ohos.multimedia.media';
import hilog from '@ohos.hilog';
import {
  AbilityAware,
  AbilityPluginBinding,
  EventChannel,
  EventSink,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodChannel,
  MethodResult,
  StreamHandler,
} from '@ohos/flutter_ohos';
import { LOG_DOMAIN, LOG_TAG } from '../common/QtAppConstants';

const BASIC_AUDIO_METHOD = 'rhine.music.database/basic_audio';
const BASIC_AUDIO_STATE = 'rhine.music.database/basic_audio_state';
const LITE_AUDIO_METHOD = 'rhine.music.database/lite_audio';

interface PlaybackSnapshot {
  playing: boolean;
  buffering: boolean;
  completed: boolean;
  positionMs: number;
  durationMs: number;
  generation: number;
  error: string;
  volume: number;
  audioSessionId: number;
}

interface PreparedIntent {
  url: string;
  generation: number;
}

interface GenerationIntent {
  generation: number;
}

interface SeekIntent {
  positionMs: number;
  generation: number;
}

class AudioEventStream implements StreamHandler {
  private sink: EventSink | null = null;
  private current: PlaybackSnapshot;

  constructor(current: PlaybackSnapshot) {
    this.current = current;
  }

  setSnapshot(snapshot: PlaybackSnapshot): void {
    if (this.sink === null) {
      this.current = snapshot;
      return;
    }
    this.sink.success(snapshot);
  }

  onListen(args: Object | null, events: EventSink): void {
    this.sink = events;
    events.success(this.current);
  }

  onCancel(args: Object | null): void {
    this.sink = null;
  }

  clear(): void {
    this.sink = null;
  }
}

export default class RhineAudioPlugin implements FlutterPlugin, AbilityAware {
  private player: media.AVPlayer | null = null;
  private stream: AudioEventStream;
  private prepareTail: Promise<void> = Promise.resolve();
  private generation: number = 0;
  private pendingPlay: boolean = false;
  private pendingPause: boolean = false;
  private desiredVolume: number = 1;
  private state: PlaybackSnapshot = {
    playing: false,
    buffering: false,
    completed: false,
    positionMs: 0,
    durationMs: 0,
    generation: 0,
    error: '',
    volume: 1,
    audioSessionId: 1,
  };

  constructor() {
    this.stream = new AudioEventStream(this.state);
  }

  getUniqueClassName(): string {
    return 'RhineAudioPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    const messenger = binding.getBinaryMessenger();
    new MethodChannel(messenger, BASIC_AUDIO_METHOD).setMethodCallHandler(this);
    new MethodChannel(messenger, LITE_AUDIO_METHOD).setMethodCallHandler(this);
    new EventChannel(messenger, BASIC_AUDIO_STATE).setStreamHandler(this.stream);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    const messenger = binding.getBinaryMessenger();
    new MethodChannel(messenger, BASIC_AUDIO_METHOD).setMethodCallHandler(null);
    new MethodChannel(messenger, LITE_AUDIO_METHOD).setMethodCallHandler(null);
    this.stream.clear();
    this.releasePlayer();
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
  }

  onDetachedFromAbility(): void {
  }

  private publish(next: PlaybackSnapshot): void {
    this.state = next;
    this.stream.setSnapshot(next);
  }

  private snapshot(
    playing: boolean,
    buffering: boolean,
    completed: boolean,
    error: string,
    positionMs?: number,
    durationMs?: number,
  ): PlaybackSnapshot {
    return {
      playing: playing,
      buffering: buffering,
      completed: completed,
      positionMs: positionMs === undefined ? this.state.positionMs : positionMs,
      durationMs: durationMs === undefined ? this.state.durationMs : durationMs,
      generation: this.generation,
      error: error,
      volume: this.desiredVolume,
      audioSessionId: 1,
    };
  }

  private releasePlayer(): void {
    const player = this.player;
    this.player = null;
    if (player !== null) {
      player.release().catch((error: Object) => {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'AVPlayer release failed: %{public}s', `${error}`);
      });
    }
  }

  /**
   * AVPlayer 把 createAVPlayer/prepare/play 都放在异步状态机里。Flutter 在
   * prepare 回包后紧接着发 play，若此时 AVPlayer 仍在 initialized，就直接
   * player.play() 会抛“state not ready”。在 prepare 结束前串行化同一代命令。
   */
  private async settlePrepared(generation: number): Promise<void> {
    if (generation !== this.generation) {
      return;
    }
    const player = this.player;
    if (player === null) {
      return;
    }
    for (let attempt = 0; attempt < 80; attempt++) {
      if (generation !== this.generation || this.player !== player) {
        return;
      }
      const state = player.state;
      if (state === 'prepared' || state === 'playing' || state === 'paused' ||
        state === 'completed' || state === 'released' || state === 'error') {
        break;
      }
      await new Promise<void>((resolve) => {
        setTimeout(() => resolve(), 25);
      });
    }
    if (generation !== this.generation || this.player !== player) {
      return;
    }
    if (this.pendingPause) {
      this.pendingPause = false;
      this.pendingPlay = false;
      if (player.state === 'playing') {
        await player.pause();
      }
      return;
    }
    if (this.pendingPlay && player.state !== 'playing') {
      this.pendingPlay = false;
      await player.play();
    }
  }

  private bindPlayer(player: media.AVPlayer, generation: number): void {
    player.on('stateChange', (state: media.AVPlayerState) => {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer state=%{public}s generation=%{public}d',
        state, generation);
      if (this.player !== player || generation !== this.generation) {
        return;
      }
      if (state === 'initialized') {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer initialized, preparing');
        player.prepare().catch((error: Object) => {
          this.fail(generation, `音频准备失败：${error}`);
        });
        return;
      }
      if (state === 'prepared') {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer prepared duration=%{public}d', player.duration);
        try {
          player.setVolume(this.desiredVolume);
        } catch {
        }
        this.publish(this.snapshot(false, false, false, '', 0, player.duration));
        if (this.pendingPause) {
          this.pendingPause = false;
          this.pendingPlay = false;
        } else if (this.pendingPlay) {
          this.pendingPlay = false;
          player.play().catch((error: Object) => {
            this.fail(generation, `播放失败：${error}`);
          });
        }
        return;
      }
      if (state === 'playing') {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer playing currentTime=%{public}d', player.currentTime);
        this.publish(this.snapshot(true, false, false, '', player.currentTime, player.duration));
        return;
      }
      if (state === 'paused') {
        hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer paused currentTime=%{public}d', player.currentTime);
        this.publish(this.snapshot(false, false, false, '', player.currentTime, player.duration));
        return;
      }
      if (state === 'completed') {
        this.pendingPlay = false;
        this.pendingPause = false;
        this.publish(this.snapshot(false, false, true, '', player.duration, player.duration));
        return;
      }
      if (state === 'error') {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'AVPlayer entered error state');
        this.fail(generation, '音频播放失败');
      }
    });
    player.on('timeUpdate', (position: number) => {
      if (this.player === player && generation === this.generation) {
        this.publish(this.snapshot(this.state.playing, false, this.state.completed, '',
          position, this.state.durationMs));
      }
    });
    player.on('durationUpdate', (duration: number) => {
      if (this.player === player && generation === this.generation) {
        this.publish(this.snapshot(this.state.playing, false, this.state.completed, '',
          this.state.positionMs, duration));
      }
    });
    player.on('error', (error: Object) => {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'AVPlayer error event %{public}s', `${error}`);
      this.fail(generation, `音频错误：${error}`);
    });
  }

  private fail(generation: number, message: string): void {
    if (generation !== this.generation) {
      return;
    }
    this.pendingPlay = false;
    this.publish(this.snapshot(false, false, false, message));
  }

  private async prepareAudio(url: string, generation: number): Promise<void> {
    this.prepareTail = this.prepareTail.then(async () => {
      await this.prepareAudioNow(url, generation);
    });
    await this.prepareTail;
  }

  private async prepareAudioNow(url: string, generation: number): Promise<void> {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer prepare requested generation=%{public}d url=%{public}s',
      generation, url);
    this.generation = generation;
    this.pendingPlay = false;
    this.pendingPause = false;
    this.releasePlayer();
    this.publish(this.snapshot(false, true, false, '', 0, 0));
    if (url.length === 0) {
      this.publish(this.snapshot(false, false, false, '音频地址不可用'));
      return;
    }
    try {
      const player = await media.createAVPlayer();
      if (generation !== this.generation) {
        player.release().catch(() => {});
        return;
      }
      this.player = player;
      this.bindPlayer(player, generation);
      player.url = url;
      await this.settlePrepared(generation);
    } catch (error) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'AVPlayer create failed generation=%{public}d error=%{public}s',
        generation, `${error}`);
      this.fail(generation, `音频播放器创建失败：${error}`);
    }
  }

  private async playAudio(generation: number): Promise<void> {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer play requested generation=%{public}d', generation);
    if (generation !== this.generation) {
      return;
    }
    this.pendingPlay = true;
    this.pendingPause = false;
    const player = this.player;
    if (player === null) {
      return;
    }
    const state = player.state;
    if (state === 'prepared' || state === 'paused' || state === 'completed') {
      await player.play();
    } else if (state === 'initialized' || state === 'idle') {
      await this.settlePrepared(generation);
    }
  }

  private async pauseAudio(generation: number): Promise<void> {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'AVPlayer pause requested generation=%{public}d', generation);
    if (generation !== this.generation) {
      return;
    }
    this.pendingPause = true;
    const player = this.player;
    if (player === null) {
      return;
    }
    this.pendingPlay = false;
    if (player.state === 'playing') {
      await player.pause();
    }
  }

  private seekAudio(positionMs: number, generation: number): void {
    if (generation !== this.generation || this.player === null) {
      return;
    }
    const state = this.player.state;
    if (state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed') {
      const target = Math.max(0, positionMs);
      this.player.seek(target, media.SeekMode.SEEK_CLOSEST);
      this.publish(this.snapshot(this.state.playing, false, false, '', target, this.state.durationMs));
    }
  }

  private async stopAudio(): Promise<void> {
    this.pendingPlay = false;
    this.pendingPause = false;
    const player = this.player;
    if (player !== null) {
      const state = player.state;
      if (state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed') {
        try {
          await player.stop();
        } catch {
        }
      }
    }
    this.publish(this.snapshot(false, false, true, '', 0, 0));
  }

  private setVolume(value: number): void {
    const volume = Math.max(0, Math.min(1, value));
    this.desiredVolume = volume;
    if (this.player !== null) {
      const state = this.player.state;
      if (state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed') {
        try {
          this.player.setVolume(volume);
        } catch {
        }
      }
    }
    this.publish(this.snapshot(this.state.playing, this.state.buffering, this.state.completed,
      this.state.error, this.state.positionMs, this.state.durationMs));
  }

  /** Flutter 发来的 volume 是 0..1；保留防御性夹取，避免 AVPlayer 抛非法参数。 */
  private settledVolume(value: number): number {
    return Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : this.desiredVolume;
  }

  private async disposeAudio(): Promise<void> {
    this.generation += 1;
    this.pendingPlay = false;
    this.pendingPause = false;
    this.releasePlayer();
    this.publish(this.snapshot(false, false, false, '', 0, 0));
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'RhineAudioPlugin method=%{public}s', call.method);
    try {
      switch (call.method) {
        case 'prepare': {
          const url = (call.argument('url') as string) ?? '';
          const generation = Number(call.argument('generation') ?? 0);
          this.prepareAudio(url, generation).then(() => {
            result.success(this.state);
          }).catch((error: Object) => {
            result.error('prepare_failed', `${error}`, null);
          });
          return;
        }
        case 'play': {
          const generation = Number(call.argument('generation') ?? 0);
          this.playAudio(generation).then(() => {
            result.success(this.state);
          }).catch((error: Object) => {
            this.fail(generation, `播放失败：${error}`);
            result.success(this.state);
          });
          return;
        }
        case 'pause': {
          const generation = Number(call.argument('generation') ?? 0);
          this.pauseAudio(generation).then(() => {
            result.success(this.state);
          }).catch((error: Object) => {
            result.error('pause_failed', `${error}`, null);
          });
          return;
        }
        case 'seekTo': {
          const position = Number(call.argument('positionMs') ?? 0);
          const generation = Number(call.argument('generation') ?? 0);
          this.seekAudio(position, generation);
          result.success(this.state);
          return;
        }
        case 'stop':
          this.stopAudio().then(() => {
            result.success(this.state);
          }).catch((error: Object) => {
            result.error('stop_failed', `${error}`, null);
          });
          return;
        case 'dispose':
          this.disposeAudio().then(() => {
            result.success(this.state);
          }).catch((error: Object) => {
            result.error('dispose_failed', `${error}`, null);
          });
          return;
        case 'getState':
          result.success(this.state);
          return;
        case 'setVolume': {
          const fraction = Number(call.argument('fraction') ?? call.argument('volume') ?? 1);
          this.setVolume(this.settledVolume(fraction));
          result.success(this.state);
          return;
        }
        case 'configureEngine':
          result.success({
            engine: 'androidManaged',
            active: true,
            lowLatency: false,
            sessionId: 1,
            error: '',
          });
          return;
        case 'apply':
          result.success({
            sessionId: 1,
            applied: [],
            skipped: ['HarmonyOS 暂不支持高级音效'],
            message: 'HarmonyOS 使用系统 AVPlayer 音频链路',
          });
          return;
        case 'release':
          result.success(null);
          return;
        case 'audioSessionId':
          result.success(1);
          return;
        default:
          result.notImplemented();
          return;
      }
    } catch (error) {
      result.error('audio_platform_error', `${error}`, null);
    }
  }
}
