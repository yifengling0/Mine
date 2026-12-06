import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { LauncherPreferences } from '../launcher/LauncherPreferences';
import {
  applicationImportLabel, applicationKey, exportGuestDocument, GuestDocumentEntry, guestDocuments, isOpenDocumentShortcut,
  listApplications, openDesktopDocument,
  pickApplication, pickGuestDocument, removeApplication
} from '../launcher/ApplicationLibrary';
import { DesktopWindowHost } from '../launcher/DesktopWindowHost';
import { GuestApplicationIcon, MacAppsLaunchIcon } from '../launcher/GuestApplicationIcon';
import {
  ApplicationMenuPopover, ApplicationMenuTitles, DesktopGuestMenu, DesktopMenuItem, GuestMenuSession,
  MENU_BAR_HEIGHT
} from '../launcher/ApplicationMenu';
import { DirectTouchPress, ThreeFingerSwipe } from '../launcher/ThreeFingerSwipe';
import {
  GuestApplication, GuestLaunchRequest, hasGeekbenchProbe, hasRuntimeProbe,
  runDesktop, runGeekbenchProbe, runRuntimeProbe, runWindowProbe
} from '../launcher/RuntimeProbe';
import { stageRaw } from '../launcher/StageRaw';
import {
  INK, SECONDARY, GLASS, POPOVER_GLASS, SURFACE, TOOL_EDGE, OUTLINE, CONTROL, HOVER_FILL,
  ACCENT_FILL, ACCENT_TEXT, DESTRUCTIVE, MENUBAR_BG, MENUBAR_INK, MENUBAR_EDGE,
  DOCK_BG_TOP, DOCK_BG_BOTTOM, DOCK_EDGE
} from '../launcher/LauncherPalette';
import {
  activateDesktopApplication, terminateDesktopApplication, desktopFullscreen, desktopMenuAction, desktopOpenDocument, desktopReady,
  runProbe, sendKey, sendScroll, sendWindowInput
} from 'libmine_ohos_host.so';

const DESKTOP_SCALES: number[] = [100, 125, 150, 175];
const THEME_LABELS: string[] = ['浅色', '森林', '暗色'];
const SIZE_LABELS: string[] = ['小', '中', '大'];
const LEFT_BUTTON: number = 0x110;
const RIGHT_BUTTON: number = 0x111;
const MIDDLE_BUTTON: number = 0x112;
const DOCK_HEIGHT: number = 64;
const DOCK_BOTTOM_MARGIN: number = 14;
const DOCK_ITEM_WIDTH: number = 54;
const DOCK_ICON_SIZE: number = 44;
const DOCK_TOOLTIP_WIDTH: number = 156;
const DOCK_APPS: string = '__dock_apps__';
const DOCK_SETTINGS: string = '__dock_settings__';
const ESCAPE_KEY: number = 2070;

@Entry(LocalStorage.getShared())
@Component
struct Desktop {
  @LocalStorageLink('desktopLaunchRequested') @Watch('launchRequestedApp') private launchRequested: string = '';
  @LocalStorageProp('desktopWindowVisible') @Watch('windowVisibilityChanged') private windowVisible: boolean = false;
  @LocalStorageProp('desktopWindowFocused') @Watch('windowFocusChanged') private windowFocused: boolean = false;
  @LocalStorageProp('desktopOutputRevision') @Watch('refreshOutput') private outputRevision: number = 0;

  // Appearance & launcher preferences
  @State private theme: number = 0;
  @State private iconSize: number = 1;
  @State private frostedGlass: boolean = true;
  @State private motion: boolean = true;
  @State private desktopScale: number = 150;
  @State private touchpad: boolean = false;

  // Applications & overlays
  @State private applications: GuestApplication[] = [];
  @State private runningApplications: string[] = [];
  @State private appsPopoverVisible: boolean = false;
  @State private settingsOpen: boolean = false;
  @State private showDiagnostics: boolean = false;
  @State private contextMenuApp: GuestApplication | null = null;
  @State private documentsApp: GuestApplication | null = null;
  @State private documentFolder: string = '';
  @State private documents: GuestDocumentEntry[] = [];
  @State private documentsBusy: boolean = false;
  @State private query: string = '';
  @State private hoveredAppKey: string = '';
  @State private importing: boolean = false;
  @State private bannerText: string = '';
  @State private bannerError: boolean = false;

  // Diagnostics state
  @State private runtimeAvailable: boolean = false;
  @State private developerMode: boolean = false;
  @State private geekbenchAvailable: boolean = false;
  @State private probeRunning: boolean = false;
  @State private geekbenchBusy: boolean = false;
  @State private probeResult: string = '';
  @State private probeFailed: boolean = false;

  // Desktop status & chrome
  @State private result: string = '';
  @State private failed: boolean = false;
  @State private dockHover: string = '';
  @State private dockHoverX: number = 0;
  @State private activeApp: string = '';
  @State private guestMenu: DesktopGuestMenu | null = null;
  @State private menuPath: string = '';
  @State private menuX: number = 12;
  @State private controlsExpanded: boolean = false;
  @State private chooseScale: boolean = false;
  @State private cursorX: number = -1;
  @State private cursorY: number = -1;
  @State private cursorVisible: boolean = false;
  @State private toolsX: number = -1;
  @State private toolsY: number = 10;
  @State private graphicsWidth: number = 0;
  @State private graphicsHeight: number = 0;
  @State private controlButtons: number = 0;

  private closing: boolean = false;
  private menuTimer: number = -1;
  private menuSession: GuestMenuSession = new GuestMenuSession(() => this.graphicsSurface,
    (key: string, menu: DesktopGuestMenu | null, path: string) => {
      this.activeApp = key;
      this.guestMenu = menu;
      this.menuPath = path;
    });
  private launchRequestKey: string = '';
  private quitTimers: Map<string, number> = new Map<string, number>();
  private pickingDocument: boolean = false;
  private openShortcutDown: boolean = false;
  private suppressNextTileClick: boolean = false;
  private swipe: ThreeFingerSwipe = new ThreeFingerSwipe();
  private directTouch: DirectTouchPress = new DirectTouchPress();
  private graphicsController: XComponentController = new XComponentController();
  private graphicsSurface: string = '';
  private graphicsX: number = 0;
  private graphicsY: number = 0;
  private controlsStartX: number = 0;
  private controlsStartY: number = 0;
  private touchId: number = -1;
  private lastTouchX: number = 0;
  private lastTouchY: number = 0;
  private touchTravel: number = 0;
  private lastTapTime: number = 0;
  private touchScroll: boolean = false;
  private scrollTime: number = 0;
  private scrollX: number = 0;
  private scrollY: number = 0;
  private dragArmed: boolean = false;
  private touchButton: boolean = false;
  private mouseButtons: number = 0;
  private mouseVirtualButton: number = 0;
  private mouseX: number = 0;
  private mouseY: number = 0;
  private lastTouchAt: number = 0;
  private lastControlButton: number = 0;
  private lastControlRelease: number = 0;

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.developerMode = this.context().applicationInfo.debug;
    this.loadAppearance();
    void this.loadApplicationsAndRuntime();
    this.menuTimer = setInterval(() => {
      if (!this.closing) { this.menuSession.refresh(); }
      if (this.graphicsSurface && !this.closing) {
        void DesktopWindowHost.updateFullscreen(this.graphicsSurface, desktopFullscreen(this.graphicsSurface),
          this.desktopScale)
          .catch((error: Error) => this.showError(error.message));
      }
    }, 120);
  }

  aboutToDisappear(): void {
    this.quitTimers.forEach((timer: number) => clearTimeout(timer));
    this.quitTimers.clear();
    this.closeApplicationMenu();
    if (this.menuTimer >= 0) { clearInterval(this.menuTimer); }
    this.menuTimer = -1;
  }

  private loadAppearance(): void {
    const settings = LauncherPreferences.load(this.context());
    this.theme = settings.theme;
    this.iconSize = settings.iconSize;
    this.frostedGlass = settings.blur;
    this.motion = settings.motion;
    this.desktopScale = settings.desktopScale;
    this.touchpad = settings.desktopTouchpad;
  }

  private saveAppearance(key: string, value: number | boolean): void {
    LauncherPreferences.save(this.context(), key, value);
    this.loadAppearance();
    if (key === 'desktopScale') {
      this.resizeDesktop(this.graphicsSurface);
    } else if (key === 'desktopTouchpad') {
      this.releaseDesktopInput();
      this.cursorVisible = this.touchpad && this.cursorX >= 0 && this.cursorY >= 0;
    }
  }

  private async loadApplicationsAndRuntime(): Promise<void> {
    try {
      this.runtimeAvailable = await hasRuntimeProbe(this.context());
      this.geekbenchAvailable = this.developerMode && this.runtimeAvailable && await hasGeekbenchProbe(this.context());
      this.applications = await listApplications(this.context());
      this.resizeDesktop(this.graphicsSurface);
      this.launchRequestedApp();
    } catch (error) {
      this.showError((error as Error).message);
    }
  }

  private showBanner(text: string, isError: boolean): void {
    this.bannerText = text;
    this.bannerError = isError;
  }

  private showError(message: string): void {
    this.result = message.split('\n')[0];
    this.failed = true;
    promptAction.showToast({ message: this.result });
  }

  // ---- Overlays & context menu ----

  private toggleAppsPopover(): void {
    this.closeApplicationMenu();
    this.contextMenuApp = null;
    this.controlsExpanded = false;
    if (!this.appsPopoverVisible) {
      this.releaseDesktopInput();
      this.settingsOpen = false;
      this.showDiagnostics = false;
    }
    this.appsPopoverVisible = !this.appsPopoverVisible;
  }

  private openSettingsDrawer(): void {
    this.closeApplicationMenu();
    this.releaseDesktopInput();
    this.contextMenuApp = null;
    this.controlsExpanded = false;
    this.showDiagnostics = false;
    this.settingsOpen = true;
  }

  private closeSettingsDrawer(): void {
    this.settingsOpen = false;
  }

  private openDiagnosticsModal(): void {
    this.settingsOpen = false;
    this.appsPopoverVisible = false;
    this.contextMenuApp = null;
    this.showDiagnostics = true;
  }

  private openAppContextMenu(app: GuestApplication): void {
    this.releaseDesktopInput();
    this.closeApplicationMenu();
    this.suppressNextTileClick = true;
    this.contextMenuApp = app;
    setTimeout(() => {
      this.suppressNextTileClick = false;
    }, 500);
  }

  private closeAppContextMenu(): void {
    this.contextMenuApp = null;
  }

  private async showGuestDocuments(app: GuestApplication, folder: string): Promise<void> {
    if (!app.installation || this.documentsBusy) { return; }
    this.closeAppContextMenu();
    this.documentsApp = app;
    this.documentsBusy = true;
    try {
      this.documents = await guestDocuments(app.installation, folder);
      this.documentFolder = folder;
    } catch (error) {
      this.showError((error as Error).message);
    } finally { this.documentsBusy = false; }
  }

  private async selectGuestDocument(entry: GuestDocumentEntry): Promise<void> {
    const app = this.documentsApp;
    if (!app?.installation || this.documentsBusy) { return; }
    const path = this.documentFolder ? this.documentFolder + '/' + entry.name : entry.name;
    if (entry.directory) {
      await this.showGuestDocuments(app, path);
      return;
    }
    this.documentsBusy = true;
    try {
      if (await exportGuestDocument(this.context(), app.installation, path)) {
        promptAction.showToast({ message: '已导出 ' + entry.name });
      }
    } catch (error) {
      this.showError((error as Error).message);
    } finally { this.documentsBusy = false; }
  }

  private closeGuestDocuments(): void {
    if (this.documentsBusy) { return; }
    this.documentsApp = null;
    this.documentFolder = '';
    this.documents = [];
  }

  private async importNewApplication(): Promise<void> {
    if (this.importing) { return; }
    this.importing = true;
    this.showBanner('正在导入 macOS 应用…', false);
    try {
      const app = await pickApplication(this.context());
      if (app) {
        this.applications = await listApplications(this.context());
        this.showBanner('已导入 ' + app.title, false);
        promptAction.showToast({ message: '已导入 ' + app.title });
      } else {
        this.bannerText = '';
      }
    } catch (error) {
      this.showBanner((error as Error).message, true);
      this.showError((error as Error).message);
    } finally {
      this.importing = false;
    }
  }

  private async removeImportedApplication(app: GuestApplication): Promise<void> {
    this.closeAppContextMenu();
    const key = applicationKey(app);
    if (this.runningApplications.includes(key)) {
      this.showError('请先退出 ' + app.title + ' 后再移除');
      return;
    }
    try {
      await removeApplication(this.context(), app);
      this.applications = await listApplications(this.context());
      promptAction.showToast({ message: '已移除 ' + app.title });
    } catch (error) {
      this.showError((error as Error).message);
    }
  }

  private async openDocumentForApp(app: GuestApplication): Promise<void> {
    if (!app.installation || this.pickingDocument) { return; }
    this.closeAppContextMenu();
    this.pickingDocument = true;
    try {
      const document = await pickGuestDocument(this.context(), app.installation);
      if (document) {
        this.appsPopoverVisible = false;
        this.settingsOpen = false;
        void this.launchDesktopApp(this.graphicsSurface, app, document);
      }
    } catch (error) {
      this.showError((error as Error).message);
    } finally {
      this.pickingDocument = false;
    }
  }

  // ---- Dock & layout metrics ----

  private dockApplications(): GuestApplication[] {
    return this.applications.filter((app: GuestApplication) => this.runningApplications.includes(applicationKey(app)));
  }

  private dockContentWidth(): number {
    const runningCount = this.dockApplications().length;
    const dividerCount = runningCount > 0 ? 2 : 1;
    return DOCK_ITEM_WIDTH * (2 + runningCount) + dividerCount * 11 + 18;
  }

  private dockWidth(): number {
    return Math.min(this.dockContentWidth(), Math.max(120, this.graphicsWidth - 20));
  }

  private updateDockHover(key: string, event: MouseEvent): void {
    this.dockHoverX = event.windowX - event.x + DOCK_ITEM_WIDTH / 2 - this.graphicsX;
    this.dockHover = key;
  }

  private dockHoverTitle(): string {
    if (this.dockHover === DOCK_APPS) { return 'Apps'; }
    if (this.dockHover === DOCK_SETTINGS) { return '系统设置'; }
    return this.applications.find((app: GuestApplication) => applicationKey(app) === this.dockHover)?.title ?? '';
  }

  private activeTitle(): string {
    return this.applications.find((app: GuestApplication) => applicationKey(app) === this.activeApp)?.title ??
      this.context().resourceManager.getStringSync($r('app.string.EntryAbility_label'));
  }

  private iconDimension(): number {
    return [56, 68, 80][this.iconSize];
  }

  private popoverWidth(): number {
    if (this.graphicsWidth <= 0) { return 720; }
    return this.graphicsWidth >= 760 ? Math.min(860, this.graphicsWidth - 96) : Math.max(300, this.graphicsWidth - 28);
  }

  private popoverHeight(): number {
    const avail = Math.max(360, this.graphicsHeight - DOCK_HEIGHT - DOCK_BOTTOM_MARGIN - 36);
    return Math.min(620, Math.round(avail * 0.86));
  }

  private columnCount(): string {
    const innerWidth = Math.max(240, this.popoverWidth() - 56);
    const cellWidth = this.iconDimension() + 56;
    const count = Math.max(3, Math.min(6, Math.floor(innerWidth / cellWidth)));
    return '1fr '.repeat(count).trim();
  }

  private matchesQuery(name: string): boolean {
    const q = this.query.trim().toLocaleLowerCase();
    return q.length === 0 || name.toLocaleLowerCase().includes(q);
  }

  private installedApplications(): GuestApplication[] {
    return this.applications.filter((app: GuestApplication) => !!app.installation);
  }

  // ---- Application menus & launch ----

  private openApplicationMenu(path: string): void {
    this.releaseDesktopInput();
    this.menuSession.open(path);
  }

  private async chooseApplicationMenuItem(item: DesktopMenuItem): Promise<void> {
    const app = this.applications.find((candidate: GuestApplication) => applicationKey(candidate) === this.activeApp);
    if (!item.enabled || item.submenu || item.shortcut !== '⌘O' || !this.guestMenu?.acceptsDocuments ||
        !app?.installation) {
      this.menuSession.choose(item);
      return;
    }
    await this.pickApplicationDocument(app.installation);
  }

  private async pickApplicationDocument(installation: string): Promise<void> {
    if (this.pickingDocument) { return; }
    this.closeApplicationMenu();
    this.pickingDocument = true;
    try { await openDesktopDocument(this.context(), this.graphicsSurface, installation); }
    catch (error) { this.showError((error as Error).message); }
    finally { this.pickingDocument = false; }
  }

  private closeApplicationMenu(): void {
    this.menuSession.close();
  }

  private launchRequestedApp(): void {
    if (!this.launchRequested || this.closing || !this.graphicsSurface || !desktopReady(this.graphicsSurface)) {
      return;
    }
    const requested = JSON.parse(this.launchRequested) as GuestLaunchRequest;
    this.launchRequested = '';
    void this.launchApplicationByKey(this.graphicsSurface, requested);
  }

  private async launchApplicationByKey(surface: string, requested: GuestLaunchRequest): Promise<void> {
    try {
      this.applications = await listApplications(this.context());
      this.resizeDesktop(surface);
      const app = this.applications.find((item: GuestApplication) => applicationKey(item) === requested.key);
      if (app) { await this.launchDesktopApp(surface, app, requested.document); }
    } catch (error) {
      this.showError((error as Error).message);
    }
  }

  private windowFocusChanged(): void {
    if (this.windowFocused) { return; }
    this.closeApplicationMenu();
    this.releaseDesktopInput();
    this.cursorVisible = false;
    this.dockHover = '';
    this.chooseScale = false;
  }

  private windowVisibilityChanged(): void {
    if (!this.graphicsSurface || this.closing) { return; }
    if (!this.windowVisible) { this.windowFocusChanged(); }
    sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, this.windowVisible ? 4 : 3);
  }

  private refreshOutput(): void {
    if (this.windowVisible && this.graphicsSurface && !this.closing) {
      sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, 5);
    }
  }

  onBackPress(): boolean {
    if (this.documentsApp) {
      this.closeGuestDocuments();
      return true;
    }
    if (this.contextMenuApp) {
      this.closeAppContextMenu();
      return true;
    }
    if (this.showDiagnostics) {
      this.showDiagnostics = false;
      return true;
    }
    if (this.settingsOpen) {
      this.closeSettingsDrawer();
      return true;
    }
    if (this.appsPopoverVisible) {
      this.appsPopoverVisible = false;
      return true;
    }
    if (this.menuPath) {
      this.closeApplicationMenu();
      return true;
    }
    if (this.controlsExpanded) {
      this.controlsExpanded = false;
      return true;
    }
    return false;
  }

  private closeDesktop(): void {
    if (this.closing) { return; }
    this.closing = true;
    this.releaseDesktopInput();
    if (this.graphicsSurface) {
      sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, 1);
    } else {
      void this.terminateDesktop();
    }
  }

  private async terminateDesktop(): Promise<void> {
    try {
      await this.context().terminateSelf();
    } catch (error) {
      this.closing = false;
      this.showError((error as Error).message);
    }
  }

  // ---- Desktop compositor & pointer input ----

  private forwardDesktopTouch(event: TouchEvent): void {
    if (this.shouldHandleTouch(event)) {
      if (event.type === TouchType.Down) {
        this.closeApplicationMenu();
        if (this.controlsExpanded) { this.controlsExpanded = false; }
      }
      this.desktopTouch(event);
      event.stopPropagation();
    }
  }

  // ArkUI can dispatch a synthesized mouse event for the same touchscreen gesture.
  private shouldHandleTouch(event: TouchEvent): boolean {
    if (event.source === SourceType.Mouse || event.sourceTool === SourceTool.MOUSE ||
        event.sourceTool === SourceTool.TOUCHPAD) { return false; }
    this.lastTouchAt = Date.now();
    return true;
  }

  private shouldHandleMouse(event: MouseEvent): boolean {
    if (event.source === SourceType.TouchScreen || event.sourceTool === SourceTool.Finger ||
        event.sourceTool === SourceTool.Pen) { return false; }
    return event.source === SourceType.Mouse || event.sourceTool === SourceTool.MOUSE ||
      event.sourceTool === SourceTool.TOUCHPAD || Date.now() - this.lastTouchAt > 320;
  }

  private resizeDesktop(surface: string): void {
    if (!surface || !this.graphicsWidth || !this.graphicsHeight) { return; }
    const ui = this.getUIContext();
    const scale = this.desktopScale / 100;
    const dockInset = Math.round(ui.vp2px(DOCK_HEIGHT + DOCK_BOTTOM_MARGIN + 4) / scale);
    sendWindowInput(surface, 0, dockInset, Math.min(4096, Math.round(ui.vp2px(this.graphicsWidth) / scale)),
      Math.min(4096, Math.round(ui.vp2px(this.graphicsHeight) / scale)), 2);
  }

  private async launchDesktopApp(surface: string, app: GuestApplication, document: string = ''): Promise<void> {
    const key = applicationKey(app);
    if (this.closing || !surface || !desktopReady(surface)) { return; }
    this.closeApplicationMenu();
    this.appsPopoverVisible = false;
    this.launchRequestKey = key;
    this.failed = false;
    if (this.runningApplications.includes(key)) {
      activateDesktopApplication(surface, key);
      const fullscreen = desktopFullscreen(surface, key).split(',')[0];
      if (fullscreen) {
        await DesktopWindowHost.focusFullscreen(fullscreen).catch((error: Error) => this.showError(error.message));
      }
      if (document && !desktopOpenDocument(surface, key, document)) {
        this.showError(app.title + ' 暂未接收文档，请稍后重试');
      }
      return;
    }
    this.runningApplications = [...this.runningApplications, key];
    try {
      const result = await runWindowProbe(this.context(), surface, 'application', app, true, document);
      if (!this.closing && this.launchRequestKey === key && !result.includes('exit=0') && result !== '窗口已关闭') {
        this.showError(result);
      }
    } catch (error) {
      if (!this.closing && this.graphicsSurface === surface && this.launchRequestKey === key) {
        this.showError((error as Error).message);
      }
    } finally {
      this.runningApplications = this.runningApplications.filter((running: string) => running !== key);
      const timer = this.quitTimers.get(key);
      if (timer !== undefined) { clearTimeout(timer); this.quitTimers.delete(key); }
    }
  }

  private async detachActiveWindow(): Promise<void> {
    if (this.closing || !this.graphicsSurface || !this.runningApplications.length) { return; }
    try {
      await DesktopWindowHost.detach(this.graphicsSurface);
    } catch (error) {
      this.showError((error as Error).message);
    }
  }

  private quitApplication(key: string, force: boolean): void {
    this.closeAppContextMenu();
    this.closeApplicationMenu();
    if (!terminateDesktopApplication(this.graphicsSurface, key, force)) {
      this.showError('应用暂未接收退出请求');
    } else if (!force && !this.quitTimers.has(key)) {
      const title = this.applications.find((app: GuestApplication) => applicationKey(app) === key)?.title ?? '应用';
      this.quitTimers.set(key, setTimeout(() => {
        this.quitTimers.delete(key);
        if (!this.closing && this.runningApplications.includes(key)) {
          promptAction.showToast({ message: title + ' 仍在运行。请检查应用弹窗，或长按 Dock 图标选择强制退出。' });
        }
      }, 1500));
    }
  }

  private async startDesktopSession(surface: string): Promise<void> {
    let closed = false;
    const finished = runDesktop(this.context(), surface, () => !this.closing && this.graphicsSurface === surface)
      .catch((error: Error) => {
        if (!this.closing && this.graphicsSurface === surface) { this.showError(error.message); }
      }).finally(() => {
        closed = true;
      });
    const deadline = Date.now() + 5000;
    while (!closed && !desktopReady(surface) && Date.now() < deadline) {
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 25); });
    }
    if (!closed && !this.closing && this.graphicsSurface === surface && desktopReady(surface)) {
      AppStorage.setOrCreate('mineDesktopSessionActive', true);
      this.windowVisibilityChanged();
      this.resizeDesktop(surface);
      this.launchRequestedApp();
    } else if (!closed) {
      sendWindowInput(surface, 0, 0, 0, 0, 1);
    }
    await finished;
    if (this.graphicsSurface !== surface) { return; }
    AppStorage.setOrCreate('mineDesktopSessionActive', false);
    await this.terminateDesktop();
  }

  private sendPointer(x: number, y: number, button: number): void {
    if (this.graphicsSurface && this.graphicsWidth > 0 && this.graphicsHeight > 0) {
      if (button > 0) {
        this.getUIContext().getFocusController().requestFocus('hsm-darwin-surface');
      }
      sendWindowInput(this.graphicsSurface, x, y, this.graphicsWidth, this.graphicsHeight, button);
    }
  }

  private mouseButton(button: MouseButton): number {
    if (button === MouseButton.Left) { return LEFT_BUTTON; }
    if (button === MouseButton.Right) { return RIGHT_BUTTON; }
    if (button === MouseButton.Middle) { return MIDDLE_BUTTON; }
    return 0;
  }

  private forwardMouse(event: MouseEvent): void {
    if (!this.shouldHandleMouse(event)) { return; }
    if (event.action === MouseAction.Press) { this.closeApplicationMenu(); }
    this.cursorVisible = false;
    if (event.action === MouseAction.Move || event.windowX !== 0 || event.windowY !== 0) {
      this.mouseX = event.windowX - this.graphicsX;
      this.mouseY = event.windowY - this.graphicsY;
    }
    const x = this.mouseX;
    const y = this.mouseY;
    this.setCursor(x, y);
    if (event.action === MouseAction.Release && event.button === MouseButton.Left && this.mouseVirtualButton) {
      this.finishVirtualMouse();
      event.stopPropagation();
      return;
    }
    const button = this.mouseButton(event.button);
    if (button && (event.action === MouseAction.Press || event.action === MouseAction.Release)) {
      const bit = 1 << (button - LEFT_BUTTON);
      const previous = this.pressedButtons();
      this.mouseButtons = event.action === MouseAction.Press ? this.mouseButtons | bit : this.mouseButtons & ~bit;
      this.syncPointerButton(button, previous);
    } else {
      this.sendPointer(x, y, 0);
    }
    event.stopPropagation();
  }

  private setCursor(x: number, y: number): void {
    this.cursorX = Math.max(0, Math.min(Math.max(0, this.graphicsWidth - 1), x));
    this.cursorY = Math.max(0, Math.min(Math.max(0, this.graphicsHeight - 1), y));
  }

  private ensureCursor(): void {
    if (this.cursorX < 0 || this.cursorY < 0) {
      this.setCursor(this.graphicsWidth / 2, this.graphicsHeight / 2);
    }
    this.cursorVisible = this.touchpad;
  }

  private pressedButtons(): number {
    return this.mouseButtons | this.controlButtons | (this.touchButton ? 1 : 0);
  }

  private syncPointerButton(button: number, previous: number): void {
    const bit = 1 << (button - LEFT_BUTTON);
    const current = this.pressedButtons();
    if ((current ^ previous) & bit) {
      this.sendPointer(this.cursorX, this.cursorY, (current & bit) ? button : -button);
    }
  }

  private pointerButton(button: number, down: boolean, touch: boolean): void {
    const bit = 1 << (button - LEFT_BUTTON);
    const previous = this.pressedButtons();
    if (touch) {
      this.touchButton = down;
    } else {
      this.controlButtons = down ? this.controlButtons | bit : this.controlButtons & ~bit;
    }
    this.syncPointerButton(button, previous);
  }

  private releaseDesktopInput(): void {
    this.directTouch.cancel();
    if (this.touchScroll) { this.scrollAtCursor(0, 0, true); }
    if (this.graphicsSurface) { sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, 6); }
    this.touchButton = false;
    this.controlButtons = 0;
    this.mouseButtons = 0;
    this.mouseVirtualButton = 0;
    this.touchId = -1;
    this.touchScroll = false;
    this.lastTapTime = 0;
    this.dragArmed = false;
  }

  private clickAtCursor(button: number): void {
    if ((this.pressedButtons() & (1 << (button - LEFT_BUTTON))) !== 0) { return; }
    this.pointerButton(button, true, false);
    this.pointerButton(button, false, false);
  }

  private scrollAtCursor(x: number, y: number, end: boolean): void {
    if (this.graphicsSurface && this.graphicsWidth && this.graphicsHeight) {
      sendScroll(this.graphicsSurface, this.cursorX, this.cursorY, this.graphicsWidth, this.graphicsHeight,
        x, y, false, end);
    }
  }

  private desktopTouch(event: TouchEvent): void {
    if (this.swipe.handle(event, () => this.releaseDesktopInput(),
      (direction: number) => {
        void DesktopWindowHost.swipe('', direction).catch((error: Error) => this.showError(error.message));
      })) { return; }
    if (event.type === TouchType.Cancel) {
      this.releaseDesktopInput();
      return;
    }
    this.ensureCursor();
    if (this.touchpad && event.touches.length >= 2) {
      const x = (event.touches[0].x + event.touches[1].x) / 2;
      const y = (event.touches[0].y + event.touches[1].y) / 2;
      if (!this.touchScroll) {
        this.pointerButton(0x110, false, true);
        this.touchId = -1;
        this.touchScroll = true;
        this.scrollTime = Date.now();
        this.touchTravel = 0;
      } else if (event.type === TouchType.Move) {
        this.scrollAtCursor(this.scrollX - x, this.scrollY - y, false);
        this.touchTravel += Math.abs(x - this.scrollX) + Math.abs(y - this.scrollY);
      }
      this.scrollX = x;
      this.scrollY = y;
      return;
    }
    if (this.touchScroll) {
      if (event.touches.length !== 0) { return; }
      this.touchScroll = false;
      this.scrollAtCursor(0, 0, true);
      if (Date.now() - this.scrollTime < 280 && this.touchTravel < 12) { this.clickAtCursor(0x111); }
      this.lastTapTime = 0;
      return;
    }
    if (event.type === TouchType.Down && this.touchId === -1 && event.changedTouches.length > 0) {
      const point = event.changedTouches[0];
      this.touchId = point.id;
      this.lastTouchX = point.x;
      this.lastTouchY = point.y;
      this.touchTravel = 0;
      this.dragArmed = Date.now() - this.lastTapTime < 300;
      if (!this.touchpad) {
        this.setCursor(point.x, point.y);
        const x = point.x;
        const y = point.y;
        this.directTouch.start(x, y, () => {
          this.setCursor(x, y);
          this.pointerButton(0x110, true, true);
        });
      }
      return;
    }
    const point = event.changedTouches.find((item: TouchObject) => item.id === this.touchId);
    if (!point) {
      if (event.type === TouchType.Up && event.touches.length === 0) { this.releaseDesktopInput(); }
      return;
    }
    if (event.type === TouchType.Move) {
      if (!this.touchpad && event.touches.length === 1) { this.directTouch.move(point.x, point.y); }
      const dx = point.x - this.lastTouchX;
      const dy = point.y - this.lastTouchY;
      this.lastTouchX = point.x;
      this.lastTouchY = point.y;
      this.touchTravel += Math.abs(dx) + Math.abs(dy);
      if (this.touchpad && this.dragArmed && this.touchTravel >= 4) {
        this.pointerButton(0x110, true, true);
        this.dragArmed = false;
      }
      this.setCursor(this.touchpad ? this.cursorX + dx : point.x, this.touchpad ? this.cursorY + dy : point.y);
      this.sendPointer(this.cursorX, this.cursorY, 0);
    } else if (event.type === TouchType.Up) {
      if (!this.touchpad) { this.directTouch.flush(); }
      if (!this.touchpad) { this.setCursor(point.x, point.y); }
      if (this.touchButton) {
        this.pointerButton(0x110, false, true);
        this.lastTapTime = 0;
      } else if (this.touchpad && this.touchTravel < 4) {
        this.clickAtCursor(0x110);
        this.lastTapTime = Date.now();
      }
      this.touchId = -1;
    }
  }

  private virtualMouse(event: TouchEvent, button: number): void {
    event.stopPropagation();
    if (!this.shouldHandleTouch(event)) { return; }
    if (event.type === TouchType.Down) { this.virtualButton(button, true); }
    else if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.virtualButton(button, false); }
  }

  private virtualMouseWithPointer(event: MouseEvent, button: number): void {
    event.stopPropagation();
    if (!this.shouldHandleMouse(event) || event.button !== MouseButton.Left) { return; }
    if (event.action === MouseAction.Press && !this.mouseButtons && !this.mouseVirtualButton) {
      this.mouseVirtualButton = button;
      this.virtualButton(button, true);
    } else if (event.action === MouseAction.Release) {
      this.releaseMouseOverControls(event);
    }
  }

  private finishVirtualMouse(): void {
    this.virtualButton(this.mouseVirtualButton, false);
    this.mouseVirtualButton = 0;
  }

  private releaseMouseOverControls(event: MouseEvent): void {
    if (event.action !== MouseAction.Release || !this.shouldHandleMouse(event)) { return; }
    if (event.button === MouseButton.Left && this.mouseVirtualButton) {
      this.finishVirtualMouse();
      return;
    }
    const button = this.mouseButton(event.button);
    if (!button) { return; }
    const previous = this.pressedButtons();
    this.mouseButtons &= ~(1 << (button - LEFT_BUTTON));
    this.syncPointerButton(button, previous);
  }

  private virtualButton(button: number, down: boolean): void {
    this.ensureCursor();
    this.cursorVisible = true;
    this.pointerButton(button, down, false);
    if (!down) {
      this.lastControlButton = button;
      this.lastControlRelease = Date.now();
    }
  }

  private activateVirtualButton(button: number): void {
    if (this.lastControlButton === button && Date.now() - this.lastControlRelease < 320) { return; }
    this.ensureCursor();
    this.cursorVisible = true;
    this.clickAtCursor(button);
  }

  private toggleTouchMode(): void {
    this.saveAppearance('desktopTouchpad', !this.touchpad);
  }

  private setDesktopScale(scale: number): void {
    this.chooseScale = false;
    this.saveAppearance('desktopScale', scale);
  }

  private forwardScroll(event: AxisEvent): void {
    if (!this.graphicsSurface || !this.graphicsWidth || !this.graphicsHeight) { return; }
    const horizontal = event.getHorizontalAxisValue();
    const vertical = event.getVerticalAxisValue();
    const ended = event.action === AxisAction.END || event.action === AxisAction.CANCEL;
    if (!horizontal && !vertical && !ended) { return; }
    const wheel = event.sourceTool !== SourceTool.TOUCHPAD;
    sendScroll(this.graphicsSurface, event.windowX - this.graphicsX, event.windowY - this.graphicsY,
      this.graphicsWidth, this.graphicsHeight, horizontal, vertical, wheel, ended);
  }

  // ---- Developer diagnostics runners ----

  private async startProbe(runtime: boolean, diagnoseCalls: boolean): Promise<void> {
    if (this.probeRunning || this.geekbenchBusy) { return; }
    this.probeRunning = true;
    this.probeFailed = false;
    this.probeResult = '正在执行探针…';
    try {
      const context = this.context();
      if (runtime) {
        this.probeResult = await runRuntimeProbe(context, diagnoseCalls);
      } else {
        const program = context.cacheDir + '/mine-native-probe';
        await stageRaw(context, 'libMineProbe.dylib', context.cacheDir + '/libMineProbe.dylib');
        await stageRaw(context, 'libMineDynamic.dylib', context.cacheDir + '/libMineDynamic.dylib');
        await stageRaw(context, 'mine-native-probe', program);
        this.probeResult = await runProbe(program);
      }
      this.probeFailed = !this.probeResult.endsWith('exit=0');
    } catch (error) {
      this.probeFailed = true;
      this.probeResult = (error as Error).message;
    } finally {
      this.probeRunning = false;
    }
  }

  private async launchGeekbench(cpu: boolean): Promise<void> {
    if (this.probeRunning || this.geekbenchBusy) { return; }
    this.geekbenchBusy = true;
    this.probeFailed = false;
    this.probeResult = cpu ? '正在运行 Geekbench 7 CPU 基准测试…' : '正在采集 Geekbench 7 系统信息…';
    try {
      const report = await runGeekbenchProbe(this.context(), cpu);
      const single = report.match(/Single.Core Score\s*:?\s+(\d+)/i)?.[1];
      const multi = report.match(/Multi.Core Score\s*:?\s+(\d+)/i)?.[1];
      this.probeFailed = !report.includes('| exit=0') || (cpu && !(single && multi));
      this.probeResult = cpu && single && multi ? '单核 ' + single + '\n多核 ' + multi : report.trim();
    } catch (error) {
      this.probeFailed = true;
      this.probeResult = (error as Error).message;
    } finally {
      this.geekbenchBusy = false;
    }
  }

  private drawerEffect(): TransitionEffect {
    return TransitionEffect.asymmetric(
      TransitionEffect.move(TransitionEdge.END).combine(TransitionEffect.opacity(0))
        .animation({ duration: this.motion ? 240 : 0, curve: Curve.EaseOut }),
      TransitionEffect.move(TransitionEdge.END).combine(TransitionEffect.opacity(0))
        .animation({ duration: this.motion ? 190 : 0, curve: Curve.EaseIn })
    );
  }

  private modalEffect(): TransitionEffect {
    return TransitionEffect.OPACITY
      .combine(TransitionEffect.scale({ x: 0.95, y: 0.95 }))
      .animation({ duration: this.motion ? 180 : 0, curve: Curve.EaseOut });
  }

  // ---- Desktop surface & input ----

  @Builder
  guestSurface() {
    XComponent({ id: 'hsm-darwin-surface', type: XComponentType.SURFACE, controller: this.graphicsController })
      .id('hsm-darwin-surface').focusable(true).defaultFocus(true)
      .width('100%').height('100%').backgroundColor(Color.Black)
      .onLoad(() => {
        this.graphicsSurface = this.graphicsController.getXComponentSurfaceId();
        void this.startDesktopSession(this.graphicsSurface);
      })
      .onDestroy(() => {
        if (this.graphicsSurface) {
          this.releaseDesktopInput();
          sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, 1);
          AppStorage.setOrCreate('mineDesktopSessionActive', false);
          this.graphicsSurface = '';
        }
      })
      .onKeyEvent((event: KeyEvent): boolean => {
        if (event.keyCode === KeyCode.KEYCODE_O) {
          if (this.openShortcutDown && event.type === KeyType.Up) {
            this.openShortcutDown = false;
            return true;
          }
          if (this.graphicsSurface && isOpenDocumentShortcut(event)) {
            this.menuSession.refresh();
            const app = this.applications.find((candidate: GuestApplication) => applicationKey(candidate) === this.activeApp);
            if (app?.installation && this.guestMenu?.acceptsDocuments) {
              this.openShortcutDown = true;
              void this.pickApplicationDocument(app.installation);
              return true;
            }
          }
          if (event.type === KeyType.Down) { this.openShortcutDown = false; }
        }
        if (event.keyCode === ESCAPE_KEY && event.type === KeyType.Down) {
          if (this.contextMenuApp) { this.closeAppContextMenu(); return true; }
          if (this.appsPopoverVisible) { this.appsPopoverVisible = false; return true; }
          if (this.settingsOpen) { this.closeSettingsDrawer(); return true; }
          if (this.menuPath) { this.closeApplicationMenu(); return true; }
        }
        if (this.appsPopoverVisible || this.settingsOpen || this.showDiagnostics || this.contextMenuApp) {
          return false;
        }
        return !!this.graphicsSurface && (event.type === KeyType.Down || event.type === KeyType.Up) &&
          sendKey(this.graphicsSurface, event.keyCode, event.type === KeyType.Down);
      });
  }

  @Builder
  desktopInput() {
    Stack()
      .width('100%').height('100%').hitTestBehavior(HitTestMode.Block)
      .onAreaChange((_old: Area, area: Area) => {
        this.graphicsWidth = Number(area.width);
        this.graphicsHeight = Number(area.height);
        this.graphicsX = Number(area.globalPosition.x);
        this.graphicsY = Number(area.globalPosition.y);
        if (this.cursorX >= 0) { this.setCursor(this.cursorX, this.cursorY); }
        this.resizeDesktop(this.graphicsSurface);
      })
      .onMouse((event: MouseEvent) => this.forwardMouse(event))
      .onAxisEvent((event: AxisEvent) => this.forwardScroll(event))
      .onTouch((event: TouchEvent) => this.forwardDesktopTouch(event));
  }

  // ---- Desktop compact controls ----

  @Builder
  desktopScaleMenu() {
    Grid() {
      ForEach(DESKTOP_SCALES, (scale: number) => {
        GridItem() {
          Button(scale + '%', { type: ButtonType.Normal }).id('mine-desktop-scale-' + scale)
            .height(28).width('100%').padding(0).borderRadius(7).focusable(false).fontSize(12)
            .hitTestBehavior(HitTestMode.Block)
            .fontColor(this.desktopScale === scale ? Color.White : INK[this.theme])
            .backgroundColor(this.desktopScale === scale ? ACCENT_FILL[this.theme] : CONTROL[this.theme])
            .onClick(() => this.setDesktopScale(scale))
        }
      }, (scale: number) => scale.toString())
    }.rowsTemplate('1fr 1fr').columnsTemplate('1fr 1fr').rowsGap(5).columnsGap(5).width('100%').height(62)
  }

  private toggleDesktopControls(): void {
    this.closeApplicationMenu();
    this.appsPopoverVisible = false;
    this.settingsOpen = false;
    if (this.controlsExpanded) {
      this.releaseDesktopInput();
      this.chooseScale = false;
    }
    this.controlsExpanded = !this.controlsExpanded;
  }

  private controlsPositionX(): number {
    return Math.max(8, Math.min(this.toolsX < 0 ? this.graphicsWidth - 180 : this.toolsX, this.graphicsWidth - 172));
  }

  private controlsPositionY(): number {
    return Math.max(8, Math.min(this.toolsY, this.graphicsHeight - (this.chooseScale ? 290 : 226)));
  }

  @Builder
  desktopControls() {
    Column({ space: 8 }) {
      Row() {
        Rect().width(32).height(3.5).radius(2).fill(SECONDARY[this.theme]).opacity(0.55)
      }
      .width('100%').height(16).justifyContent(FlexAlign.Center)
      .hitTestBehavior(HitTestMode.Block)
      .accessibilityText('拖动桌面控制面板')
      .gesture(PanGesture({ fingers: 1, distance: 6 })
        .onActionStart(() => {
          this.controlsStartX = this.controlsPositionX();
          this.controlsStartY = this.controlsPositionY();
        })
        .onActionUpdate((event: GestureEvent) => {
          this.toolsX = Math.max(8, this.controlsStartX + event.offsetX);
          this.toolsY = Math.max(8, this.controlsStartY + event.offsetY);
        }))
      Button(this.touchpad ? '触控板模式' : '直触模式', { type: ButtonType.Normal })
        .focusable(false).height(32).width('100%').borderRadius(9).id('mine-desktop-touch-mode')
        .hitTestBehavior(HitTestMode.Block)
        .fontSize(12.5).fontWeight(FontWeight.Medium)
        .fontColor(this.touchpad ? Color.White : INK[this.theme])
        .backgroundColor(this.touchpad ? ACCENT_FILL[this.theme] : CONTROL[this.theme])
        .onClick(() => this.toggleTouchMode())
      Row({ space: 6 }) {
        Button('左键', { type: ButtonType.Normal }).focusable(false).layoutWeight(1).height(32).borderRadius(9).fontSize(12)
          .padding(0).hitTestBehavior(HitTestMode.Block)
          .fontColor((this.controlButtons & 1) ? Color.White : INK[this.theme])
          .backgroundColor((this.controlButtons & 1) ? ACCENT_FILL[this.theme] : CONTROL[this.theme])
          .id('mine-desktop-left-button')
          .onTouch((event: TouchEvent) => this.virtualMouse(event, LEFT_BUTTON))
          .onMouse((event: MouseEvent) => this.virtualMouseWithPointer(event, LEFT_BUTTON))
          .onClick(() => this.activateVirtualButton(LEFT_BUTTON))
        Button('右键', { type: ButtonType.Normal }).focusable(false).layoutWeight(1).height(32).borderRadius(9).fontSize(12)
          .padding(0).hitTestBehavior(HitTestMode.Block)
          .fontColor((this.controlButtons & 2) ? Color.White : INK[this.theme])
          .backgroundColor((this.controlButtons & 2) ? ACCENT_FILL[this.theme] : CONTROL[this.theme])
          .id('mine-desktop-right-button')
          .onTouch((event: TouchEvent) => this.virtualMouse(event, RIGHT_BUTTON))
          .onMouse((event: MouseEvent) => this.virtualMouseWithPointer(event, RIGHT_BUTTON))
          .onClick(() => this.activateVirtualButton(RIGHT_BUTTON))
      }.width('100%')
      Button('缩放 · ' + this.desktopScale + '%', { type: ButtonType.Normal })
        .focusable(false).height(32).width('100%').borderRadius(9).id('mine-desktop-scale')
        .hitTestBehavior(HitTestMode.Block)
        .fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(INK[this.theme]).backgroundColor(CONTROL[this.theme])
        .onClick(() => { this.chooseScale = !this.chooseScale; })
      if (this.chooseScale) { this.desktopScaleMenu() }
      Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
      Button('退出桌面', { type: ButtonType.Normal })
        .focusable(false).height(32).width('100%').borderRadius(9).id('mine-desktop-close')
        .hitTestBehavior(HitTestMode.Block)
        .fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(DESTRUCTIVE[this.theme]).backgroundColor(CONTROL[this.theme])
        .onClick(() => this.closeDesktop())
    }
    .width(160).padding(10).borderRadius(16)
    .backgroundColor(POPOVER_GLASS[this.theme])
    .backdropBlur(24)
    .border({ width: 0.7, color: TOOL_EDGE[this.theme] })
    .shadow({ radius: 22, color: '#450B1628', offsetY: 8 })
    .position({ x: this.controlsPositionX(), y: this.controlsPositionY() })
  }

  // ---- Top macOS Menu Bar ----

  @Builder
  menuBar() {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.square_grid_2x2')).fontSize(13.5).fontColor([MENUBAR_INK[this.theme]])
      }
      .width(26).height(22).padding(0).borderRadius(5).focusable(false)
      .backgroundColor(this.appsPopoverVisible ? HOVER_FILL[this.theme] : Color.Transparent)
      .accessibilityText('打开 Apps').id('mine-menubar-apps')
      .onClick(() => this.toggleAppsPopover())

      Row() {
        ApplicationMenuTitles({
          appTitle: this.activeTitle(), guestMenu: this.guestMenu, menuPath: this.menuPath,
          theme: this.theme,
          switchMenu: (path: string, x: number) => {
            if (this.menuPath === path) { this.closeApplicationMenu(); }
            else {
              this.appsPopoverVisible = false;
              this.menuX = x;
              this.openApplicationMenu(path);
            }
          }
        })
      }.layoutWeight(1).height('100%')

      TextClock().format('HH:mm').fontSize(12.5).fontWeight(FontWeight.Medium)
        .fontColor(MENUBAR_INK[this.theme]).padding({ left: 4, right: 2 })
    }
    .width('100%').height(MENU_BAR_HEIGHT).padding({ left: 8, right: 12 })
    .backgroundColor(MENUBAR_BG[this.theme])
    .backdropBlur(24)
    .border({ width: { bottom: 0.5 }, color: MENUBAR_EDGE[this.theme] })
  }

  // ---- Bottom macOS Dock ----

  @Builder
  dockSettingsIcon() {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph($r('sys.symbol.gearshape')).fontSize(19.5).fontColor(['#3A3A3C'])
      }
      .width(Math.round(DOCK_ICON_SIZE * 0.805)).height(Math.round(DOCK_ICON_SIZE * 0.805))
      .borderRadius(Math.round(DOCK_ICON_SIZE * 0.805) * 0.225)
      .linearGradient({
        direction: GradientDirection.Bottom,
        colors: [['#ECEEF2', 0], ['#C8CDD6', 1]]
      })
      .border({ width: 0.6, color: '#88FFFFFF' })
      .shadow({ radius: 5.5, color: '#380D1B30', offsetY: 2 })
    }
    .width(DOCK_ICON_SIZE).height(DOCK_ICON_SIZE)
    .accessibilityLevel('no')
  }

  @Builder
  dockItem(key: string, title: string, app?: GuestApplication) {
    Column({ space: 4 }) {
      Stack() {
        if (app) {
          GuestApplicationIcon({ app: app, iconSize: DOCK_ICON_SIZE, fallbackColor: ACCENT_FILL[this.theme] })
        } else if (key === DOCK_APPS) {
          MacAppsLaunchIcon({ iconSize: DOCK_ICON_SIZE })
        } else {
          this.dockSettingsIcon()
        }
      }
      .scale({ x: this.dockHover === key ? 1.14 : 1, y: this.dockHover === key ? 1.14 : 1 })
      .translate({ y: this.dockHover === key ? -4 : 0 })
      .animation({ duration: 140, curve: Curve.EaseOut })

      Circle().width(3.8).height(3.8)
        .fill((app && this.runningApplications.includes(key)) ||
          (key === DOCK_APPS && this.appsPopoverVisible) ||
          (key === DOCK_SETTINGS && this.settingsOpen)
          ? (this.theme === 2 ? '#F5F5F7' : '#2C2C2E') : Color.Transparent)
    }
    .width(DOCK_ITEM_WIDTH).height(DOCK_HEIGHT)
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
    .accessibilityText(title)
    .id(app ? 'mine-desktop-app' : (key === DOCK_APPS ? 'mine-dock-apps' : 'mine-dock-settings'))
    .hitTestBehavior(HitTestMode.Block)
    .onHover((hovered: boolean) => {
      if (!hovered && this.dockHover === key) { this.dockHover = ''; }
    })
    .onMouse((event: MouseEvent) => {
      if (event.action === MouseAction.Move) { this.updateDockHover(key, event); }
      else if (app && event.button === MouseButton.Right && event.action === MouseAction.Release) {
        this.openAppContextMenu(app);
        event.stopPropagation();
      }
    })
    .priorityGesture(
      LongPressGesture({ repeat: false, duration: 380 })
        .onAction(() => {
          if (app) { this.openAppContextMenu(app); }
        })
    )
    .onClick(() => {
      if (this.suppressNextTileClick) {
        this.suppressNextTileClick = false;
        return;
      }
      this.closeApplicationMenu();
      this.dockHover = '';
      if (app) {
        void this.launchDesktopApp(this.graphicsSurface, app);
      } else if (key === DOCK_APPS) {
        this.toggleAppsPopover();
      } else {
        if (this.settingsOpen) { this.closeSettingsDrawer(); }
        else { this.openSettingsDrawer(); }
      }
    })
  }

  @Builder
  desktopDock() {
    Stack() {
      Column()
        .width('100%').height('100%').borderRadius(19).clip(true)
        .backdropBlur(24)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [[DOCK_BG_TOP[this.theme], 0], [DOCK_BG_BOTTOM[this.theme], 1]]
        })
        .border({ width: 0.7, color: DOCK_EDGE[this.theme] })
        .shadow({ radius: 22, color: '#52081222', offsetY: 7 })
        .hitTestBehavior(HitTestMode.None)
      Scroll() {
        Row() {
          this.dockItem(DOCK_APPS, 'Apps')
          if (this.dockApplications().length > 0) {
            Rect().width(0.8).height(34).fill(OUTLINE[this.theme]).margin({ left: 5, right: 5 })
            ForEach(this.dockApplications(), (app: GuestApplication) => {
              this.dockItem(applicationKey(app), app.title, app)
            }, (app: GuestApplication) => applicationKey(app))
          }
          Rect().width(0.8).height(34).fill(OUTLINE[this.theme]).margin({ left: 5, right: 5 })
          this.dockItem(DOCK_SETTINGS, '系统设置')
        }.height(DOCK_HEIGHT).padding({ left: 9, right: 9 }).alignItems(VerticalAlign.Center)
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .width('100%').height('100%').clip(this.dockWidth() < this.dockContentWidth())
        .align(Alignment.Start).hitTestBehavior(HitTestMode.Default)
    }.width(this.dockWidth()).height(DOCK_HEIGHT).margin({ bottom: DOCK_BOTTOM_MARGIN })
      .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  dockTooltip() {
    Row() {
      Text(this.dockHoverTitle()).fontSize(11.5).fontWeight(FontWeight.Medium).fontColor(INK[this.theme]).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: DOCK_TOOLTIP_WIDTH })
        .padding({ left: 10, right: 10, top: 4, bottom: 4 }).borderRadius(7)
        .backgroundColor(POPOVER_GLASS[this.theme]).backdropBlur(18)
        .border({ width: 0.5, color: TOOL_EDGE[this.theme] })
        .shadow({ radius: 10, color: '#38000000', offsetY: 3 })
    }
    .width(DOCK_TOOLTIP_WIDTH).justifyContent(FlexAlign.Center)
    .position({
      x: Math.max(0, Math.min(this.dockHoverX - DOCK_TOOLTIP_WIDTH / 2, this.graphicsWidth - DOCK_TOOLTIP_WIDTH)),
      y: this.graphicsHeight - DOCK_BOTTOM_MARGIN - DOCK_HEIGHT - 33
    })
    .hitTestBehavior(HitTestMode.None)
  }

  // ---- Floating macOS Apps Popover ----

  @Builder
  appsPopoverTile(app: GuestApplication) {
    Column({ space: 8 }) {
      GuestApplicationIcon({
        app: app,
        iconSize: this.iconDimension(),
        fallbackColor: ACCENT_FILL[this.theme]
      })
        .scale({
          x: this.hoveredAppKey === applicationKey(app) ? 1.06 : 1,
          y: this.hoveredAppKey === applicationKey(app) ? 1.06 : 1
        })
        .animation({ duration: this.motion ? 140 : 0, curve: Curve.EaseOut })
      Row({ space: 4 }) {
        if (this.runningApplications.includes(applicationKey(app))) {
          Circle().width(5).height(5).fill('#34C759')
        }
        Text(app.title)
          .fontSize(12.5).fontWeight(FontWeight.Medium)
          .fontColor(INK[this.theme]).maxLines(2).textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ top: 12, bottom: 10, left: 6, right: 6 })
    .borderRadius(16)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(this.hoveredAppKey === applicationKey(app) ? HOVER_FILL[this.theme] : Color.Transparent)
    .accessibilityText(app.title)
    .id('mine-guest-application')
    .hitTestBehavior(HitTestMode.Block)
    .onHover((hovered: boolean) => {
      const key = applicationKey(app);
      if (hovered) { this.hoveredAppKey = key; }
      else if (this.hoveredAppKey === key) { this.hoveredAppKey = ''; }
    })
    .onMouse((event: MouseEvent) => {
      if (event.button === MouseButton.Right && event.action === MouseAction.Release) {
        this.openAppContextMenu(app);
        event.stopPropagation();
      }
    })
    .priorityGesture(
      LongPressGesture({ repeat: false, duration: 380 })
        .onAction(() => {
          this.openAppContextMenu(app);
        })
    )
    .onClick(() => {
      if (this.suppressNextTileClick) {
        this.suppressNextTileClick = false;
        return;
      }
      this.appsPopoverVisible = false;
      void this.launchDesktopApp(this.graphicsSurface, app);
    })
  }

  @Builder
  appsPopoverOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor(this.theme === 2 ? '#52000000' : '#280B1426')
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => { this.appsPopoverVisible = false; })

      Column() {
        // Header: Apps + Spotlight Search + Settings
        Row({ space: 12 }) {
          Row({ space: 8 }) {
            Text('Apps')
              .fontSize(18).fontWeight(FontWeight.Bold)
              .fontColor(INK[this.theme]).maxLines(1).id('hsm-product-name')
          }.layoutWeight(1)

          Search({ value: this.query, placeholder: '搜索应用' })
            .placeholderColor(SECONDARY[this.theme])
            .searchIcon({ color: SECONDARY[this.theme] })
            .textFont({ size: 13.5 })
            .fontColor(INK[this.theme])
            .backgroundColor(CONTROL[this.theme])
            .border({ width: 0.8, color: OUTLINE[this.theme] })
            .height(34).borderRadius(17)
            .width(this.graphicsWidth >= 640 ? 250 : 164)
            .onChange((value: string) => { this.query = value; })
            .id('hsm-search')

          Row({ space: 8 }) {
            Blank()
            Button({ type: ButtonType.Capsule }) {
              Row({ space: 5 }) {
                SymbolGlyph($r('sys.symbol.gearshape')).fontSize(14.5).fontColor([INK[this.theme]])
                if (this.graphicsWidth >= 640) {
                  Text('设置').fontSize(13).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
                }
              }.padding({ left: 10, right: 10 })
            }
            .height(32)
            .backgroundColor(CONTROL[this.theme])
            .border({ width: 0.8, color: OUTLINE[this.theme] })
            .accessibilityText('设置')
            .onClick(() => this.openSettingsDrawer())
          }.layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 22, right: 22, top: 18, bottom: 14 })

        Divider().strokeWidth(0.5).color(OUTLINE[this.theme]).margin({ left: 20, right: 20 })

        if (this.bannerText.length > 0) {
          Row({ space: 8 }) {
            if (this.importing) {
              LoadingProgress().width(16).height(16).color(ACCENT_FILL[this.theme])
            }
            Text(this.bannerText)
              .fontSize(12.5)
              .fontColor(this.bannerError ? DESTRUCTIVE[this.theme] : SECONDARY[this.theme])
              .layoutWeight(1).maxLines(2)
            if (!this.importing) {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.xmark')).fontSize(12).fontColor([SECONDARY[this.theme]])
              }
              .width(24).height(24).backgroundColor(Color.Transparent)
              .onClick(() => { this.bannerText = ''; })
            }
          }
          .width('100%').padding({ left: 22, right: 18, top: 8, bottom: 4 })
        }

        if (this.applications.some((app: GuestApplication) => this.matchesQuery(app.title))) {
          Grid() {
            ForEach(this.applications, (app: GuestApplication) => {
              if (this.matchesQuery(app.title)) {
                GridItem() { this.appsPopoverTile(app) }
              }
            }, (app: GuestApplication) => applicationKey(app))
          }
          .columnsTemplate(this.columnCount())
          .columnsGap(8).rowsGap(14)
          .width('100%').layoutWeight(1)
          .padding({ left: 20, right: 20, top: 18, bottom: 16 })
        } else if (this.query.trim().length > 0) {
          Column({ space: 8 }) {
            Text('没有找到“' + this.query.trim() + '”')
              .fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
            Text('尝试更换关键词，或在设置侧栏导入新的 .app 应用')
              .fontSize(12.5).fontColor(SECONDARY[this.theme])
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Column({ space: 12 }) {
            Text('尚未导入 macOS 应用')
              .fontSize(15.5).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
            Text('前往系统设置选择本地 .app 应用包即可运行')
              .fontSize(12.5).fontColor(SECONDARY[this.theme])
            Button('导入 macOS 应用 (.app)', { type: ButtonType.Capsule })
              .height(36).padding({ left: 18, right: 18 }).fontSize(13.5).fontWeight(FontWeight.Medium)
              .fontColor(Color.White).backgroundColor(ACCENT_FILL[this.theme])
              .onClick(() => this.openSettingsDrawer())
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        }

        Row() {
          Text('共 ' + this.applications.length + ' 个应用 · 长按或右键应用图标可打开本地文档')
            .fontSize(11.5).fontColor(SECONDARY[this.theme]).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.runtimeAvailable) {
            Button('导入应用…', { type: ButtonType.Normal })
              .height(26).padding({ left: 10, right: 10 }).borderRadius(8)
              .fontSize(12).fontWeight(FontWeight.Medium).fontColor(ACCENT_TEXT[this.theme])
              .backgroundColor(Color.Transparent)
              .onClick(() => this.openSettingsDrawer())
          }
        }
        .width('100%')
        .padding({ left: 22, right: 18, top: 8, bottom: 12 })
        .border({ width: { top: 0.5 }, color: OUTLINE[this.theme] })
      }
      .width(this.popoverWidth())
      .height(this.popoverHeight())
      .margin({ bottom: DOCK_HEIGHT / 2 })
      .borderRadius(26).clip(true)
      .backgroundColor(this.frostedGlass ? POPOVER_GLASS[this.theme] : SURFACE[this.theme])
      .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Regular : BlurStyle.NONE,
        { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.68 })
      .border({ width: 1, color: TOOL_EDGE[this.theme] })
      .shadow({ radius: 44, offsetY: 16, color: this.theme === 2 ? '#80000000' : '#380E1B33' })
      .transition(this.modalEffect())
      .onClick(() => {})
      .id('mine-apps-popover')
    }
    .width('100%').height('100%')
  }

  // ---- Reliable macOS App Context Menu Overlay (Long-Press + Right-Click) ----

  @Builder
  appContextMenuOverlay() {
    if (this.contextMenuApp) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%').height('100%')
          .backgroundColor('#42000000')
          .hitTestBehavior(HitTestMode.Block)
          .onClick(() => this.closeAppContextMenu())

        Column({ space: 6 }) {
          Row({ space: 12 }) {
            GuestApplicationIcon({
              app: this.contextMenuApp,
              iconSize: 42,
              fallbackColor: ACCENT_FILL[this.theme]
            })
            Column({ space: 2 }) {
              Text(this.contextMenuApp.title)
                .fontSize(15).fontWeight(FontWeight.Bold).fontColor(INK[this.theme]).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.contextMenuApp.identifier || 'macOS 应用程序')
                .fontSize(11.5).fontColor(SECONDARY[this.theme]).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          }
          .width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })

          Divider().strokeWidth(0.5).color(OUTLINE[this.theme])

          Button('打开 ' + this.contextMenuApp.title, { type: ButtonType.Normal })
            .width('100%').height(38).borderRadius(10)
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
            .backgroundColor(CONTROL[this.theme])
            .id('mine-context-open-app')
            .onClick(() => {
              const target = this.contextMenuApp;
              this.closeAppContextMenu();
              if (target) { void this.launchDesktopApp(this.graphicsSurface, target); }
            })

          if (this.runningApplications.includes(applicationKey(this.contextMenuApp))) {
            if (applicationKey(this.contextMenuApp) === this.activeApp) {
              Button('拆出当前窗口', { type: ButtonType.Normal })
                .width('100%').height(36).borderRadius(10).fontSize(14)
                .fontColor(INK[this.theme]).backgroundColor(CONTROL[this.theme])
                .id('mine-context-detach-window')
                .onClick(() => { this.closeAppContextMenu(); void this.detachActiveWindow(); })
            }
            Button('退出 ' + this.contextMenuApp.title, { type: ButtonType.Normal })
              .width('100%').height(36).borderRadius(10).fontSize(14)
              .fontColor(INK[this.theme]).backgroundColor(CONTROL[this.theme])
              .id('mine-context-quit-app')
              .onClick(() => {
                if (this.contextMenuApp) { this.quitApplication(applicationKey(this.contextMenuApp), false); }
              })
            Button('强制退出…', { type: ButtonType.Normal })
              .width('100%').height(36).borderRadius(10).fontSize(14)
              .fontColor(DESTRUCTIVE[this.theme]).backgroundColor(CONTROL[this.theme])
              .id('mine-context-force-quit')
              .onClick(() => {
                const target = this.contextMenuApp;
                if (!target) { return; }
                this.getUIContext().showAlertDialog({
                  title: '强制退出 ' + target.title + '？', message: '未保存的更改可能丢失。',
                  primaryButton: { value: '取消', action: () => {} },
                  secondaryButton: { value: '强制退出', action: () => this.quitApplication(applicationKey(target), true) }
                });
              })
          }
          if (this.contextMenuApp.installation) {
            Button('打开本地文档…', { type: ButtonType.Normal })
              .width('100%').height(38).borderRadius(10)
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
              .backgroundColor(ACCENT_FILL[this.theme])
              .id('mine-context-open-document')
              .onClick(() => {
                const target = this.contextMenuApp;
                if (target) { void this.openDocumentForApp(target); }
              })

            Button('导出应用文档…', { type: ButtonType.Normal })
              .width('100%').height(36).borderRadius(10).fontSize(14)
              .fontColor(INK[this.theme]).backgroundColor(CONTROL[this.theme])
              .id('mine-context-export-document')
              .onClick(() => {
                const target = this.contextMenuApp;
                if (target) { void this.showGuestDocuments(target, ''); }
              })

            Divider().strokeWidth(0.5).color(OUTLINE[this.theme]).margin({ top: 2, bottom: 2 })

            Button('移除应用', { type: ButtonType.Normal })
              .width('100%').height(36).borderRadius(10)
              .fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(DESTRUCTIVE[this.theme])
              .backgroundColor(CONTROL[this.theme])
              .id('mine-context-remove-app')
              .onClick(() => {
                const target = this.contextMenuApp;
                if (target) { void this.removeImportedApplication(target); }
              })
          }

          Button('取消', { type: ButtonType.Normal })
            .width('100%').height(34).borderRadius(10)
            .fontSize(13).fontColor(SECONDARY[this.theme])
            .backgroundColor(Color.Transparent)
            .onClick(() => this.closeAppContextMenu())
        }
        .width(292).padding(12).borderRadius(20)
        .backgroundColor(this.frostedGlass ? POPOVER_GLASS[this.theme] : SURFACE[this.theme])
        .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Regular : BlurStyle.NONE,
          { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.72 })
        .border({ width: 1, color: TOOL_EDGE[this.theme] })
        .shadow({ radius: 34, offsetY: 12, color: '#52000000' })
        .transition(this.modalEffect())
        .onClick(() => {})
        .id('mine-app-context-menu')
      }.width('100%').height('100%')
    }
  }

  @Builder
  guestDocumentsOverlay() {
    Stack() {
      Column()
        .width('100%').height('100%').backgroundColor('#52000000')
        .onClick(() => this.closeGuestDocuments())
      Column({ space: 12 }) {
        Row({ space: 10 }) {
          if (this.documentFolder) {
            Button('上一级', { type: ButtonType.Normal })
              .height(32).borderRadius(8).backgroundColor(CONTROL[this.theme]).fontColor(INK[this.theme])
              .onClick(() => {
                if (this.documentsApp) {
                  void this.showGuestDocuments(this.documentsApp,
                    this.documentFolder.substring(0, Math.max(0, this.documentFolder.lastIndexOf('/'))));
                }
              })
          }
          Text((this.documentsApp?.title ?? '') + ' · 文档')
            .fontSize(17).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Button('关闭', { type: ButtonType.Normal })
            .height(32).borderRadius(8).backgroundColor(CONTROL[this.theme]).fontColor(INK[this.theme])
            .onClick(() => this.closeGuestDocuments())
        }.width('100%')
        if (this.documentFolder) {
          Text(this.documentFolder).fontSize(12).fontColor(SECONDARY[this.theme])
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
        if (this.documentsBusy) { LoadingProgress().width(24).height(24) }
        if (!this.documentsBusy && !this.documents.length) {
          Text('此目录没有可导出的文件').fontSize(14).fontColor(SECONDARY[this.theme])
            .padding({ top: 20, bottom: 20 })
        }
        List({ space: 5 }) {
          ForEach(this.documents, (entry: GuestDocumentEntry) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  Text(entry.name).layoutWeight(1).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(INK[this.theme])
                  Text(entry.directory ? '›' : '导出').fontSize(13).fontColor(ACCENT_TEXT[this.theme])
                }.width('100%')
              }
              .width('100%').height(38).padding({ left: 12, right: 12 })
              .borderRadius(8).backgroundColor(CONTROL[this.theme]).enabled(!this.documentsBusy)
              .onClick(() => { void this.selectGuestDocument(entry); })
            }
          }, (entry: GuestDocumentEntry) => entry.name)
        }.width('100%').layoutWeight(1)
      }
      .width(Math.min(460, this.graphicsWidth - 32)).height('64%')
      .padding(16).borderRadius(16).backgroundColor(SURFACE[this.theme])
      .onClick(() => {})
      .id('mine-guest-documents')
    }.width('100%').height('100%')
  }

  // ---- macOS System Settings Sidebar ----

  @Builder
  sectionHeader(title: string) {
    Text(title)
      .fontSize(12).fontWeight(FontWeight.Medium)
      .fontColor(SECONDARY[this.theme])
      .padding({ left: 6, top: 6, bottom: 2 })
  }

  @Builder
  segmentedChoices(label: string, labels: string[], currentIndex: number, onSelect: (index: number) => void) {
    Column({ space: 7 }) {
      Text(label).fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
      Row({ space: 4 }) {
        ForEach(labels, (choice: string, index: number) => {
          Button(choice, { type: ButtonType.Normal })
            .height(30).layoutWeight(1).fontSize(12.5).borderRadius(7)
            .fontWeight(index === currentIndex ? FontWeight.Medium : FontWeight.Regular)
            .backgroundColor(index === currentIndex ? ACCENT_FILL[this.theme] : Color.Transparent)
            .fontColor(index === currentIndex ? Color.White : INK[this.theme])
            .accessibilitySelected(index === currentIndex)
            .onClick(() => onSelect(index))
        }, (choice: string) => choice)
      }
      .width('100%').padding(3).borderRadius(9).backgroundColor(CONTROL[this.theme])
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  settingToggle(label: string, isOn: boolean, onChange: (enabled: boolean) => void) {
    Row() {
      Text(label).layoutWeight(1).fontSize(14).fontColor(INK[this.theme])
      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor(ACCENT_FILL[this.theme]).accessibilityText(label)
        .onChange((enabled: boolean) => onChange(enabled))
    }.width('100%').height(40)
  }

  @Builder
  settingsDrawerOverlay() {
    Stack({ alignContent: Alignment.End }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#38000000')
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => this.closeSettingsDrawer())

      Column({ space: 10 }) {
        Row() {
          Text('系统设置').fontSize(20).fontWeight(FontWeight.Bold).fontColor(INK[this.theme]).layoutWeight(1)
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([INK[this.theme]])
          }
          .width(34).height(34).backgroundColor(CONTROL[this.theme])
          .accessibilityText('关闭设置').id('hsm-close-settings').onClick(() => this.closeSettingsDrawer())
        }.width('100%').padding({ bottom: 4 })

        Scroll() {
          Column({ space: 10 }) {
            this.sectionHeader('应用管理')
            Column({ space: 10 }) {
              if (this.runtimeAvailable) {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 8 }) {
                    if (this.importing) {
                      LoadingProgress().width(16).height(16).color(Color.White)
                    } else {
                      SymbolGlyph($r('sys.symbol.folder')).fontSize(16).fontColor([Color.White])
                    }
                    Text(this.importing ? '正在导入 macOS 应用…' : applicationImportLabel())
                      .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
                  }.justifyContent(FlexAlign.Center).width('100%')
                }
                .id('mine-import-app').width('100%').height(40).borderRadius(10)
                .backgroundColor(ACCENT_FILL[this.theme]).enabled(!this.importing)
                .onClick(() => { void this.importNewApplication(); })
              } else {
                Text('运行时尚未就绪，暂不可导入应用').fontSize(13).fontColor(SECONDARY[this.theme])
              }

              if (this.installedApplications().length > 0) {
                Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
                Text('已导入应用').fontSize(12).fontColor(SECONDARY[this.theme])
                Column({ space: 6 }) {
                  ForEach(this.installedApplications(), (app: GuestApplication) => {
                    Row({ space: 8 }) {
                      GuestApplicationIcon({ app: app, iconSize: 28, fallbackColor: ACCENT_FILL[this.theme] })
                      Text(app.title).fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
                        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Button('打开文档', { type: ButtonType.Capsule })
                        .height(27).fontSize(11.5).fontColor(ACCENT_TEXT[this.theme])
                        .backgroundColor(CONTROL[this.theme]).padding({ left: 9, right: 9 })
                        .id('mine-open-guest-document')
                        .onClick(() => { void this.openDocumentForApp(app); })
                      Button('移除', { type: ButtonType.Capsule })
                        .height(27).fontSize(11.5).fontColor(DESTRUCTIVE[this.theme])
                        .backgroundColor(CONTROL[this.theme]).padding({ left: 9, right: 9 })
                        .onClick(() => { void this.removeImportedApplication(app); })
                    }.width('100%').padding({ top: 3, bottom: 3 })
                  }, (app: GuestApplication) => applicationKey(app))
                }.width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start).width('100%').padding(12)
            .backgroundColor(SURFACE[this.theme]).borderRadius(14)
            .border({ width: 0.8, color: OUTLINE[this.theme] })

            this.sectionHeader('外观与显示')
            Column({ space: 10 }) {
              this.segmentedChoices('外观主题', THEME_LABELS, this.theme,
                (index: number) => this.saveAppearance('theme', index))
              this.segmentedChoices('Apps 图标大小', SIZE_LABELS, this.iconSize,
                (index: number) => this.saveAppearance('iconSize', index))
              Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
              this.settingToggle('毛玻璃材质', this.frostedGlass,
                (enabled: boolean) => this.saveAppearance('blur', enabled))
              this.settingToggle('过渡动画', this.motion,
                (enabled: boolean) => this.saveAppearance('motion', enabled))
            }
            .alignItems(HorizontalAlign.Start).width('100%').padding(12)
            .backgroundColor(SURFACE[this.theme]).borderRadius(14)
            .border({ width: 0.8, color: OUTLINE[this.theme] })

            this.sectionHeader('桌面工作台')
            Column({ space: 10 }) {
              this.segmentedChoices('桌面缩放', ['100%', '125%', '150%', '175%'],
                Math.max(0, DESKTOP_SCALES.indexOf(this.desktopScale)),
                (index: number) => this.saveAppearance('desktopScale', DESKTOP_SCALES[index]))
              Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
              this.settingToggle('触控板指针模式', this.touchpad,
                (enabled: boolean) => this.saveAppearance('desktopTouchpad', enabled))
              Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
              Button('打开鼠标控制面板', { type: ButtonType.Normal })
                .id('mine-desktop-controls').width('100%').height(34).borderRadius(9)
                .fontSize(13).fontColor(INK[this.theme]).backgroundColor(CONTROL[this.theme])
                .onClick(() => this.toggleDesktopControls())
            }
            .alignItems(HorizontalAlign.Start).width('100%').padding(12)
            .backgroundColor(SURFACE[this.theme]).borderRadius(14)
            .border({ width: 0.8, color: OUTLINE[this.theme] })

            this.sectionHeader('高级与诊断')
            Button({ type: ButtonType.Normal }) {
              Row() {
                Column({ space: 2 }) {
                  Text('开发者与运行时诊断').fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
                  Text('Mach-O 探针、ARM64 检查与性能基准')
                    .fontSize(12).fontColor(SECONDARY[this.theme])
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Text('›').fontSize(18).fontColor(SECONDARY[this.theme])
              }.width('100%')
            }
            .width('100%').padding(12).borderRadius(14)
            .backgroundColor(SURFACE[this.theme])
            .border({ width: 0.8, color: OUTLINE[this.theme] })
            .id('mine-open-diagnostics')
            .onClick(() => this.openDiagnosticsModal())
          }.width('100%').padding({ bottom: 16 })
        }.layoutWeight(1).scrollBar(BarState.Off)
      }
      .width(this.graphicsWidth >= 700 ? 356 : Math.min(340, Math.max(280, this.graphicsWidth - 24)))
      .height('100%').padding(18)
      .backgroundColor(this.frostedGlass ? POPOVER_GLASS[this.theme] : SURFACE[this.theme])
      .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Regular : BlurStyle.NONE,
        { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.7 })
      .border({ width: { left: 1 }, color: TOOL_EDGE[this.theme] })
      .shadow({ radius: 34, offsetX: -10, color: '#38000000' })
      .transition(this.drawerEffect())
      .onClick(() => {})
      .id('hsm-settings-drawer')
    }.width('100%').height('100%')
  }

  // ---- Separate Developer & Runtime Diagnostics Modal ----

  @Builder
  diagnosticRow(title: string, subtitle: string, buttonId: string, busy: boolean, onRun: () => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
        Text(subtitle).fontSize(12).fontColor(SECONDARY[this.theme]).maxLines(2)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Button(busy ? '运行中…' : '运行', { type: ButtonType.Capsule })
        .height(30).padding({ left: 14, right: 14 }).fontSize(12.5).fontWeight(FontWeight.Medium)
        .fontColor(Color.White).backgroundColor(ACCENT_FILL[this.theme])
        .enabled(!this.probeRunning && !this.geekbenchBusy)
        .id(buttonId)
        .onClick(onRun)
    }
    .width('100%').padding({ top: 10, bottom: 10, left: 12, right: 12 })
    .backgroundColor(SURFACE[this.theme]).borderRadius(12)
    .border({ width: 0.8, color: OUTLINE[this.theme] })
  }

  @Builder
  diagnosticsModalOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor('#55000000')
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => { this.showDiagnostics = false; })

      Column({ space: 12 }) {
        Row() {
          Column({ space: 2 }) {
            Text('开发者与运行时诊断').fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK[this.theme])
            Text('与日常 macOS 桌面分离的底层兼容性验证工具')
              .fontSize(12).fontColor(SECONDARY[this.theme])
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([INK[this.theme]])
          }
          .width(32).height(32).backgroundColor(CONTROL[this.theme])
          .accessibilityText('关闭诊断面板')
          .onClick(() => { this.showDiagnostics = false; })
        }.width('100%')

        Divider().strokeWidth(0.5).color(OUTLINE[this.theme])

        Scroll() {
          Column({ space: 8 }) {
            if (this.runtimeAvailable) {
              this.diagnosticRow('ARM64 运行时检查', '验证 ARM64 Mach-O 加载、动态链接与基础框架',
                'mine-diag-runtime', this.probeRunning, () => { void this.startProbe(true, false); })
              this.diagnosticRow('ARM64 启动诊断', '带异常与调用追踪的详细启动诊断日志',
                'mine-diag-calls', this.probeRunning, () => { void this.startProbe(true, true); })
            }
            if (this.developerMode) {
              this.diagnosticRow('Mach-O 探针', 'Native Child Process 与动态库最小链路自检',
                'mine-diag-probe', this.probeRunning, () => { void this.startProbe(false, false); })
            }
            if (this.geekbenchAvailable) {
              this.diagnosticRow('Geekbench 7 CPU', '运行单核 / 多核 CPU 基准测试',
                'mine-diag-geekbench', this.geekbenchBusy, () => { void this.launchGeekbench(true); })
              this.diagnosticRow('Geekbench 7 系统信息', '采集 Guest 看到的硬件与系统参数',
                'mine-diag-sysinfo', this.geekbenchBusy, () => { void this.launchGeekbench(false); })
            }

            if (this.probeResult.length > 0) {
              Column({ space: 6 }) {
                Row() {
                  Text(this.probeFailed ? '诊断异常' : '诊断输出')
                    .fontSize(12).fontWeight(FontWeight.Medium)
                    .fontColor(this.probeFailed ? DESTRUCTIVE[this.theme] : SECONDARY[this.theme])
                    .layoutWeight(1)
                  Button('清除', { type: ButtonType.Normal })
                    .height(24).fontSize(11.5).fontColor(SECONDARY[this.theme])
                    .backgroundColor(Color.Transparent)
                    .onClick(() => { this.probeResult = ''; this.probeFailed = false; })
                }.width('100%')
                Text(this.probeResult)
                  .fontSize(12).fontColor(this.probeFailed ? DESTRUCTIVE[this.theme] : INK[this.theme])
                  .width('100%').id('mine-probe-result')
              }
              .width('100%').padding(12).borderRadius(12)
              .backgroundColor(CONTROL[this.theme])
              .border({ width: 0.8, color: OUTLINE[this.theme] })
            }
          }.width('100%')
        }.layoutWeight(1).scrollBar(BarState.Auto)
      }
      .width(this.graphicsWidth >= 680 ? 540 : Math.max(300, this.graphicsWidth - 32))
      .height(this.graphicsHeight >= 520 ? '74%' : '86%')
      .constraintSize({ maxHeight: 600 })
      .padding(20).borderRadius(22)
      .backgroundColor(this.frostedGlass ? POPOVER_GLASS[this.theme] : SURFACE[this.theme])
      .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Regular : BlurStyle.NONE,
        { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.7 })
      .border({ width: 1, color: TOOL_EDGE[this.theme] })
      .shadow({ radius: 36, offsetY: 14, color: '#55000000' })
      .transition(this.modalEffect())
      .onClick(() => {})
      .id('mine-diagnostics-modal')
    }.width('100%').height('100%')
  }

  // ---- Main Desktop Workspace ----

  @Builder
  desktopWorkspace() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.guestSurface()
      this.desktopInput()
      if (this.cursorVisible && this.cursorX >= 0 && this.cursorY >= 0) {
        Text('➤').fontSize(21).fontColor(Color.White).textShadow({ radius: 2, color: Color.Black,
          offsetX: 1, offsetY: 1 }).rotate({ angle: -135 })
          .position({ x: this.cursorX - 3, y: this.cursorY - 4 }).hitTestBehavior(HitTestMode.None)
          .id('mine-desktop-cursor')
      }
      if (this.controlsExpanded) { this.desktopControls() }
      if (this.failed) {
        Text(this.result).fontSize(13).fontColor(Color.White).maxLines(2)
          .padding(10).borderRadius(12).backgroundColor('#D0322940')
          .position({ x: 12, y: Math.max(64, this.graphicsHeight - 108) })
          .id('mine-desktop-error')
          .onClick(() => { this.failed = false; })
      }
      if (this.appsPopoverVisible) { this.appsPopoverOverlay() }
      this.desktopDock()
      if (this.dockHover) { this.dockTooltip() }
    }.width('100%').layoutWeight(1).clip(true)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        this.menuBar()
        this.desktopWorkspace()
      }.width('100%').height('100%')

      if (this.menuPath) {
        ApplicationMenuPopover({
          guestMenu: this.guestMenu, menuPath: this.menuPath, menuX: this.menuX,
          theme: this.theme, availableWidth: this.graphicsWidth, availableHeight: this.graphicsHeight,
          openMenu: (path: string) => this.openApplicationMenu(path),
          chooseItem: (item: DesktopMenuItem) => { void this.chooseApplicationMenuItem(item); }
        })
      }
      if (this.settingsOpen) { this.settingsDrawerOverlay() }
      if (this.showDiagnostics) { this.diagnosticsModalOverlay() }
      if (this.contextMenuApp) { this.appContextMenuOverlay() }
      if (this.documentsApp) { this.guestDocumentsOverlay() }
    }
    .width('100%').height('100%').clip(true)
    .backgroundColor(GLASS[this.theme])
    .onMouse((event: MouseEvent) => this.releaseMouseOverControls(event))
  }
}
