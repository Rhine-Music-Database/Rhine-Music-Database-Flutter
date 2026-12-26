import UIAbility from '@ohos.app.ability.UIAbility';
import Want from '@ohos.app.ability.Want';
import common from '@ohos.app.ability.common';
import { BusinessError } from '@kit.BasicServicesKit';
import bundleManager from '@ohos.bundle.bundleManager';
import data_preferences from '@ohos.data.preferences';
import fs from '@ohos.file.fs';
import hilog from '@ohos.hilog';
import {
  AbilityAware,
  AbilityPluginBinding,
  EventChannel,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { LOG_DOMAIN, LOG_TAG } from '../common/QtAppConstants';
import RhineNodeHost from './RhineNodeHost';
import { PluginReply } from './RhineNodeHost';
import RhineMediaSessionHost, {
  MediaActionStream,
  MediaSessionUpdate,
} from './RhineMediaSessionHost';

const LAUNCH_CHANNEL = 'rhine.music/launch';
const PLATFORM_CHANNEL = 'rhine.music/ohos_platform';
const SETTINGS_CHANNEL = 'rhine.music.database/basic_settings';
const PLUGIN_CHANNEL = 'rhine.music/plugin_bridge';
const MEDIA_SESSION_CHANNEL = 'rhine.music.database/media_session';
const FLUTTER_PREFERENCES = 'FlutterSharedPreferences';
const MODE_KEY = 'flutter.rhine.mode';
const SETTINGS_PREFERENCE_NAME = 'rhine_basic_settings';
const QT_MODE_FILE = 'rhine-mode';
const MEDIA_SESSION_EVENT_CHANNEL = 'rhine.music.database/media_session/events';

interface PackageInfoResult {
  packageName: string;
  versionName: string;
  versionCode: number;
  debuggable: boolean;
}

function packageInfo(): PackageInfoResult {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION,
    );
    return {
      packageName: info.name,
      versionName: info.versionName,
      versionCode: info.versionCode,
      debuggable: info.appInfo.debug,
    };
  } catch (error) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'bundle info failed: %{public}s', `${error}`);
    return {
      packageName: 'rhine.music.database',
      versionName: '',
      versionCode: 0,
      debuggable: true,
    };
  }
}

export default class RhinePlatformPlugin implements FlutterPlugin, AbilityAware {
  private binding: FlutterPluginBinding | null = null;
  private ability: UIAbility | null = null;
  private appContext: common.ApplicationContext;
  private nodeHost: RhineNodeHost;
  private mediaStream: MediaActionStream = new MediaActionStream();
  private mediaHost: RhineMediaSessionHost | null = null;

  constructor(appContext: common.ApplicationContext) {
    this.appContext = appContext;
    this.nodeHost = new RhineNodeHost(appContext);
  }

  getUniqueClassName(): string {
    return 'RhinePlatformPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.binding = binding;
    this.appContext = binding.getApplicationContext() as common.ApplicationContext;
    const messenger = binding.getBinaryMessenger();
    new MethodChannel(messenger, LAUNCH_CHANNEL).setMethodCallHandler(this);
    new MethodChannel(messenger, PLATFORM_CHANNEL).setMethodCallHandler(this);
    new MethodChannel(messenger, SETTINGS_CHANNEL).setMethodCallHandler(this);
    new MethodChannel(messenger, PLUGIN_CHANNEL).setMethodCallHandler(this);
    new MethodChannel(messenger, MEDIA_SESSION_CHANNEL).setMethodCallHandler(this);
    new EventChannel(messenger, MEDIA_SESSION_EVENT_CHANNEL).setStreamHandler(this.mediaStream);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    const messenger = binding.getBinaryMessenger();
    new MethodChannel(messenger, LAUNCH_CHANNEL).setMethodCallHandler(null);
    new MethodChannel(messenger, PLATFORM_CHANNEL).setMethodCallHandler(null);
    new MethodChannel(messenger, SETTINGS_CHANNEL).setMethodCallHandler(null);
    new MethodChannel(messenger, PLUGIN_CHANNEL).setMethodCallHandler(null);
    new MethodChannel(messenger, MEDIA_SESSION_CHANNEL).setMethodCallHandler(null);
    this.mediaStream.clear();
    this.mediaHost?.dispose().catch(() => {});
    this.mediaHost = null;
    this.binding = null;
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    this.ability = binding.getAbility();
  }

  onDetachedFromAbility(): void {
    this.ability = null;
  }

  private preferences(name: string): data_preferences.Preferences {
    return data_preferences.getPreferencesSync(this.appContext, { name: name });
  }

  private ensureMediaHost(): RhineMediaSessionHost {
    if (this.mediaHost === null) {
      const ability = this.ability;
      if (ability === null) {
        throw new Error('Flutter ability is unavailable');
      }
      this.mediaHost = new RhineMediaSessionHost(ability.context, this.mediaStream);
    }
    return this.mediaHost;
  }

  private readMode(): string {
    try {
      const value = this.preferences(FLUTTER_PREFERENCES).getSync(MODE_KEY, '') as string;
      return value === '' ? 'missing' : value;
    } catch {
      return 'missing';
    }
  }

  private writeMode(mode: string): boolean {
    if (mode !== 'full' && mode !== 'lite') return false;
    try {
      const prefs = this.preferences(FLUTTER_PREFERENCES);
      prefs.putSync(MODE_KEY, mode);
      prefs.flushSync();
      return prefs.getSync(MODE_KEY, '') === mode;
    } catch {
      return false;
    }
  }

  /**
   * Qt 与 Flutter 在同一进程里切换 Ability，Qt 的 QSettings 在 HarmonyOS 上落到
   * 独立的 preferences 子目录；模式切换必须由两个 UI 共读写同一个值。Qt 在进入
   * FullMode 前读取这个文件，切回 Lite 时写这个文件并退出；下一次 EntryAbility
   * 启动会回填到 FlutterSharedPreferences，避免两套偏好形成“重启又回 FullMode”。
   */
  private syncModeFromQt(): string {
    try {
      const path = `${this.appContext.filesDir}/${QT_MODE_FILE}`;
      const mode = fs.readTextSync(path).trim();
      if (mode === 'full' || mode === 'lite') {
        if (this.writeMode(mode)) {
          fs.unlinkSync(path);
          return mode;
        }
      }
    } catch {
      // 首次启动或 Qt 尚未切回 Lite 时没有该文件。
    }
    return this.readMode();
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    try {
      switch (call.method) {
        case 'start': {
          const mode = call.args as string;
          if (mode !== 'full' && mode !== 'lite') {
            result.error('invalid-mode', 'Unknown app mode', null);
            return;
          }
          if (!this.writeMode(mode)) {
            result.error('write-failed', 'Could not save app mode', null);
            return;
          }
          if (mode === 'full') {
            const ability = this.ability;
            if (ability === null) {
              result.error('no-ability', 'Flutter ability is unavailable', null);
              return;
            }
            const want: Want = {
              bundleName: ability.context.abilityInfo.bundleName,
              abilityName: 'QAbility',
              parameters: { mode: 'full' },
            };
            ability.context.startAbility(want).then(() => {
              ability.context.terminateSelf().catch((error: BusinessError) => {
                hilog.warn(LOG_DOMAIN, LOG_TAG, 'EntryAbility terminateSelf after FullMode launch failed: %{public}s',
                  error.message);
              });
              result.success(null);
            }).catch((error: BusinessError) => {
              result.error('launch-failed', error.message, null);
            });
            return;
          }
          result.success(null);
          return;
        }
        case 'exit': {
          const ability = this.ability;
          result.success(null);
          if (ability !== null) {
            ability.context.terminateSelf().catch((error: BusinessError) => {
              hilog.warn(LOG_DOMAIN, LOG_TAG, 'terminateSelf failed: %{public}s', error.message);
            });
          }
          return;
        }
        case 'read':
          result.success(this.syncModeFromQt());
          return;
        case 'write':
          result.success(this.writeMode(call.args as string));
          return;
        case 'packageInfo':
          result.success(packageInfo());
          return;
        case 'pluginDir':
          this.nodeHost.ensureStarted().then(() => {
            hilog.info(LOG_DOMAIN, LOG_TAG, 'pluginDir ensuring started, status=%{public}s',
              JSON.stringify(this.nodeHost.status()));
            result.success(`${this.appContext.filesDir}/plugins`);
          }).catch((error: Object) => {
            hilog.warn(LOG_DOMAIN, LOG_TAG, 'pluginDir ensureStarted failed: %{public}s', `${error}`);
            result.success(`${this.appContext.filesDir}/plugins`);
          });
          return;
        case 'openUrl': {
          const url = (call.argument('url') as string) ?? '';
          if (url === '') {
            result.error('bad_args', 'openUrl requires url', null);
            return;
          }
          const ability = this.ability;
          if (ability === null) {
            result.success(false);
            return;
          }
          ability.context.openLink(url).then(() => {
            result.success(true);
          }).catch((error: BusinessError) => {
            hilog.warn(LOG_DOMAIN, LOG_TAG, 'openUrl failed: %{public}s', error.message);
            result.success(false);
          });
          return;
        }
        case 'all': {
          const out: Record<string, string> = {};
          try {
            const values = this.preferences(SETTINGS_PREFERENCE_NAME).getAllSync() as Record<string, Object>;
            for (const key of Object.keys(values)) {
              const value = values[key];
              if (typeof value === 'string') out[key] = value;
            }
          } catch {
            // Return empty on unreadable preferences, matching the Dart port.
          }
          result.success(out);
          return;
        }
        case 'remove': {
          const key = (call.argument('key') as string) ?? '';
          if (key !== '') {
            const prefs = this.preferences(SETTINGS_PREFERENCE_NAME);
            prefs.deleteSync(key);
            prefs.flushSync();
          }
          result.success(null);
          return;
        }
        case 'adoptPending': {
          // Keep framework's pending mode synchronized with stored mode.
          result.success(null);
          return;
        }
        case 'status':
          this.nodeHost.ensureStarted().then(() => {
            result.success(this.nodeHost.status());
          }).catch((error: Object) => {
            result.error('plugin_runtime_failed', `${error}`, null);
          });
          return;
        case 'restart':
          this.nodeHost.restart();
          result.success(null);
          return;
        case 'request': {
          const provider = (call.argument('provider') as string) ?? '';
          const operation = (call.argument('operation') as string) ?? '';
          const args = (call.argument('args') as Object | null) ?? null;
          const cookies = (call.argument('cookies') as Record<string, Object>) ?? {};
          const environment = (call.argument('environment') as Record<string, string>) ?? {};
          const responseSecretKeys =
            (call.argument('responseSecretKeys') as string[]) ?? [];
          this.nodeHost.request(
            provider,
            operation,
            args,
            cookies,
            environment,
            responseSecretKeys,
          ).then((reply: PluginReply) => {
            result.success(reply);
          }).catch((error: Object) => {
            result.error('plugin_request_failed', `${error}`, null);
          });
          return;
        }
        case 'filesDir':
          result.success(this.appContext.filesDir);
          return;
        case 'ensureStarted':
          this.ensureMediaHost().ensureStarted().then((started: boolean) => {
            result.success(started);
          }).catch((error: Object) => {
            hilog.warn(LOG_DOMAIN, LOG_TAG, 'media ensureStarted failed: %{public}s', `${error}`);
            result.success(false);
          });
          return;
        case 'update':
          const update: MediaSessionUpdate = {
            playing: call.argument('playing') === true,
            positionMs: Number(call.argument('positionMs') ?? 0),
            durationMs: Number(call.argument('durationMs') ?? 0),
            title: call.argument('title'),
            artist: call.argument('artist'),
            album: call.argument('album'),
            coverPath: call.argument('coverPath'),
            volume: Number(call.argument('volume') ?? 1),
            loopStatus: (call.argument('loopStatus') as string) ?? 'Playlist',
            shuffle: call.argument('shuffle') === true,
          };
          this.ensureMediaHost().update(update).then(() => {
            result.success(null);
          }).catch((error: Object) => {
            hilog.warn(LOG_DOMAIN, LOG_TAG, 'media update failed: %{public}s', `${error}`);
            result.success(null);
          });
          return;
        case 'stop':
          if (this.mediaHost === null) {
            result.success(null);
          } else {
            this.mediaHost.stop().then(() => {
              result.success(null);
            }).catch((error: Object) => {
              hilog.warn(LOG_DOMAIN, LOG_TAG, 'media stop failed: %{public}s', `${error}`);
              result.success(null);
            });
          }
          return;
        case 'dispose':
          if (this.mediaHost === null) {
            result.success(null);
          } else {
            const host = this.mediaHost;
            this.mediaHost = null;
            host.dispose().then(() => {
              result.success(null);
            }).catch((error: Object) => {
              hilog.warn(LOG_DOMAIN, LOG_TAG, 'media dispose failed: %{public}s', `${error}`);
              result.success(null);
            });
          }
          return;
        case 'apply':
          result.success(null);
          return;
        case 'cacheDir':
          result.success(this.appContext.cacheDir);
          return;
        default:
          result.notImplemented();
          return;
      }
    } catch (error) {
      result.error('ohos_platform_error', `${error}`, null);
    }
  }
}
