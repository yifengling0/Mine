import { UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ImmersiveWindow } from './ImmersiveWindow';
import { DesktopWindowHost } from '../launcher/DesktopWindowHost';
import { GuestLaunchRequest } from '../launcher/RuntimeProbe';

export default class DesktopAbility extends UIAbility {
  private storage: LocalStorage = new LocalStorage();
  private immersiveWindow: ImmersiveWindow = new ImmersiveWindow(true);
  private stage: window.WindowStage | undefined;
  private host: window.Window | undefined;
  private avoidAreaChanged = (): void => {
    this.storage.setOrCreate('desktopOutputRevision', (this.storage.get<number>('desktopOutputRevision') ?? 0) + 1);
  };
  private stageChanged = (event: window.WindowStageEventType): void => {
    if (event === window.WindowStageEventType.SHOWN || event === window.WindowStageEventType.ACTIVE) {
      this.storage.setOrCreate('desktopWindowVisible', true);
    } else if (event === window.WindowStageEventType.HIDDEN) {
      this.storage.setOrCreate('desktopWindowFocused', false);
      this.storage.setOrCreate('desktopWindowVisible', false);
    }
    if (event === window.WindowStageEventType.ACTIVE || event === window.WindowStageEventType.INACTIVE) {
      this.storage.setOrCreate('desktopWindowFocused', event === window.WindowStageEventType.ACTIVE);
    }
  };

  onCreate(want: Want): void {
    this.onNewWant(want);
  }

  onNewWant(want: Want): void {
    const requested = want.parameters?.launchGuestApplication;
    const key = requested === true ? 'bundled' : typeof requested === 'string' ? requested : '';
    if (!key) { return; }
    const document = want.parameters?.launchGuestDocument;
    const request: GuestLaunchRequest = { key: key, document: typeof document === 'string' ? document : '' };
    this.storage.setOrCreate('desktopLaunchRequested', JSON.stringify(request));
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    this.stage = stage;
    DesktopWindowHost.stage = stage;
    stage.on('windowStageEvent', this.stageChanged);
    stage.loadContent('pages/Desktop', this.storage, (error) => {
      if (this.stage !== stage) { return; }
      if (error.code) {
        hilog.error(0x1200, 'HSM', 'Desktop page load failed: %{public}d', error.code);
        void this.context.terminateSelf();
      } else {
        this.host = stage.getMainWindowSync();
        try { this.host.on('avoidAreaChange', this.avoidAreaChanged); }
        catch (error) {
          hilog.warn(0x1200, 'HSM', 'Observe desktop insets: %{public}s', (error as Error).message);
        }
        this.immersiveWindow.attach(this.host);
      }
    });
  }

  onForeground(): void {
    this.immersiveWindow.refresh();
    this.storage.setOrCreate('desktopWindowVisible', true);
  }

  onBackground(): void {
    this.storage.setOrCreate('desktopWindowFocused', false);
    this.storage.setOrCreate('desktopWindowVisible', false);
  }

  onWindowStageDestroy(): void {
    const stage = this.stage;
    this.stage = undefined;
    if (DesktopWindowHost.stage === stage) {
      DesktopWindowHost.stage = undefined;
      DesktopWindowHost.reset();
    }
    this.immersiveWindow.detach();
    try { this.host?.off('avoidAreaChange', this.avoidAreaChanged); } catch (_) {}
    this.host = undefined;
    try { stage?.off('windowStageEvent', this.stageChanged); }
    catch (error) {
      hilog.warn(0x1200, 'HSM', 'Release desktop window stage: %{public}s', (error as Error).message);
    }
  }

  onDestroy(): void {
    AppStorage.setOrCreate('mineDesktopSessionActive', false);
  }
}
