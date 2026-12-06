import { window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { KeyCode } from '@kit.InputKit';
import { detachedWindowStatus, rehostWindow, sendKey, sendScroll, sendWindowInput } from 'libmine_ohos_host.so';
import { applicationKey, isOpenDocumentShortcut, listApplications, openDesktopDocument } from '../launcher/ApplicationLibrary';
import { ApplicationMenuPopover, ApplicationMenuTitles, DesktopGuestMenu, DesktopMenuItem, GuestMenuSession,
  MENU_BAR_HEIGHT } from '../launcher/ApplicationMenu';
import { DesktopWindowHost } from '../launcher/DesktopWindowHost';
import { LauncherPreferences } from '../launcher/LauncherPreferences';
import { MENUBAR_BG, MENUBAR_INK, MENUBAR_EDGE, HOVER_FILL } from '../launcher/LauncherPalette';
import { GuestApplication } from '../launcher/RuntimeProbe';
import { DirectTouchPress, ThreeFingerSwipe } from '../launcher/ThreeFingerSwipe';

@Entry(LocalStorage.getShared())
@Component
struct DetachedApplication {
  @LocalStorageProp('desktopSurface') private desktop: string = '';
  @LocalStorageProp('detachedWindowName') private hostName: string = '';
  @LocalStorageProp('fullscreenToken') private fullscreenToken: string = '';
  @LocalStorageProp('fullscreenScale') private fullscreenScale: number = 100;
  @State private failed: boolean = false;
  @State private menuVisible: boolean = false;
  @State private guestMenu: DesktopGuestMenu | null = null;
  @State private menuAppKey: string = '';
  @State private menuApplications: GuestApplication[] = [];
  @State private menuPath: string = '';
  @State private menuX: number = 12;
  private menuDismissButton: MouseButton = MouseButton.None;
  private menuTheme: number = 0;
  private menuSession: GuestMenuSession = new GuestMenuSession(() => this.desktop,
    (key: string, menu: DesktopGuestMenu | null, path: string) => {
      this.menuAppKey = key;
      this.guestMenu = menu;
      this.menuPath = path;
    }, () => this.fullscreenToken);
  private controller: XComponentController = new XComponentController();
  private surface: string = '';
  @State private surfaceWidth: number = 0;
  @State private surfaceHeight: number = 0;
  private statusTimer: number = -1;
  private pickingDocument: boolean = false;
  private openShortcutDown: boolean = false;
  private touchId: number = -1;
  private swipe: ThreeFingerSwipe = new ThreeFingerSwipe();
  private directTouch: DirectTouchPress = new DirectTouchPress();

  aboutToAppear(): void {
    if (this.fullscreenToken) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.menuTheme = LauncherPreferences.load(context).theme;
      void listApplications(context).then((apps: GuestApplication[]) => { this.menuApplications = apps; })
        .catch(() => {});
    }
  }

  private showMenu(): void {
    this.menuSession.refresh();
    this.menuVisible = true;
  }

  private async chooseApplicationMenuItem(item: DesktopMenuItem): Promise<void> {
    const app = this.menuApplications.find((candidate: GuestApplication) => applicationKey(candidate) === this.menuAppKey);
    if (!item.enabled || item.submenu || item.shortcut !== '⌘O' || !this.guestMenu?.acceptsDocuments ||
        !app?.installation) {
      if (this.menuSession.choose(item)) { this.hideMenu(); }
      return;
    }
    await this.pickApplicationDocument(app.installation);
  }

  private async pickApplicationDocument(installation: string): Promise<void> {
    if (this.pickingDocument) { return; }
    this.hideMenu();
    this.pickingDocument = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      if (await openDesktopDocument(context, this.desktop, installation)) {
        await DesktopWindowHost.focusFullscreen('');
      }
    }
    catch (error) { this.getUIContext().getPromptAction().showToast({ message: (error as Error).message }); }
    finally { this.pickingDocument = false; }
  }

  private hideMenu(): void {
    if (!this.menuVisible) { return; }
    this.menuSession.close();
    this.menuVisible = false;
  }

  private showDesktop(): void {
    this.hideMenu();
    void DesktopWindowHost.focusFullscreen('').catch(() => {});
  }

  private exitFullscreen(): boolean {
    this.hideMenu();
    return !!this.surface && sendWindowInput(this.surface, 0, 0, 0, 0, 7);
  }

  private attach(): void {
    this.surface = this.controller.getXComponentSurfaceId();
    this.failed = !(this.fullscreenToken ? rehostWindow(this.desktop, this.surface, true, this.fullscreenToken) :
      rehostWindow(this.desktop, this.surface, true));
    if (this.failed) { return; }
    if (this.fullscreenToken) { DesktopWindowHost.attachSurface(this.fullscreenToken, this.surface); }
    this.resizeFullscreen();
    const deadline = Date.now() + 3000;
    let refreshed = false;
    this.statusTimer = setInterval(() => {
      const status = detachedWindowStatus(this.surface);
      if (status === 1 && this.fullscreenToken && !refreshed) {
        refreshed = true;
        sendWindowInput(this.surface, 0, 0, 0, 0, 5);
      }
      if (this.menuVisible) { this.menuSession.refresh(); }
      if (status < 0 || (status === 0 && Date.now() >= deadline)) {
        this.failed = true;
        this.release();
      }
    }, 200);
  }

  private resizeFullscreen(): void {
    if (!this.fullscreenToken || !this.surface || !this.surfaceWidth || !this.surfaceHeight) { return; }
    const ui = this.getUIContext();
    const scale = this.fullscreenScale / 100;
    sendWindowInput(this.surface, 0, 0,
      Math.min(4096, Math.round(ui.vp2px(this.surfaceWidth) / scale)),
      Math.min(4096, Math.round(ui.vp2px(this.surfaceHeight) / scale)), 2);
  }

  private release(): void {
    this.hideMenu();
    this.directTouch.cancel();
    this.touchId = -1;
    if (this.statusTimer >= 0) { clearInterval(this.statusTimer); this.statusTimer = -1; }
    if (this.surface) { rehostWindow(this.desktop, this.surface, false); }
    this.surface = '';
  }

  private async returnToDesktop(): Promise<void> {
    this.release();
    await window.findWindow(this.hostName).destroyWindow();
  }

  private pointer(x: number, y: number, button: number): void {
    if (!this.surface || !this.surfaceWidth || !this.surfaceHeight) { return; }
    if (button > 0) { this.getUIContext().getFocusController().requestFocus(this.hostName); }
    sendWindowInput(this.surface, x, y, this.surfaceWidth, this.surfaceHeight, button);
  }

  private forwardMouse(event: MouseEvent): void {
    if (this.fullscreenToken && !this.failed && event.action === MouseAction.Move && event.button === MouseButton.None &&
        (event.source === SourceType.Mouse || event.sourceTool === SourceTool.MOUSE || event.sourceTool === SourceTool.TOUCHPAD)) {
      if (!this.menuVisible && event.y <= 4) { this.showMenu(); }
      else if (this.menuVisible && !this.menuPath && event.y > MENU_BAR_HEIGHT + 4) {
        this.hideMenu();
      }
    }
    if (event.action === MouseAction.Press) {
      const wasOpen = !!this.menuPath;
      this.hideMenu();
      if (wasOpen) {
        this.menuDismissButton = event.button;
        event.stopPropagation();
        return;
      }
    } else if (event.action === MouseAction.Release && event.button !== MouseButton.None &&
        this.menuDismissButton === event.button) {
      this.menuDismissButton = MouseButton.None;
      event.stopPropagation();
      return;
    }
    let button = event.button === MouseButton.Left ? 0x110 : event.button === MouseButton.Right ? 0x111 : 0;
    if (event.action === MouseAction.Release) { button = -button; }
    else if (event.action !== MouseAction.Press) { button = 0; }
    this.pointer(event.x, event.y, button);
    event.stopPropagation();
  }

  private forwardTouch(event: TouchEvent): void {
    if (event.source === SourceType.Mouse) { return; }
    if (this.fullscreenToken && this.swipe.handle(event,
      () => {
        this.hideMenu();
        this.directTouch.cancel();
        this.touchId = -1;
        if (this.surface) { sendWindowInput(this.surface, 0, 0, 0, 0, 6); }
      },
      (direction: number) => { void DesktopWindowHost.swipe(this.fullscreenToken, direction).catch(() => {}); })) {
      event.stopPropagation();
      return;
    }
    if (event.type === TouchType.Down && this.touchId < 0 && event.changedTouches.length) {
      const point = event.changedTouches[0];
      if (this.fullscreenToken && !this.failed && event.touches.length === 1 && point.y <= 6) {
        this.showMenu();
        event.stopPropagation();
        return;
      }
      this.hideMenu();
      this.touchId = point.id;
      const x = point.x;
      const y = point.y;
      if (this.fullscreenToken) { this.directTouch.start(x, y, () => this.pointer(x, y, 0x110)); }
      else { this.pointer(x, y, 0x110); }
    } else if (event.type === TouchType.Cancel) {
      this.directTouch.cancel();
      this.touchId = -1;
      if (this.surface) { sendWindowInput(this.surface, 0, 0, 0, 0, 6); }
    } else {
      const point = event.changedTouches.find((touch: TouchObject) => touch.id === this.touchId);
      if (!point) { return; }
      if (event.type === TouchType.Up) {
        this.directTouch.flush();
        this.touchId = -1;
        this.pointer(point.x, point.y, -0x110);
      } else if (event.type === TouchType.Move) {
        if (event.touches.length === 1) { this.directTouch.move(point.x, point.y); }
        this.pointer(point.x, point.y, 0);
      }
    }
    event.stopPropagation();
  }

  private forwardScroll(event: AxisEvent): void {
    if (!this.surface || !this.surfaceWidth || !this.surfaceHeight) { return; }
    const ended = event.action === AxisAction.END || event.action === AxisAction.CANCEL;
    sendScroll(this.surface, event.x, event.y, this.surfaceWidth, this.surfaceHeight, event.getHorizontalAxisValue(),
      event.getVerticalAxisValue(), event.sourceTool !== SourceTool.TOUCHPAD, ended);
  }

  @Builder
  applicationSurface() {
    Column() {
      if (!this.fullscreenToken || this.failed) {
        Row() {
          Button('收回桌面').id('mine-return-detached').onClick(() => { void this.returnToDesktop(); })
          if (this.failed) { Text('窗口连接失败') }
        }.padding(6)
      }
      XComponent({ id: this.hostName, type: XComponentType.SURFACE, controller: this.controller })
        .id(this.hostName).focusable(true).defaultFocus(true)
        .width('100%').layoutWeight(1).backgroundColor(Color.Black)
        .onLoad(() => this.attach())
        .onDestroy(() => this.release())
        .onAreaChange((_old: Area, area: Area) => {
          this.surfaceWidth = Number(area.width);
          this.surfaceHeight = Number(area.height);
          this.resizeFullscreen();
        })
        .onMouse((event: MouseEvent) => this.forwardMouse(event))
        .onTouch((event: TouchEvent) => this.forwardTouch(event))
        .onAxisEvent((event: AxisEvent) => this.forwardScroll(event))
        .onKeyEvent((event: KeyEvent): boolean => {
          if (event.keyCode === KeyCode.KEYCODE_O) {
            if (this.openShortcutDown && event.type === KeyType.Up) {
              this.openShortcutDown = false;
              return true;
            }
            if (this.fullscreenToken && this.surface && isOpenDocumentShortcut(event)) {
              this.menuSession.refresh();
              const app = this.menuApplications.find((candidate: GuestApplication) =>
                applicationKey(candidate) === this.menuAppKey);
              if (app?.installation && this.guestMenu?.acceptsDocuments) {
                this.openShortcutDown = true;
                void this.pickApplicationDocument(app.installation);
                return true;
              }
            }
            if (event.type === KeyType.Down) { this.openShortcutDown = false; }
          }
          if (this.fullscreenToken && event.keyCode === 2070 && this.surface) {
            if (event.type === KeyType.Down) {
              if (this.menuVisible) { this.hideMenu(); }
              else { return this.exitFullscreen(); }
            }
            return true;
          }
          return !!this.surface && (event.type === KeyType.Down || event.type === KeyType.Up) &&
            sendKey(this.surface, event.keyCode, event.type === KeyType.Down);
        })
    }.width('100%').height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      this.applicationSurface()
      if (this.fullscreenToken && !this.failed && this.menuVisible) {
        Row({ space: 6 }) {
          Row() {
            ApplicationMenuTitles({ appTitle: this.menuApplications.find((app: GuestApplication) =>
              applicationKey(app) === this.menuAppKey)?.title ?? (this.guestMenu ? '' : '应用菜单'), guestMenu: this.guestMenu,
              menuPath: this.menuPath, theme: this.menuTheme,
              switchMenu: (path: string, x: number) => {
                if (this.menuPath === path) { this.menuSession.close(); }
                else {
                  this.menuX = x;
                  this.menuSession.open(path);
                }
              } })
          }.layoutWeight(1).height('100%')
          Button('返回桌面', { type: ButtonType.Normal }).id('mine-fullscreen-show-desktop')
            .height(22).padding({ left: 8, right: 8 }).borderRadius(5).fontSize(11.5)
            .fontColor(MENUBAR_INK[this.menuTheme]).backgroundColor(HOVER_FILL[this.menuTheme]).focusable(false)
            .onClick(() => this.showDesktop())
          Button('退出全屏', { type: ButtonType.Normal }).id('mine-fullscreen-exit')
            .height(22).padding({ left: 8, right: 8 }).borderRadius(5).fontSize(11.5)
            .fontColor(MENUBAR_INK[this.menuTheme]).backgroundColor(Color.Transparent).focusable(false)
            .onClick(() => { this.exitFullscreen(); })
        }.id('mine-fullscreen-menu-bar')
          .width('100%').height(MENU_BAR_HEIGHT).padding({ left: 10, right: 12 })
          .backgroundColor(MENUBAR_BG[this.menuTheme]).backdropBlur(24)
          .border({ width: { bottom: 0.5 }, color: MENUBAR_EDGE[this.menuTheme] })
          .transition(TransitionEffect.move(TransitionEdge.TOP).animation({ duration: 160, curve: Curve.EaseOut }))
        if (this.menuPath) {
          ApplicationMenuPopover({ guestMenu: this.guestMenu, menuPath: this.menuPath, menuX: this.menuX,
            theme: this.menuTheme, availableWidth: this.surfaceWidth, availableHeight: this.surfaceHeight,
            openMenu: (path: string) => this.menuSession.open(path),
            chooseItem: (item: DesktopMenuItem) => { void this.chooseApplicationMenuItem(item); } })
        }
      }
    }.width('100%').height('100%')
  }
}
