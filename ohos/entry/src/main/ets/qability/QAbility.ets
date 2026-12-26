import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import QAbilityStage from '../qabilitystage/QAbilityStage';
import UIAbility from '@ohos.app.ability.UIAbility';
import Want from '@ohos.app.ability.Want';
import Window from '@ohos.window'
import { BusinessError } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';
import qpa from 'libqohos.so';
import {LOG_DOMAIN, LOG_TAG} from '../common/QtAppConstants';
import { APP_NAME, applyRotationPolicy, markFullModeReady } from '../common/AppMode';

export default class QAbility extends UIAbility {

  private localStorage: LocalStorage | null = null;
  private windowStage: Window.WindowStage | null = null;
  private stageEventBound = false;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam) {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onCreate(): want.parameters: ' + JSON.stringify(want.parameters));
    AppStorage.setOrCreate('qohosAbility', this);
    markFullModeReady();
    this.context.setMissionLabel(APP_NAME).catch((error: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'QAbility setMissionLabel failed: %{public}s', error.message);
    });
    QAbilityStage.initQtAppContextIfNeeded(this.context.getApplicationContext());
    qpa.handleAbilityOnCreate(this, want, launchParam);
  }

  onDestroy(): void | Promise<void> {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onDestroy()');
    return qpa.handleAbilityOnDestroy(this);
  }

  onPrepareToTerminate(): boolean {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onPrepareToTerminate()');
    return qpa.handleAbilityOnPrepareToTerminate(this);
  }

  onPrepareToTerminateAsync(): Promise<boolean> {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onPrepareToTerminateAsync()');
    return qpa.handleAbilityOnPrepareToTerminateAsync(this);
  }

  onWindowStageCreate(windowStage: Window.WindowStage) {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onWindowStageCreate(): this.launchWant.parameters: ' + JSON.stringify(this.launchWant.parameters));
    this.windowStage = windowStage;
    this.bindStageEvents(windowStage);
    applyRotationPolicy(windowStage, true);
    qpa.handleAbilityOnWindowStageCreate(this, windowStage);
  }

  onWindowStageRestore(windowStage: Window.WindowStage): void {
    this.windowStage = windowStage;
    this.bindStageEvents(windowStage);
    applyRotationPolicy(windowStage, true);
    qpa.handleAbilityOnWindowStageRestore(this, windowStage);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onNewWant(): want.parameters: ' + JSON.stringify(want.parameters));
    markFullModeReady();
    if (this.windowStage !== null) {
      applyRotationPolicy(this.windowStage, true);
      // HarmonyOS 的转场结束会短暂恢复默认系统栏；转场完成后补一次，防止
      // 回桌面重开 2~3 秒后顶部/底部突然露出白色系统栏。
      setTimeout(() => {
        if (this.windowStage !== null) {
          applyRotationPolicy(this.windowStage, true);
        }
      }, 3000);
    }
    qpa.handleAbilityOnNewWant(this, want, launchParam);
  }

  onForeground() {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onForeground()');
    if (this.windowStage !== null) {
      applyRotationPolicy(this.windowStage, true);
    }
    qpa.handleAbilityOnForeground(this);
  }

  onBackground() {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onBackground()');
    qpa.handleAbilityOnBackground(this);
  }

  onWindowStageDestroy() {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'QAbility::onStageDestroy()');
    qpa.handleAbilityOnWindowStageDestroy(this);
  }

  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult | Promise<AbilityConstant.OnContinueResult> {
    return qpa.handleAbilityOnContinue(this, wantParam);
  }

  private bindStageEvents(windowStage: Window.WindowStage): void {
    if (this.stageEventBound) {
      return;
    }
    this.stageEventBound = true;
    try {
      windowStage.on('windowStageEvent', (event: Window.WindowStageEventType) => {
        if (event === Window.WindowStageEventType.ACTIVE ||
          event === Window.WindowStageEventType.RESUMED ||
          event === Window.WindowStageEventType.SHOWN) {
          applyRotationPolicy(windowStage, true);
        }
      });
    } catch (error) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'QAbility windowStageEvent bind failed: %{public}s', `${error}`);
    }
  }
}
