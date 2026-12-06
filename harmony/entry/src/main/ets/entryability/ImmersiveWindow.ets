import { window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

export function usesFreeformWindows(host: window.Window): boolean {
  if (deviceInfo.deviceType === '2in1' || deviceInfo.deviceType === 'pc') { return true; }
  try { return host.isInFreeWindowMode(); }
  catch (_) { return false; }
}

export function hideWindowTitleBar(host: window.Window): void {
  try {
    host.setWindowDecorVisible(false);
    host.setWindowTitleButtonVisible(false, false, false);
  } catch (error) {
    hilog.warn(0x1200, 'HSM', 'Window decoration: %{public}s', (error as Error).message);
  }
  try {
    void host.setTitleAndDockHoverShown(false, false).catch(() => {});
  } catch (_) {}
}

export class ImmersiveWindow {
  private readonly useSystemDecorations: boolean;
  private host: window.Window | undefined;
  private status: window.WindowStatusType = window.WindowStatusType.UNDEFINED;
  private immersive: boolean | undefined;
  private applying: boolean = false;
  private statusChanged = (status: window.WindowStatusType): void => {
    this.status = status;
    void this.apply();
  };

  constructor(useSystemDecorations: boolean = false) {
    this.useSystemDecorations = useSystemDecorations;
  }

  attach(host: window.Window): void {
    if (!this.useSystemDecorations) { hideWindowTitleBar(host); }
    if (deviceInfo.deviceType !== 'tablet' && !usesFreeformWindows(host)) { return; }
    this.host = host;
    try {
      host.on('windowStatusDidChange', this.statusChanged);
    } catch (error) {
      hilog.warn(0x1200, 'HSM', 'Observe window status: %{public}s', (error as Error).message);
    }
    this.refresh();
  }

  refresh(): void {
    if (!this.host) { return; }
    try {
      this.statusChanged(this.host.getWindowStatus());
    } catch (error) {
      hilog.warn(0x1200, 'HSM', 'Read window status: %{public}s', (error as Error).message);
    }
  }

  detach(): void {
    try { this.host?.off('windowStatusDidChange', this.statusChanged); } catch (_) {}
    this.host = undefined;
    this.immersive = undefined;
  }

  private async applyFreeform(host: window.Window): Promise<void> {
    const status = this.status;
    const immersive = status === window.WindowStatusType.FULL_SCREEN || status === window.WindowStatusType.MAXIMIZE;
    if (!immersive) {
      this.immersive = false;
      if (!this.useSystemDecorations) { hideWindowTitleBar(host); }
      return;
    }
    if (status === window.WindowStatusType.MAXIMIZE) {
      await host.maximize(window.MaximizePresentation.ENTER_IMMERSIVE_DISABLE_TITLE_AND_DOCK_HOVER);
      if (this.host !== host || (this.status !== status && this.status !== window.WindowStatusType.FULL_SCREEN)) { return; }
    } else if (this.immersive) { return; }

    // Keep the native restore button reachable at the top edge.
    await host.setTitleAndDockHoverShown(this.useSystemDecorations, false);
    if (this.host === host) { this.immersive = true; }
  }

  private async apply(): Promise<void> {
    const host = this.host;
    if (!host || this.applying) { return; }
    this.applying = true;
    try {
      while (this.host === host && this.status !== window.WindowStatusType.MINIMIZE) {
        if (usesFreeformWindows(host)) {
          const before = this.status;
          await this.applyFreeform(host);
          if (before === this.status) { break; }
          continue;
        }
        const immersive = this.status === window.WindowStatusType.FULL_SCREEN;
        if (immersive === this.immersive) { break; }

        await host.setWindowLayoutFullScreen(immersive);
        if (this.host !== host) { break; }
        await host.setWindowSystemBarEnable(immersive ? [] : ['status', 'navigation']);
        if (this.host !== host) { break; }
        await host.setSpecificSystemBarEnabled('navigationIndicator', !immersive);
        if (this.host !== host) { break; }
        this.immersive = immersive;
        hilog.info(0x1200, 'HSM', 'Tablet window status=%{public}d immersive=%{public}s',
          this.status, String(immersive));
      }
    } catch (error) {
      this.immersive = undefined;
      hilog.warn(0x1200, 'HSM', 'Set immersive mode: %{public}s', (error as Error).message);
    } finally {
      this.applying = false;
      if (this.host && this.host !== host) { void this.apply(); }
    }
  }
}
