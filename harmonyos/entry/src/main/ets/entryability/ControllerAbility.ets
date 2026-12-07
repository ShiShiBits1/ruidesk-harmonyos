import { UIAbility } from '@kit.AbilityKit';
import { KeyboardAvoidMode, uiMaterial, window } from '@kit.ArkUI';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ffiGetOption, ffiInit, ffiSetCallbacks } from '../ohos_ffi';
import { globalEvents, parseEvent } from '../model/RdeskEvents';
import { applyLanguage, applyTheme, OPT_APP_LANGUAGE, OPT_APP_THEME } from '../model/AppAppearance';
import { screenShareSession } from '../model/ScreenShareSession';
import { OPT_CLIPBOARD_SYNC, sessionPreferenceEnabled } from '../model/SessionSettings';

const LOG_DOMAIN = 0x5253;
const TAG = 'DeskLinkAbility';

export default class ControllerAbility extends UIAbility {
  private landscape: boolean = false;
  private mainWindow: window.Window | undefined = undefined;

  private readonly onResize = (size: window.Size): void => {
    const landscape = size.width > size.height;
    if (this.mainWindow === undefined || deviceInfo.deviceType === '2in1' || landscape === this.landscape) {
      return;
    }
    this.landscape = landscape;
    this.mainWindow.setWindowSystemBarEnable(landscape ? [] : ['status', 'navigation'])
      .catch((error: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'update system bars: %{public}d', error.code);
      });
  };

  private readonly writeClipboard = (text: string): void => {
    if (!sessionPreferenceEnabled(OPT_CLIPBOARD_SYNC)) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'write pasteboard: %{public}d', (error as BusinessError).code);
    }
  };

  onWindowStageCreate(stage: window.WindowStage): void {
    const ready = this.initializeCore();
    AppStorage.setOrCreate('rustdeskCoreReady', ready);
    if (ready) {
      globalEvents.subscribeClipboard(this.writeClipboard);
      screenShareSession.attach(this.context);
    }

    stage.loadContent('pages/Index', (error: BusinessError) => {
      if (error.code !== 0) {
        hilog.error(LOG_DOMAIN, TAG, 'load home page: %{public}d', error.code);
        return;
      }
      const mainWindow = stage.getMainWindowSync();
      this.mainWindow = mainWindow;
      try {
        hilog.info(LOG_DOMAIN, TAG, 'immersive material: state=%{public}d supported=%{public}s level=%{public}d',
          uiMaterial.getMaterialInfo().state, uiMaterial.isImmersiveMaterialSupported().toString(),
          uiMaterial.getGlobalMaterialLevel());
      } catch (error) {
        hilog.warn(LOG_DOMAIN, TAG, 'query immersive material: %{public}d', (error as BusinessError).code);
      }
      if (ready) {
        this.restoreAppearance();
      }
      mainWindow.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      mainWindow.on('windowSizeChange', this.onResize);
      const rect = mainWindow.getWindowProperties().windowRect;
      this.onResize({ width: rect.width, height: rect.height });
    });
  }

  onWindowStageDestroy(): void {
    this.mainWindow?.off('windowSizeChange', this.onResize);
    this.mainWindow = undefined;
    this.landscape = false;
    globalEvents.unsubscribeClipboard(this.writeClipboard);
    screenShareSession.detach();
  }

  private restoreAppearance(): void {
    try {
      const theme = ffiGetOption(OPT_APP_THEME);
      const language = ffiGetOption(OPT_APP_LANGUAGE);
      if (theme.length > 0) {
        applyTheme(this.context, theme);
      }
      if (language !== '' && language !== 'system') {
        applyLanguage(this.context, language);
      }
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'restore appearance: %{public}d', (error as BusinessError).code);
    }
  }

  private initializeCore(): boolean {
    const filesDir = this.context.filesDir;
    const home = `${filesDir}/home`;
    try {
      if (!fileIo.accessSync(home)) {
        fileIo.mkdirSync(home, true);
      }
    } catch (error) {
      hilog.error(LOG_DOMAIN, TAG, 'prepare core settings directory: %{public}d',
        (error as BusinessError).code);
      return false;
    }
    return ffiInit(home, filesDir, '') === 0 && ffiSetCallbacks((json: string) => {
      globalEvents.dispatch(parseEvent(json));
    }, (text: string) => {
      globalEvents.dispatchClipboard(text);
    }) === 0;
  }
}
