import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import Want from '@ohos.app.ability.Want';
import Window from '@ohos.window';
import hilog from '@ohos.hilog';
import { LOG_DOMAIN, LOG_TAG } from '../common/QtAppConstants';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import RhinePlatformPlugin from '../plugins/RhinePlatformPlugin';
import RhineAudioPlugin from '../plugins/RhineAudioPlugin';
import {
  applyRotationPolicy,
  readPersistedMode,
  routeEntryToFullMode,
} from '../common/AppMode';

export default class EntryAbility extends FlutterAbility {
  private redirectedToFull = false;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    // FullMode 由 QAbility 承载。桌面图标再次启动 EntryAbility 时，若先进
    // Flutter 再等 Dart 回传，旧 Flutter 窗口会在前台闪一下并盖住 Qt。
    // 原生入口在创建 Flutter engine 前直接交给单实例 QAbility。
    if (!this.redirectedToFull &&
      readPersistedMode(this.context.getApplicationContext()) === 'full') {
      this.redirectedToFull = true;
      return;
    }
    super.onCreate(want, launchParam);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (readPersistedMode(this.context.getApplicationContext()) === 'full') {
      this.redirectedToFull = true;
      routeEntryToFullMode(this.context, this.context.abilityInfo.bundleName);
      return;
    }
    super.onNewWant(want, launchParam);
  }

  onWindowStageCreate(windowStage: Window.WindowStage) {
    if (this.redirectedToFull) {
      // 在 Ability 已进入窗口阶段后再发起同进程 Ability 跳转，系统才会稳定受理；
      // 这里不加载 Flutter 内容，因此桌面二次点击时不会先闪出黑屏/模式页。
      try {
        windowStage.getMainWindowSync().setWindowBackgroundColor('#101914');
      } catch (error) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'EntryAbility redirect window background failed: %{public}s', `${error}`);
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility window stage: redirecting to QAbility');
      routeEntryToFullMode(this.context, this.context.abilityInfo.bundleName);
      return;
    }
    applyRotationPolicy(windowStage);
    super.onWindowStageCreate(windowStage);
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    GeneratedPluginRegistrant.registerWith(flutterEngine);
    flutterEngine.getPlugins()?.add(new RhinePlatformPlugin(this.context.getApplicationContext()));
    flutterEngine.getPlugins()?.add(new RhineAudioPlugin());
  }
}
