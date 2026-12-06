import { window } from '@kit.ArkUI';
import { sendWindowInput } from 'libmine_ohos_host.so';
import { usesFreeformWindows } from '../entryability/ImmersiveWindow';

interface FullscreenWindow {
  token: string;
  host: window.Window;
  surface: string;
}

export class DesktopWindowHost {
  static stage: window.WindowStage | undefined;
  private static nextWindow: number = 0;
  private static fullscreen: FullscreenWindow[] = [];
  private static visibleToken: string = '';
  private static lastTokens: string = '';
  private static transitioning: boolean = false;

  private static async immerse(host: window.Window, parent: window.Window): Promise<void> {
    if (usesFreeformWindows(parent) || parent.getWindowStatus() !== window.WindowStatusType.FULL_SCREEN) {
      await host.maximize(window.MaximizePresentation.ENTER_IMMERSIVE_DISABLE_TITLE_AND_DOCK_HOVER);
      return;
    }
    // Tablet fullscreen uses the parent viewport. Child maximize is freeform-only.
    const bounds = parent.getWindowProperties().windowRect;
    await host.setWindowLayoutFullScreen(true);
    await host.resize(bounds.width, bounds.height);
    await host.moveWindowTo(0, 0);
  }

  static async detach(desktopSurface: string, token: string = '', desktopScale: number = 100): Promise<void> {
    const stage = DesktopWindowHost.stage;
    if (!stage) { throw new Error('桌面窗口尚未就绪'); }
    const name = 'MineApp-' + (++DesktopWindowHost.nextWindow);
    const host = await stage.createSubWindowWithOptions(name, {
      title: 'Mine 应用', decorEnabled: !token, maximizeSupported: !!token
    });
    try {
      if (token) { DesktopWindowHost.fullscreen.push({ token: token, host: host, surface: '' }); }
      const storage = new LocalStorage();
      storage.setOrCreate('desktopSurface', desktopSurface);
      storage.setOrCreate('detachedWindowName', name);
      storage.setOrCreate('fullscreenToken', token);
      storage.setOrCreate('fullscreenScale', desktopScale);
      const parent = stage.getMainWindowSync();
      if (token) {
        await host.showWindow();
        await DesktopWindowHost.immerse(host, parent);
        await host.loadContent('pages/DetachedApplication', storage);
        DesktopWindowHost.visibleToken = token;
      } else {
        await host.loadContent('pages/DetachedApplication', storage);
        const bounds = parent.getWindowProperties().windowRect;
        await host.resize(Math.floor(bounds.width * 0.66), Math.floor(bounds.height * 0.76));
        await host.moveWindowTo(Math.floor(bounds.width * 0.17), Math.floor(bounds.height * 0.1));
        await host.showWindow();
      }
    } catch (error) {
      if (token) { DesktopWindowHost.fullscreen = DesktopWindowHost.fullscreen.filter(item => item.token !== token); }
      await host.destroyWindow();
      throw new Error((error as Error).message);
    }
  }

  static attachSurface(token: string, surface: string): void {
    const item = DesktopWindowHost.fullscreen.find(entry => entry.token === token);
    if (item) { item.surface = surface; }
  }

  static async updateFullscreen(desktop: string, value: string, desktopScale: number): Promise<void> {
    if (value === DesktopWindowHost.lastTokens || DesktopWindowHost.transitioning) { return; }
    DesktopWindowHost.transitioning = true;
    DesktopWindowHost.lastTokens = value;
    try {
      const tokens = value ? value.split(',') : [];
      for (const item of DesktopWindowHost.fullscreen.filter(entry => !tokens.includes(entry.token))) {
        DesktopWindowHost.fullscreen = DesktopWindowHost.fullscreen.filter(entry => entry.token !== item.token);
        if (DesktopWindowHost.visibleToken === item.token) { DesktopWindowHost.visibleToken = ''; }
        await item.host.destroyWindow();
      }
      for (const token of tokens) {
        if (DesktopWindowHost.fullscreen.some(item => item.token === token)) { continue; }
        await DesktopWindowHost.showSpace('');
        await DesktopWindowHost.detach(desktop, token, desktopScale);
      }
    } finally { DesktopWindowHost.transitioning = false; }
  }

  private static async showSpace(token: string): Promise<void> {
    const previous = DesktopWindowHost.fullscreen.find(item => item.token === DesktopWindowHost.visibleToken);
    if (previous) {
      await previous.host.minimize();
      sendWindowInput(previous.surface, 0, 0, 0, 0, 3);
    }
    DesktopWindowHost.visibleToken = '';
    const next = DesktopWindowHost.fullscreen.find(item => item.token === token);
    if (next) {
      await next.host.showWindow();
      const parent = DesktopWindowHost.stage?.getMainWindowSync();
      if (parent && next.host.getWindowStatus() !== window.WindowStatusType.FULL_SCREEN) {
        await DesktopWindowHost.immerse(next.host, parent);
      }
      sendWindowInput(next.surface, 0, 0, 0, 0, 4);
      DesktopWindowHost.visibleToken = token;
    }
  }

  static async swipe(token: string, direction: number): Promise<void> {
    if (DesktopWindowHost.transitioning || token !== DesktopWindowHost.visibleToken) { return; }
    const spaces = DesktopWindowHost.fullscreen;
    const index = spaces.findIndex(item => item.token === token);
    const destination = index + direction;
    if (destination < -1 || destination >= spaces.length) { return; }
    await DesktopWindowHost.focusFullscreen(spaces[destination]?.token ?? '');
  }

  static async focusFullscreen(token: string): Promise<void> {
    if (DesktopWindowHost.transitioning || token === DesktopWindowHost.visibleToken) { return; }
    DesktopWindowHost.transitioning = true;
    try { await DesktopWindowHost.showSpace(token); }
    finally { DesktopWindowHost.transitioning = false; }
  }

  static reset(): void {
    DesktopWindowHost.fullscreen = [];
    DesktopWindowHost.visibleToken = '';
    DesktopWindowHost.lastTokens = '';
  }
}
