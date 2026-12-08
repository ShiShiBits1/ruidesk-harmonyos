import { display, promptAction } from '@kit.ArkUI';
import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { notificationManager } from '@kit.NotificationKit';
import { globalEvents, RdeskEvent } from '../model/RdeskEvents';
import { evBool, evNum, evStr, parseJsonArray } from '../model/Utils';
import { ffiCaptureSetMaxFps, ffiCaptureStart, ffiCaptureStop, ffiGetClients, ffiGetOption, ffiGetServerId,
  ffiInputInjectionStatus, ffiRequestInputInjection, ffiServerAuthorize, ffiServerCloseConnection,
  ffiServerStart, ffiServerStartService, ffiServerStopService, ffiServerSwitchPermission, ffiSetOption } from '../ohos_ffi';

const LOG_DOMAIN = 0x5253;
const TAG = 'DeskLinkShare';
const SYSTEM_DEVICE_CONTROL = deviceInfo.deviceType === deviceInfo.DeviceTypes.TYPE_2IN1;
const INPUT_DEVICE_NOT_SUPPORTED = 801;
const INPUT_AUTHORIZING = 1;
const INPUT_AUTHORIZED = 2;
const INPUT_REQUEST_IN_PROGRESS = 3900005;
const INPUT_ALREADY_AUTHORIZED = 3900007;
const IDLE_CAPTURE_FPS = 4;
const BACKGROUND_CAPTURE_FPS = 8;
const FOREGROUND_CAPTURE_FPS = 30;
const DISABLED_BY_DEFAULT = ['enable-keyboard', 'enable-clipboard', 'enable-file-transfer', 'enable-camera',
  'enable-terminal', 'enable-tunnel', 'enable-remote-restart', 'enable-audio'];

export class Viewer {
  id: number = 0;
  name: string = '';
  approved: boolean = false;
}

export class ScreenShareState {
  starting: boolean = false;
  sharing: boolean = false;
  rotatingCapture: boolean = false;
  deviceId: string = '';
  status: Resource = $r('app.string.share_confirm_each');
  viewers: Viewer[] = [];
  controlledViewers: number[] = [];
  requestingControlFor: number = 0;
  controlAvailable: boolean = SYSTEM_DEVICE_CONTROL;
  pendingCount: number = 0;
}

class ScreenShareSession {
  private readonly state = new ScreenShareState();
  private context: common.UIAbilityContext | undefined = undefined;
  private attempt: number = 0;
  private backgroundRunning: boolean = false;
  private captureRequested: boolean = false;
  private foreground: boolean = true;
  private captureFps: number = 0;
  private captureRotation: number = -1;
  private captureFollowsRotation: boolean = false;
  private pendingRotation: number = -1;
  private releaseTimer: number = -1;
  private rotationStopSeen: boolean = false;
  private rotationReleaseSeen: boolean = false;
  private readonly onDisplayChange = (): void => {
    if (!this.state.sharing || this.state.rotatingCapture || this.captureFollowsRotation) {
      return;
    }
    if (this.pendingRotation !== -1) {
      clearTimeout(this.pendingRotation);
    }
    this.pendingRotation = setTimeout(() => {
      this.pendingRotation = -1;
      this.rotateCapture();
    }, 350);
  };
  private readonly onEvent = (event: RdeskEvent): void => {
    if (event.name === 'server_capture_state') {
      const state = event.num('state');
      if (state === 0) {
        this.captureFollowsRotation = event.bool('follows_rotation');
      }
      this.captureState(state);
    } else if (event.name === 'cm_add_connection' || event.name === 'cm_remove_connection') {
      this.refreshViewers();
    } else if (event.name === 'server_input_authorized') {
      this.onInputAuthorization(event.num('status'));
      this.publish();
    }
  };

  attach(context: common.UIAbilityContext): void {
    if (this.context) {
      return;
    }
    this.context = context;
    globalEvents.subscribe(this.onEvent);
    try {
      display.on('change', this.onDisplayChange);
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'observe display changes: %{public}d', (error as BusinessError).code);
    }
    this.publish();
  }

  detach(): void {
    if (!this.context) {
      return;
    }
    globalEvents.unsubscribe(this.onEvent);
    try {
      display.off('change', this.onDisplayChange);
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'remove display observer: %{public}d', (error as BusinessError).code);
    }
    this.stop();
    this.context = undefined;
  }

  setForeground(foreground: boolean): void {
    this.foreground = foreground;
    this.updateCaptureFps();
  }

  private updateCaptureFps(): void {
    if (!this.state.sharing || this.state.rotatingCapture) {
      return;
    }
    const hasViewer = this.state.viewers.some((viewer: Viewer) => viewer.approved);
    const fps = hasViewer ? (this.foreground ? FOREGROUND_CAPTURE_FPS : BACKGROUND_CAPTURE_FPS) : IDLE_CAPTURE_FPS;
    if (fps !== this.captureFps && ffiCaptureSetMaxFps(fps) === 0) {
      this.captureFps = fps;
    }
  }

  private publish(): void {
    const next = new ScreenShareState();
    next.starting = this.state.starting;
    next.sharing = this.state.sharing;
    next.rotatingCapture = this.state.rotatingCapture;
    next.deviceId = this.state.deviceId;
    next.status = this.state.status;
    next.viewers = this.state.viewers;
    next.controlledViewers = this.state.controlledViewers;
    next.requestingControlFor = this.state.requestingControlFor;
    next.controlAvailable = this.state.controlAvailable;
    next.pendingCount = next.viewers.filter((viewer: Viewer) => !viewer.approved).length;
    AppStorage.setOrCreate('screenShareState', next);
  }

  async start(): Promise<void> {
    const context = this.context;
    if (!context || this.state.starting || this.state.sharing) {
      return;
    }
    const attempt = ++this.attempt;
    this.state.starting = true;
    this.state.status = $r('app.string.share_waiting_consent');
    this.publish();
    try {
      await notificationManager.requestEnableNotification(context);
      const agent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 2,
      });
      if (attempt !== this.attempt) {
        return;
      }
      await backgroundTaskManager.startBackgroundRunning(context,
        backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
      if (attempt !== this.attempt) {
        await backgroundTaskManager.stopBackgroundRunning(context);
        return;
      }
      this.backgroundRunning = true;
      if (ffiServerStopService() !== 0 || ffiSetOption('approve-mode', 'click') !== 0 ||
        DISABLED_BY_DEFAULT.some((key: string): boolean => ffiSetOption(key, 'N') !== 0 || ffiGetOption(key) !== 'N') ||
        ffiGetOption('approve-mode') !== 'click') {
        throw new Error('Could not configure approval and sharing permissions');
      }
      if (this.startCapture() !== 0) {
        throw new Error('Capture startup failed');
      }
    } catch (error) {
      if (attempt === this.attempt) {
        hilog.warn(LOG_DOMAIN, TAG, 'share startup failed: %{public}s', `${error}`);
        this.stop($r('app.string.share_setup_failed'));
      }
    }
  }

  private startCapture(): number {
    const screen = display.getDefaultDisplaySync();
    const width = screen.width;
    const height = screen.height;
    this.captureRotation = screen.rotation;
    this.captureFps = 0;
    this.captureRequested = true;
    if (SYSTEM_DEVICE_CONTROL || width < 64 || height < 16) {
      return ffiCaptureStart(width, height);
    }
    // The bundled core derives RGBA stride from the buffer size. Align the
    // row to 256 bytes and the frame to 4 KiB so tail padding cannot skew it.
    const captureWidth = Math.floor(width / 64) * 64;
    const scaledHeight = height * captureWidth / width;
    const captureHeight = Math.max(16, Math.min(Math.round(scaledHeight / 16), Math.floor(height / 16)) * 16);
    return ffiCaptureStart(captureWidth, captureHeight);
  }

  private rotateCapture(): void {
    if (!this.state.sharing || this.state.rotatingCapture || !this.captureRequested) {
      return;
    }
    try {
      if (display.getDefaultDisplaySync().rotation === this.captureRotation) {
        return;
      }
      this.state.rotatingCapture = true;
      this.captureRequested = false;
      this.rotationStopSeen = false;
      this.rotationReleaseSeen = false;
      this.state.status = $r('app.string.share_rotation_consent');
      this.publish();
      this.releaseTimer = setTimeout(() => {
        this.releaseTimer = -1;
        this.stop($r('app.string.share_setup_failed'));
      }, 3500);
      if (ffiCaptureStop() !== 0) {
        this.stop($r('app.string.share_setup_failed'));
      }
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'rotate capture failed: %{public}s', `${error}`);
      this.stop($r('app.string.share_setup_failed'));
    }
  }

  private onRotationRelease(state: number): void {
    if (state === 2) {
      this.rotationStopSeen = true;
    } else if (state === -1) {
      this.rotationReleaseSeen = true;
    }
    if (!this.rotationStopSeen || !this.rotationReleaseSeen) {
      return;
    }
    clearTimeout(this.releaseTimer);
    this.releaseTimer = -1;
    try {
      if (this.startCapture() !== 0) {
        this.stop($r('app.string.share_setup_failed'));
      }
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'restart capture failed: %{public}s', `${error}`);
      this.stop($r('app.string.share_setup_failed'));
    }
  }

  private captureState(state: number): void {
    // CaptureStop queues a stop event, and the pump emits -1 after releasing
    // the native handle. Both must arrive before another capture can start.
    if (this.state.rotatingCapture && !this.captureRequested) {
      this.onRotationRelease(state);
      return;
    }
    if (!this.captureRequested || state === -1) {
      return;
    }
    if (state !== 0) {
      this.stop(state === 1 ? $r('app.string.share_capture_canceled') : $r('app.string.share_capture_stopped'));
      return;
    }
    if (this.state.rotatingCapture) {
      this.state.rotatingCapture = false;
      this.state.status = $r('app.string.share_confirm_each');
      this.updateCaptureFps();
      this.publish();
      return;
    }
    if (ffiServerStart() !== 0 || ffiServerStartService() !== 0) {
      this.stop($r('app.string.share_setup_failed'));
      return;
    }
    this.state.deviceId = ffiGetServerId();
    this.state.sharing = true;
    this.state.starting = false;
    this.state.status = $r('app.string.share_confirm_each');
    this.refreshViewers();
  }

  private refreshViewers(): void {
    if (!this.state.sharing) {
      return;
    }
    const viewers: Viewer[] = [];
    for (const client of parseJsonArray(ffiGetClients())) {
      const id = evNum(client['id']);
      if (id <= 0 || evBool(client['disconnected'])) {
        continue;
      }
      if (evBool(client['is_file_transfer']) || evBool(client['is_view_camera']) ||
        evBool(client['is_terminal']) || evStr(client['port_forward'])) {
        ffiServerCloseConnection(id);
        continue;
      }
      const viewer = new Viewer();
      viewer.id = id;
      viewer.name = (evStr(client['name']) || evStr(client['peer_id'])).slice(0, 80);
      viewer.approved = evBool(client['authorized']);
      viewers.push(viewer);
    }
    this.state.viewers = viewers;
    this.updateCaptureFps();
    this.state.controlledViewers = this.state.controlledViewers.filter((id: number) =>
      viewers.some((viewer: Viewer) => viewer.id === id && viewer.approved));
    this.publish();
  }

  acceptViewer(id: number): void {
    if (!this.state.sharing || this.state.rotatingCapture ||
      !this.state.viewers.some((viewer: Viewer) => viewer.id === id && !viewer.approved)) {
      return;
    }
    if (ffiServerAuthorize(id, true) !== 0) {
      promptAction.showToast({ message: $r('app.string.share_accept_failed') });
    }
    this.refreshViewers();
  }

  closeViewer(id: number): void {
    if (ffiServerCloseConnection(id) !== 0) {
      promptAction.showToast({ message: $r('app.string.share_disconnect_failed') });
    }
    this.refreshViewers();
  }

  changeViewerControl(id: number): void {
    if (!this.state.sharing || this.state.rotatingCapture || !this.state.controlAvailable || this.state.requestingControlFor !== 0 ||
      !this.state.viewers.some((viewer: Viewer) => viewer.id === id && viewer.approved)) {
      return;
    }
    if (this.state.controlledViewers.includes(id)) {
      this.setViewerControl(id, false);
      this.publish();
      return;
    }
    if (ffiInputInjectionStatus() === INPUT_AUTHORIZED) {
      this.setViewerControl(id, true);
      this.publish();
      return;
    }

    this.state.requestingControlFor = id;
    const result = ffiRequestInputInjection();
    if (result === INPUT_ALREADY_AUTHORIZED) {
      this.onInputAuthorization(INPUT_AUTHORIZED);
    } else if (result === INPUT_DEVICE_NOT_SUPPORTED) {
      this.state.requestingControlFor = 0;
      this.state.controlAvailable = false;
    } else if (result !== 0 && result !== INPUT_REQUEST_IN_PROGRESS) {
      this.state.requestingControlFor = 0;
      hilog.warn(LOG_DOMAIN, TAG, 'request input authorization failed: %{public}d', result);
      promptAction.showToast({ message: $r('app.string.share_control_failed') });
    }
    this.publish();
  }

  private onInputAuthorization(status: number): void {
    if (status === INPUT_AUTHORIZING || !this.state.sharing) {
      return;
    }
    const id = this.state.requestingControlFor;
    this.state.requestingControlFor = 0;
    if (status === INPUT_AUTHORIZED) {
      if (id !== 0 && this.state.viewers.some((viewer: Viewer) => viewer.id === id && viewer.approved)) {
        this.setViewerControl(id, true);
      }
    } else {
      for (const viewerId of this.state.controlledViewers) {
        this.setViewerControl(viewerId, false);
      }
      if (id !== 0) {
        promptAction.showToast({ message: $r('app.string.share_view_only') });
      }
    }
  }

  private setViewerControl(id: number, enabled: boolean): void {
    if (ffiServerSwitchPermission(id, 'keyboard', enabled) !== 0) {
      promptAction.showToast({ message: $r('app.string.share_control_failed') });
      return;
    }
    this.state.controlledViewers = enabled
      ? [...this.state.controlledViewers, id] : this.state.controlledViewers.filter((viewerId: number) => viewerId !== id);
  }

  stop(status: Resource = $r('app.string.share_capture_stopped')): void {
    ++this.attempt;
    const captureRequested = this.captureRequested;
    const stopService = captureRequested || this.state.sharing || this.state.rotatingCapture;
    this.state.starting = false;
    this.state.sharing = false;
    this.state.status = status;
    this.state.rotatingCapture = false;
    this.captureRequested = false;
    if (this.pendingRotation !== -1) {
      clearTimeout(this.pendingRotation);
      this.pendingRotation = -1;
    }
    if (this.releaseTimer !== -1) {
      clearTimeout(this.releaseTimer);
      this.releaseTimer = -1;
    }
    if (stopService) {
      ffiServerStopService();
      for (const entry of parseJsonArray(ffiGetClients())) {
        const id = evNum(entry['id']);
        if (id > 0 && !evBool(entry['disconnected'])) {
          ffiServerCloseConnection(id);
        }
      }
      if (captureRequested) {
        ffiCaptureStop();
      }
    }
    this.state.viewers = [];
    this.state.controlledViewers = [];
    this.state.requestingControlFor = 0;
    this.state.deviceId = '';
    if (this.backgroundRunning && this.context) {
      this.backgroundRunning = false;
      backgroundTaskManager.stopBackgroundRunning(this.context).catch((error: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'stop share task: %{public}d', error.code);
      });
    }
    this.publish();
  }
}

export const screenShareSession = new ScreenShareSession();
