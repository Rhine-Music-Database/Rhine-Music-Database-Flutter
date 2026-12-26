import common from '@ohos.app.ability.common';
import data_preferences from '@ohos.data.preferences';
import fs from '@ohos.file.fs';
import { BusinessError } from '@kit.BasicServicesKit';
import Want from '@ohos.app.ability.Want';
import window from '@ohos.window';
import hilog from '@ohos.hilog';
import { LOG_DOMAIN, LOG_TAG } from './QtAppConstants';

export const ENTRY_ABILITY = 'EntryAbility';
export const FULL_ABILITY = 'QAbility';
export const FLUTTER_PREFERENCES = 'FlutterSharedPreferences';
export const MODE_KEY = 'flutter.rhine.mode';
export const QT_MODE_FILE = 'rhine-mode';
export const APP_NAME = 'RHINE MUSIC DATABASE';
export const ROTATION_POLICY = window.Orientation.AUTO_ROTATION_UNSPECIFIED;
export const FULL_READY_KEY = 'rhineFullModeReady';

function preferences(context: common.Context): data_preferences.Preferences {
  return data_preferences.getPreferencesSync(context, { name: FLUTTER_PREFERENCES });
}

/**
 * ArkTS 入口在创建 Flutter 窗口之前就知道该落在哪个 Ability。
 * Qt 切回 Lite 时只会写 filesDir/rhine-mode；这里先吸收握手文件，再读
 * FlutterSharedPreferences。读取失败按 missing 处理，让模式选择页正常出现。
 */
export function readPersistedMode(context: common.Context): string {
  try {
    const handshake = `${context.filesDir}/${QT_MODE_FILE}`;
    if (fs.accessSync(handshake)) {
      const value = fs.readTextSync(handshake).trim();
      if (value === 'full' || value === 'lite') {
        const prefs = preferences(context);
        prefs.putSync(MODE_KEY, value);
        prefs.flushSync();
        fs.unlinkSync(handshake);
        return value;
      }
    }
  } catch (error) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'read OHOS mode handshake failed: %{public}s', `${error}`);
  }
  try {
    const value = preferences(context).getSync(MODE_KEY, '') as string;
    hilog.info(LOG_DOMAIN, LOG_TAG, 'read OHOS persisted mode: %{public}s', value || 'missing');
    return value === 'full' || value === 'lite' ? value : 'missing';
  } catch (error) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'read OHOS mode preference failed: %{public}s', `${error}`);
    return 'missing';
  }
}

export function fullModeWant(bundleName: string): Want {
  return {
    bundleName: bundleName,
    abilityName: FULL_ABILITY,
    parameters: { mode: 'full' },
  };
}

export function markFullModeReady(): void {
  AppStorage.setOrCreate(FULL_READY_KEY, true);
}

export function routeEntryToFullMode(context: common.UIAbilityContext, bundleName: string): void {
  AppStorage.setOrCreate(FULL_READY_KEY, false);
  hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility start QAbility for full mode');
  // 避免在 onWindowStageCreate 的同步栈内发起跨 Ability 请求：该阶段部分 OHOS
  // 设备会受理 Promise 却静默丢弃请求；只需一帧让窗口阶段完成即可，不能
  // 拖到入口窗口已经稳定显示后再切，否则 FullMode 重开时会出现可见闪窗。
  setTimeout(() => {
    context.startAbility(fullModeWant(bundleName)).then(() => {
    // startAbility 受理的是请求，QAbility 仍在同进程异步创建；等 QAbility 真正进入
    // onNewWant/onCreate 并置就绪位后再结束入口任务，避免把正在启动的同进程 Ability
    // 一并清理掉。removeMissionAfterTerminate 负责删掉入口 Mission。
    let attempts = 0;
    const timer = setInterval(() => {
      attempts++;
      if (AppStorage.get<boolean>(FULL_READY_KEY) === true) {
        clearInterval(timer);
        setTimeout(() => {
          context.terminateSelf().catch((error: BusinessError) => {
            hilog.warn(LOG_DOMAIN, LOG_TAG, 'EntryAbility terminateSelf failed: %{public}s', error.message);
          });
        }, 16);
        return;
      }
      if (attempts >= 24) {
        clearInterval(timer);
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'EntryAbility QAbility readiness timeout');
      }
    }, 250);
    }).catch((error: BusinessError) => {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'EntryAbility start QAbility failed: code=%{public}d message=%{public}s',
        error.code, error.message);
    });
  }, 16);
}

export function applyRotationPolicy(windowStage: window.WindowStage, darkContent: boolean = false): void {
  try {
    const mainWindow = windowStage.getMainWindowSync();
    mainWindow.setPreferredOrientation(ROTATION_POLICY).catch((error: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setPreferredOrientation failed: %{public}s', error.message);
    });
    // HarmonyOS 默认把内容区裁剪到避让区内，Qt 与 Flutter 安全区还会各自
    // 再扣除一次底部/顶部 inset，形成双份留白。这里只扩展布局范围，系统
    // 栏仍然可见，由应用 UI 自己处理安全区。
    mainWindow.setWindowLayoutFullScreen(true).catch((error: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setWindowLayoutFullScreen failed: %{public}s', error.message);
    });
    mainWindow.setWindowSystemBarProperties({
      statusBarColor: '#00000000',
      statusBarContentColor: darkContent ? '#FFFFFFFF' : '#E5000000',
      isStatusBarLightIcon: darkContent,
      navigationBarColor: '#00000000',
      navigationBarContentColor: darkContent ? '#FFFFFFFF' : '#E5000000',
      isNavigationBarLightIcon: darkContent,
    }).catch((error: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setWindowSystemBarProperties failed: %{public}s', error.message);
    });
  } catch (error) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'window orientation setup failed: %{public}s', `${error}`);
  }
}
