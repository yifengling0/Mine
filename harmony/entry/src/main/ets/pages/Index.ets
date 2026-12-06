import {
  INK, SECONDARY, GLASS, POPOVER_GLASS, SURFACE, TOOL_GLASS, TOOL_EDGE,
  OUTLINE, CONTROL, HOVER_FILL, ACCENT_FILL, ACCENT_TEXT, DESTRUCTIVE
} from '../launcher/LauncherPalette';
import { common } from '@kit.AbilityKit';
import { LauncherPreferences } from '../launcher/LauncherPreferences';
import { GuestApplicationIcon, MacDesktopIcon } from '../launcher/GuestApplicationIcon';
import { applicationImportLabel, applicationKey, listApplications, pickApplication, pickGuestDocument }
  from '../launcher/ApplicationLibrary';
import {
  GuestApplication, hasGeekbenchProbe, hasRuntimeProbe,
  runGeekbenchProbe, runRuntimeProbe, runWindowProbe
} from '../launcher/RuntimeProbe';
import { stageRaw } from '../launcher/StageRaw';
import { runProbe, sendKey, sendScroll, sendWindowInput } from 'libmine_ohos_host.so';

// Authentic macOS Sonoma / Sequoia / Midnight wallpaper gradients per theme
const BACK_TOP: string[] = ['#DCE6F5', '#CBE0D9', '#101828'];
const BACK_MID: string[] = ['#C7D6EC', '#A8C9BF', '#16243D'];
const BACK_BOTTOM: string[] = ['#B6C5E2', '#8BB2A6', '#0D1422'];
const BACK_GLOW_A: string[] = ['#90FFFFFF', '#88ECFFF8', '#66216583'];
const BACK_GLOW_B: string[] = ['#55F4D0DC', '#52B4EAD8', '#52493678'];

const THEME_LABELS: string[] = ['浅色', '森林', '暗色'];
const SIZE_LABELS: string[] = ['小', '中', '大'];
const DESKTOP_SCALES: number[] = [100, 125, 150, 175];

const PROBE_NAME: string = 'Mach-O 探针';
const RUNTIME_PROBE_NAME: string = 'ARM64 运行时检查';
const RUNTIME_DIAGNOSTIC_NAME: string = 'ARM64 启动诊断';
const GEEKBENCH_NAME: string = 'Geekbench 7';
const DESKTOP_NAME: string = '桌面工作台';
const WINDOW_PROBE_NAME: string = '窗口探针';
const APPKIT_PROBE_NAME: string = 'AppKit 探针';

@Entry
@Component
struct Index {
  @StorageProp('mineDesktopSessionActive') private desktopSessionActive: boolean = false;
  @State private wide: number = 0;
  @State private tall: number = 0;
  @State private query: string = '';
  @State private settings: boolean = false;
  @State private showDiagnostics: boolean = false;
  @State private hoveredKey: string = '';
  @State private theme: number = 0;
  @State private iconSize: number = 1;
  @State private frostedGlass: boolean = true;
  @State private motion: boolean = true;
  @State private desktopScale: number = 150;
  @State private desktopTouchpad: boolean = false;
  @State private running: boolean = false;
  @State private developerMode: boolean = false;
  @State private runtimeAvailable: boolean = false;
  @State private geekbenchAvailable: boolean = false;
  @State private geekbenchBusy: boolean = false;
  @State private result: string = '';
  @State private failed: boolean = false;
  @State private bannerText: string = '';
  @State private bannerError: boolean = false;
  @State private showWindowProbe: boolean = false;
  @State private applications: GuestApplication[] = [];
  @State private importing: boolean = false;
  private pickingDocument: boolean = false;
  private graphicsController: XComponentController = new XComponentController();
  private graphicsSurface: string = '';
  private graphicsWidth: number = 0;
  private graphicsHeight: number = 0;
  private windowProgram: string = '';

  onBackPress(): boolean {
    if (this.showWindowProbe) {
      this.closeGuestSurface();
      return true;
    }
    if (this.showDiagnostics) {
      this.showDiagnostics = false;
      return true;
    }
    if (this.settings) {
      this.setDrawer(false);
      return true;
    }
    return false;
  }

  private closeGuestSurface(): void {
    if (this.graphicsSurface) {
      sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, 1);
    }
  }

  private async startWindowProbe(surface: string): Promise<void> {
    this.failed = false;
    try {
      this.result = await runWindowProbe(this.context(), surface, this.windowProgram);
      this.failed = !this.result.includes('exit=0 | Wayland frames=') && this.result !== '窗口已关闭';
    } catch (error) {
      this.failed = true;
      this.result = (error as Error).message;
    } finally {
      this.showWindowProbe = false;
      this.running = false;
    }
  }

  private sendPointer(x: number, y: number, button: number): void {
    if (this.graphicsSurface && this.graphicsWidth > 0 && this.graphicsHeight > 0) {
      if (button > 0) {
        this.getUIContext().getFocusController().requestFocus('hsm-darwin-surface');
      }
      sendWindowInput(this.graphicsSurface, x, y, this.graphicsWidth, this.graphicsHeight, button);
    }
  }

  private forwardMouse(event: MouseEvent): void {
    let button: number = 0;
    if (event.button === MouseButton.Left) { button = 0x110; }
    else if (event.button === MouseButton.Right) { button = 0x111; }
    else if (event.button === MouseButton.Middle) { button = 0x112; }
    if (event.action === MouseAction.Release) { button = -button; }
    else if (event.action !== MouseAction.Press) { button = 0; }
    this.sendPointer(event.x, event.y, button);
    event.stopPropagation();
  }

  private forwardTouch(event: TouchEvent): void {
    if (event.source === SourceType.Mouse || event.changedTouches.length === 0) { return; }
    const point = event.changedTouches[0];
    if (event.type === TouchType.Up) {
      this.sendPointer(point.x, point.y, 0x110);
      this.sendPointer(point.x, point.y, -0x110);
    }
    event.stopPropagation();
  }

  private forwardScroll(event: AxisEvent): void {
    if (!this.graphicsSurface || !this.graphicsWidth || !this.graphicsHeight) { return; }
    const horizontal = event.getHorizontalAxisValue();
    const vertical = event.getVerticalAxisValue();
    const ended = event.action === AxisAction.END || event.action === AxisAction.CANCEL;
    if (!horizontal && !vertical && !ended) { return; }
    const wheel = event.sourceTool !== SourceTool.TOUCHPAD;
    sendScroll(this.graphicsSurface, event.x, event.y, this.graphicsWidth, this.graphicsHeight,
      horizontal, vertical, wheel, ended);
  }

  private async openDesktop(application: string = '', document: string = ''): Promise<void> {
    const context = this.context();
    try {
      await context.startAbility({
        bundleName: context.abilityInfo.bundleName,
        abilityName: 'DesktopAbility',
        parameters: { launchGuestApplication: application, launchGuestDocument: document }
      }, { withAnimation: this.motion });
    } catch (error) {
      this.showBanner((error as Error).message, true);
    }
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private showBanner(text: string, isError: boolean): void {
    this.bannerText = text;
    this.bannerError = isError;
  }

  aboutToAppear(): void {
    this.developerMode = this.context().applicationInfo.debug;
    this.loadAppearance();
    void this.loadRuntimeAvailability();
  }

  private async loadRuntimeAvailability(): Promise<void> {
    try {
      this.runtimeAvailable = await hasRuntimeProbe(this.context());
      this.geekbenchAvailable = this.developerMode && this.runtimeAvailable && await hasGeekbenchProbe(this.context());
      if (this.runtimeAvailable) {
        this.applications = await listApplications(this.context());
      } else if (!this.developerMode) {
        this.showBanner('运行时资源加载失败，请重新安装应用', true);
      }
    } catch (error) {
      this.showBanner((error as Error).message, true);
    }
  }

  private async importApplication(): Promise<void> {
    if (this.importing) { return; }
    this.importing = true;
    this.showBanner('正在导入 macOS 应用…', false);
    try {
      const app = await pickApplication(this.context());
      if (app) {
        this.applications = await listApplications(this.context());
        this.showBanner('已导入 ' + app.title, false);
      } else {
        this.bannerText = '';
      }
    } catch (error) {
      this.showBanner((error as Error).message, true);
    } finally {
      this.importing = false;
    }
  }

  private async openGuestDocument(app: GuestApplication): Promise<void> {
    if (!app.installation || this.pickingDocument) { return; }
    this.pickingDocument = true;
    this.bannerText = '';
    try {
      const document = await pickGuestDocument(this.context(), app.installation);
      if (document) {
        this.setDrawer(false);
        await this.openDesktop(applicationKey(app), document);
      }
    } catch (error) {
      this.showBanner((error as Error).message, true);
    } finally {
      this.pickingDocument = false;
    }
  }

  private loadAppearance(): void {
    const saved = LauncherPreferences.load(this.context());
    this.theme = saved.theme;
    this.iconSize = saved.iconSize;
    this.frostedGlass = saved.blur;
    this.motion = saved.motion;
    this.desktopScale = saved.desktopScale;
    this.desktopTouchpad = saved.desktopTouchpad;
  }

  private saveAppearance(key: string, value: number | boolean): void {
    LauncherPreferences.save(this.context(), key, value);
    this.loadAppearance();
  }

  private setDrawer(open: boolean): void {
    this.settings = open;
  }

  private openDiagnosticsPanel(): void {
    this.settings = false;
    this.showDiagnostics = true;
  }

  private iconDimension(): number {
    return [56, 68, 80][this.iconSize];
  }

  private popoverWidth(): number {
    if (this.wide <= 0) { return 720; }
    return this.wide >= 760 ? Math.min(920, this.wide - 96) : Math.max(300, this.wide - 24);
  }

  private columnCount(): string {
    const innerWidth = Math.max(240, this.popoverWidth() - 56);
    const cellWidth = this.iconDimension() + 56;
    const count = Math.max(3, Math.min(7, Math.floor(innerWidth / cellWidth)));
    return '1fr '.repeat(count).trim();
  }

  private matchesQuery(name: string): boolean {
    const q = this.query.trim().toLocaleLowerCase();
    return q.length === 0 || name.toLocaleLowerCase().includes(q);
  }

  private installedApplications(): GuestApplication[] {
    return this.applications.filter((app: GuestApplication) => !!app.installation);
  }

  private async startProbe(runtime: boolean, diagnoseCalls: boolean): Promise<void> {
    if (this.running || this.geekbenchBusy) { return; }
    this.running = true;
    this.failed = false;
    this.result = '正在执行探针…';
    try {
      const context = this.context();
      if (runtime) {
        this.result = await runRuntimeProbe(context, diagnoseCalls);
      } else {
        const program = context.cacheDir + '/mine-native-probe';
        await stageRaw(context, 'libMineProbe.dylib', context.cacheDir + '/libMineProbe.dylib');
        await stageRaw(context, 'libMineDynamic.dylib', context.cacheDir + '/libMineDynamic.dylib');
        await stageRaw(context, 'mine-native-probe', program);
        this.result = await runProbe(program);
      }
      this.failed = !this.result.endsWith('exit=0');
    } catch (error) {
      this.failed = true;
      this.result = (error as Error).message;
    } finally {
      this.running = false;
    }
  }

  private async launchGeekbench(cpu: boolean): Promise<void> {
    if (this.running || this.geekbenchBusy) { return; }
    this.geekbenchBusy = true;
    this.failed = false;
    this.result = cpu ? '正在运行 Geekbench 7 CPU 基准测试…' : '正在采集 Geekbench 7 系统信息…';
    try {
      const report = await runGeekbenchProbe(this.context(), cpu);
      const single = report.match(/Single.Core Score\s*:?\s+(\d+)/i)?.[1];
      const multi = report.match(/Multi.Core Score\s*:?\s+(\d+)/i)?.[1];
      this.failed = !report.includes('| exit=0') || (cpu && !(single && multi));
      this.result = cpu && single && multi ? '单核 ' + single + '\n多核 ' + multi : report.trim();
    } catch (error) {
      this.failed = true;
      this.result = (error as Error).message;
    } finally {
      this.geekbenchBusy = false;
    }
  }

  private drawerEffect(): TransitionEffect {
    return TransitionEffect.asymmetric(
      TransitionEffect.move(TransitionEdge.END).combine(TransitionEffect.opacity(0))
        .animation({ duration: this.motion ? 260 : 0, curve: Curve.EaseOut }),
      TransitionEffect.move(TransitionEdge.END).combine(TransitionEffect.opacity(0))
        .animation({ duration: this.motion ? 210 : 0, curve: Curve.EaseIn })
    );
  }

  private modalEffect(): TransitionEffect {
    return TransitionEffect.OPACITY
      .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }))
      .animation({ duration: this.motion ? 200 : 0, curve: Curve.EaseOut });
  }

  @Builder
  appContextMenu(app: GuestApplication) {
    Menu() {
      MenuItem({ content: '打开 ' + app.title }).onClick(() => { void this.openDesktop(applicationKey(app)); })
      if (app.installation) {
        MenuItem({ content: '打开本地文档…' }).onClick(() => { void this.openGuestDocument(app); })
      }
    }
  }

  @Builder
  popoverHeader() {
    Row({ space: 12 }) {
      Row({ space: 8 }) {
        Text($r('app.string.EntryAbility_label'))
          .fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor(INK[this.theme]).maxLines(1).id('hsm-product-name')
        if (this.desktopSessionActive) {
          Row({ space: 5 }) {
            Circle().width(7).height(7).fill('#34C759')
            Text('桌面运行中').fontSize(11).fontWeight(FontWeight.Medium).fontColor(SECONDARY[this.theme])
          }
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(CONTROL[this.theme])
        }
      }
      .layoutWeight(1)

      Search({ value: this.query, placeholder: '搜索应用' })
        .placeholderColor(SECONDARY[this.theme])
        .searchIcon({ color: SECONDARY[this.theme] })
        .textFont({ size: 13.5 })
        .fontColor(INK[this.theme])
        .backgroundColor(CONTROL[this.theme])
        .border({ width: 0.8, color: OUTLINE[this.theme] })
        .height(34).borderRadius(17)
        .width(this.wide >= 640 ? 260 : 168)
        .onChange((value: string) => { this.query = value; })
        .id('hsm-search')

      Row({ space: 8 }) {
        Blank()
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.gearshape')).fontSize(15).fontColor([INK[this.theme]])
            if (this.wide >= 640) {
              Text('设置').fontSize(13).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
            }
          }
          .padding({ left: 11, right: 11 })
        }
        .height(34)
        .backgroundColor(CONTROL[this.theme])
        .border({ width: 0.8, color: OUTLINE[this.theme] })
        .accessibilityText('设置')
        .id('hsm-settings')
        .onClick(() => this.setDrawer(true))
      }
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 22, right: 22, top: 18, bottom: 14 })
  }

  @Builder
  desktopAppTile() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 9 }) {
        MacDesktopIcon({ iconSize: this.iconDimension() })
          .scale({
            x: this.hoveredKey === DESKTOP_NAME ? 1.05 : 1,
            y: this.hoveredKey === DESKTOP_NAME ? 1.05 : 1
          })
          .animation({ duration: this.motion ? 140 : 0, curve: Curve.EaseOut })
        Text(this.desktopSessionActive ? '继续桌面' : DESKTOP_NAME)
          .fontSize(12.5).fontWeight(FontWeight.Medium)
          .fontColor(INK[this.theme]).maxLines(2).textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%').padding({ top: 12, bottom: 10, left: 6, right: 6 })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%').borderRadius(16)
    .backgroundColor(this.hoveredKey === DESKTOP_NAME ? HOVER_FILL[this.theme] : Color.Transparent)
    .accessibilityText(this.desktopSessionActive ? '继续桌面工作台' : DESKTOP_NAME)
    .id('mine-open-desktop')
    .enabled(!this.running && !this.geekbenchBusy)
    .onHover((hovered: boolean) => {
      if (hovered) { this.hoveredKey = DESKTOP_NAME; }
      else if (this.hoveredKey === DESKTOP_NAME) { this.hoveredKey = ''; }
    })
    .onClick(() => { void this.openDesktop(); })
  }

  @Builder
  guestAppTile(app: GuestApplication) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 9 }) {
        GuestApplicationIcon({
          app: app,
          iconSize: this.iconDimension(),
          fallbackColor: ACCENT_FILL[this.theme]
        })
          .scale({
            x: this.hoveredKey === applicationKey(app) ? 1.05 : 1,
            y: this.hoveredKey === applicationKey(app) ? 1.05 : 1
          })
          .animation({ duration: this.motion ? 140 : 0, curve: Curve.EaseOut })
        Text(app.title)
          .fontSize(12.5).fontWeight(FontWeight.Medium)
          .fontColor(INK[this.theme]).maxLines(2).textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%').padding({ top: 12, bottom: 10, left: 6, right: 6 })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%').borderRadius(16)
    .backgroundColor(this.hoveredKey === applicationKey(app) ? HOVER_FILL[this.theme] : Color.Transparent)
    .accessibilityText(app.title)
    .id('mine-guest-application')
    .enabled(!this.running && !this.geekbenchBusy)
    .onHover((hovered: boolean) => {
      const key = applicationKey(app);
      if (hovered) { this.hoveredKey = key; }
      else if (this.hoveredKey === key) { this.hoveredKey = ''; }
    })
    .onClick(() => { void this.openDesktop(applicationKey(app)); })
    .bindContextMenu(() => { this.appContextMenu(app); }, ResponseType.LongPress)
    .bindContextMenu(() => { this.appContextMenu(app); }, ResponseType.RightClick)
  }

  @Builder
  launcherPopover() {
    Column() {
      this.popoverHeader()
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

      if ((this.runtimeAvailable && this.matchesQuery(DESKTOP_NAME)) ||
          this.applications.some((app: GuestApplication) => this.matchesQuery(app.title))) {
        Grid() {
          if (this.runtimeAvailable && this.matchesQuery(DESKTOP_NAME)) {
            GridItem() { this.desktopAppTile() }
          }
          ForEach(this.applications, (app: GuestApplication) => {
            if (this.matchesQuery(app.title)) {
              GridItem() { this.guestAppTile(app) }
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
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Column({ space: 10 }) {
          Text('尚未导入 macOS 应用')
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
          Button('前往设置导入 .app', { type: ButtonType.Capsule })
            .height(34).fontSize(13).fontColor(Color.White)
            .backgroundColor(ACCENT_FILL[this.theme])
            .onClick(() => this.setDrawer(true))
        }
        .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      }

      // Subtle Apple popover footer
      Row() {
        Text('共 ' + this.applications.length + ' 个 macOS 应用 · 长按或右键可打开本地文档')
          .fontSize(11.5).fontColor(SECONDARY[this.theme]).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.runtimeAvailable) {
          Button('导入应用…', { type: ButtonType.Normal })
            .height(26).padding({ left: 10, right: 10 }).borderRadius(8)
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor(ACCENT_TEXT[this.theme])
            .backgroundColor(Color.Transparent)
            .onClick(() => this.setDrawer(true))
        }
      }
      .width('100%')
      .padding({ left: 22, right: 18, top: 8, bottom: 12 })
      .border({ width: { top: 0.5 }, color: OUTLINE[this.theme] })
    }
    .width(this.popoverWidth())
    .height(this.wide >= 760 ? '84%' : '90%')
    .constraintSize({ maxWidth: 960, maxHeight: 740 })
    .borderRadius(28)
    .clip(true)
    .backgroundColor(this.frostedGlass ? POPOVER_GLASS[this.theme] : SURFACE[this.theme])
    .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Regular : BlurStyle.NONE,
      { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.65 })
    .border({ width: 1, color: TOOL_EDGE[this.theme] })
    .shadow({ radius: 44, offsetY: 16, color: this.theme === 2 ? '#78000000' : '#300E1B33' })
  }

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
  appManagementSection() {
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
          }
          .justifyContent(FlexAlign.Center).width('100%')
        }
        .id('mine-import-app').width('100%').height(40).borderRadius(10)
        .backgroundColor(ACCENT_FILL[this.theme]).enabled(!this.importing)
        .onClick(() => { void this.importApplication(); })
      } else {
        Text('运行时尚未就绪，暂不可导入应用').fontSize(13).fontColor(SECONDARY[this.theme])
      }

      if (this.installedApplications().length > 0) {
        Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
        Text('已导入应用').fontSize(12).fontColor(SECONDARY[this.theme])
        Column({ space: 6 }) {
          ForEach(this.installedApplications(), (app: GuestApplication) => {
            Row({ space: 10 }) {
              GuestApplicationIcon({ app: app, iconSize: 28, fallbackColor: ACCENT_FILL[this.theme] })
              Text(app.title).fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
                .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('打开文档', { type: ButtonType.Capsule })
                .height(28).fontSize(12).fontColor(ACCENT_TEXT[this.theme])
                .backgroundColor(CONTROL[this.theme])
                .padding({ left: 10, right: 10 })
                .accessibilityText('在 ' + app.title + ' 中打开本地文档')
                .id('mine-open-guest-document')
                .onClick(() => { void this.openGuestDocument(app); })
            }.width('100%').padding({ top: 3, bottom: 3 })
          }, (app: GuestApplication) => applicationKey(app))
        }.width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').padding(12)
    .backgroundColor(SURFACE[this.theme]).borderRadius(14)
    .border({ width: 0.8, color: OUTLINE[this.theme] })
  }

  @Builder
  appearanceSection() {
    Column({ space: 10 }) {
      this.segmentedChoices('外观主题', THEME_LABELS, this.theme,
        (index: number) => this.saveAppearance('theme', index))
      this.segmentedChoices('图标大小', SIZE_LABELS, this.iconSize,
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
  }

  @Builder
  desktopSection() {
    Column({ space: 10 }) {
      this.segmentedChoices('默认桌面缩放', ['100%', '125%', '150%', '175%'],
        Math.max(0, DESKTOP_SCALES.indexOf(this.desktopScale)),
        (index: number) => this.saveAppearance('desktopScale', DESKTOP_SCALES[index]))
      Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
      this.settingToggle('触控板指针模式', this.desktopTouchpad,
        (enabled: boolean) => this.saveAppearance('desktopTouchpad', enabled))
    }
    .alignItems(HorizontalAlign.Start).width('100%').padding(12)
    .backgroundColor(SURFACE[this.theme]).borderRadius(14)
    .border({ width: 0.8, color: OUTLINE[this.theme] })
  }

  @Builder
  drawer() {
    Column({ space: 10 }) {
      Row() {
        Text('系统设置').fontSize(20).fontWeight(FontWeight.Bold).fontColor(INK[this.theme]).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([INK[this.theme]])
        }
        .width(34).height(34).backgroundColor(CONTROL[this.theme])
        .accessibilityText('关闭设置').id('hsm-close-settings').onClick(() => this.setDrawer(false))
      }.width('100%').padding({ bottom: 4 })

      Scroll() {
        Column({ space: 10 }) {
          this.sectionHeader('应用管理')
          this.appManagementSection()

          this.sectionHeader('外观与显示')
          this.appearanceSection()

          this.sectionHeader('桌面工作台')
          this.desktopSection()

          this.sectionHeader('高级与诊断')
          Button({ type: ButtonType.Normal }) {
            Row() {
              Column({ space: 2 }) {
                Text('开发者与运行时诊断').fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
                Text('Mach-O 探针、AppKit 验证与基准测试').fontSize(11.5).fontColor(SECONDARY[this.theme])
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Text('›').fontSize(18).fontColor(SECONDARY[this.theme])
            }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
          }
          .id('mine-open-diagnostics').width('100%')
          .backgroundColor(SURFACE[this.theme]).borderRadius(14)
          .border({ width: 0.8, color: OUTLINE[this.theme] })
          .onClick(() => this.openDiagnosticsPanel())
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 16 })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    }
    .padding({ top: 18, left: 16, right: 16, bottom: 12 })
    .width(this.wide >= 560 ? 372 : Math.max(270, this.wide - 24))
    .height('100%')
    .backgroundColor(this.frostedGlass ? GLASS[this.theme] : SURFACE[this.theme])
    .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Thick : BlurStyle.NONE,
      { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.6 })
    .borderRadius({ topLeft: 24, bottomLeft: 24 })
    .border({ width: { left: 1 }, color: TOOL_EDGE[this.theme] })
    .shadow({ radius: 32, offsetX: -10, color: '#440B1324' })
    .transition(this.drawerEffect())
    .accessibilityGroup(false)
  }

  @Builder
  diagnosticActionButton(label: string, testId: string, onTrigger: () => void) {
    Button(label, { type: ButtonType.Normal })
      .id(testId).height(36).borderRadius(9).padding({ left: 12, right: 12 })
      .fontSize(13).fontWeight(FontWeight.Medium).fontColor(INK[this.theme])
      .backgroundColor(CONTROL[this.theme])
      .border({ width: 0.6, color: OUTLINE[this.theme] })
      .enabled(!this.running && !this.geekbenchBusy)
      .onClick(() => onTrigger())
  }

  @Builder
  diagnosticsModal() {
    Column({ space: 14 }) {
      Row() {
        Column({ space: 2 }) {
          Text('开发者与诊断').fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK[this.theme])
          Text('隔离运行的运行时自检、图形探针与基准工具').fontSize(12).fontColor(SECONDARY[this.theme])
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([INK[this.theme]])
        }
        .width(34).height(34).backgroundColor(CONTROL[this.theme])
        .accessibilityText('关闭诊断面板').id('mine-close-diagnostics')
        .onClick(() => { this.showDiagnostics = false; })
      }.width('100%')

      Divider().strokeWidth(0.5).color(OUTLINE[this.theme])

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 8 }) {
            Text('运行时与加载器探针').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(SECONDARY[this.theme])
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                this.diagnosticActionButton(PROBE_NAME, 'mine-native-probe', () => { void this.startProbe(false, false); })
                if (this.runtimeAvailable) {
                  this.diagnosticActionButton(RUNTIME_PROBE_NAME, 'mine-runtime-probe', () => { void this.startProbe(true, false); })
                }
              }.width('100%')
              if (this.runtimeAvailable) {
                Row({ space: 8 }) {
                  this.diagnosticActionButton(RUNTIME_DIAGNOSTIC_NAME, 'mine-runtime-diagnostic', () => { void this.startProbe(true, true); })
                }.width('100%')
              }
            }.width('100%')
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(12)
          .backgroundColor(SURFACE[this.theme]).borderRadius(12)
          .border({ width: 0.8, color: OUTLINE[this.theme] })

          if (this.runtimeAvailable) {
            Column({ space: 8 }) {
              Text('图形与窗口管线探针').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(SECONDARY[this.theme])
              Row({ space: 8 }) {
                this.diagnosticActionButton(WINDOW_PROBE_NAME, 'mine-window-probe', () => {
                  this.windowProgram = 'ohos-window-probe';
                  this.running = true;
                  this.showWindowProbe = true;
                })
                this.diagnosticActionButton(APPKIT_PROBE_NAME, 'mine-appkit-probe', () => {
                  this.windowProgram = 'ohos-appkit-probe';
                  this.running = true;
                  this.showWindowProbe = true;
                })
              }.width('100%')
            }
            .alignItems(HorizontalAlign.Start).width('100%').padding(12)
            .backgroundColor(SURFACE[this.theme]).borderRadius(12)
            .border({ width: 0.8, color: OUTLINE[this.theme] })
          }

          if (this.geekbenchAvailable) {
            Column({ space: 8 }) {
              Row() {
                Text(GEEKBENCH_NAME).fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(SECONDARY[this.theme]).layoutWeight(1)
                if (this.geekbenchBusy) {
                  LoadingProgress().width(16).height(16).color(ACCENT_FILL[this.theme])
                }
              }.width('100%')
              Row({ space: 8 }) {
                this.diagnosticActionButton('查看系统信息', 'hsm-open-GeekbenchAbility', () => { void this.launchGeekbench(false); })
                this.diagnosticActionButton('运行 CPU 跑分', 'mine-geekbench-cpu', () => { void this.launchGeekbench(true); })
              }
            }
            .alignItems(HorizontalAlign.Start).width('100%').padding(12)
            .backgroundColor(SURFACE[this.theme]).borderRadius(12)
            .border({ width: 0.8, color: OUTLINE[this.theme] })
          }

          Column({ space: 8 }) {
            Row() {
              Text('诊断输出').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(SECONDARY[this.theme]).layoutWeight(1)
              if (this.result.length > 0 && !this.running && !this.geekbenchBusy) {
                Button('清空', { type: ButtonType.Normal })
                  .height(24).fontSize(11.5).fontColor(ACCENT_TEXT[this.theme]).backgroundColor(Color.Transparent)
                  .onClick(() => { this.result = ''; this.failed = false; })
              }
            }.width('100%')
            Text(this.result.length > 0 ? this.result : '尚未运行诊断任务')
              .id('mine-native-result')
              .fontSize(12.5).lineHeight(19)
              .fontColor(this.failed ? DESTRUCTIVE[this.theme] : (this.result.length > 0 ? INK[this.theme] : SECONDARY[this.theme]))
              .width('100%').padding(10).borderRadius(9)
              .backgroundColor(CONTROL[this.theme])
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(12)
          .backgroundColor(SURFACE[this.theme]).borderRadius(12)
          .border({ width: 0.8, color: OUTLINE[this.theme] })
        }.width('100%')
      }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
    }
    .padding(20)
    .width(this.wide >= 680 ? 600 : Math.max(300, this.wide - 28))
    .height(this.tall >= 600 ? 540 : '86%')
    .borderRadius(22)
    .backgroundColor(this.frostedGlass ? POPOVER_GLASS[this.theme] : SURFACE[this.theme])
    .backgroundBlurStyle(this.frostedGlass ? BlurStyle.Thick : BlurStyle.NONE,
      { colorMode: this.theme === 2 ? ThemeColorMode.DARK : ThemeColorMode.LIGHT, scale: 0.7 })
    .border({ width: 1, color: TOOL_EDGE[this.theme] })
    .shadow({ radius: 40, offsetY: 14, color: '#58000000' })
    .transition(this.modalEffect())
  }

  @Builder
  launcherBackdrop() {
    Stack() {
      Column() {}
        .width('100%').height('100%')
        .linearGradient({
          angle: 142,
          colors: [[BACK_TOP[this.theme], 0], [BACK_MID[this.theme], 0.52], [BACK_BOTTOM[this.theme], 1]]
        })
      if (this.frostedGlass) {
        Column() {}
          .width('100%').height('100%')
          .radialGradient({
            center: ['24%', '22%'], radius: '72%',
            colors: [[BACK_GLOW_A[this.theme], 0], ['#00FFFFFF', 1]]
          })
        Column() {}
          .width('100%').height('100%')
          .radialGradient({
            center: ['78%', '76%'], radius: '68%',
            colors: [[BACK_GLOW_B[this.theme], 0], ['#00FFFFFF', 1]]
          })
      }
    }
    .width('100%').height('100%').hitTestBehavior(HitTestMode.None)
  }

  @Builder
  guestSurface() {
    XComponent({ id: 'hsm-darwin-surface', type: XComponentType.SURFACE, controller: this.graphicsController })
      .id('hsm-darwin-surface').focusable(true).defaultFocus(true)
      .width('100%').height('100%').backgroundColor(Color.Black)
      .onLoad(() => {
        this.graphicsSurface = this.graphicsController.getXComponentSurfaceId();
        void this.startWindowProbe(this.graphicsSurface);
      })
      .onDestroy(() => {
        if (this.graphicsSurface) {
          sendWindowInput(this.graphicsSurface, 0, 0, 0, 0, 1);
          this.graphicsSurface = '';
        }
      })
      .onAreaChange((_old: Area, area: Area) => {
        this.graphicsWidth = Number(area.width);
        this.graphicsHeight = Number(area.height);
      })
      .onMouse((event: MouseEvent) => this.forwardMouse(event))
      .onKeyEvent((event: KeyEvent): boolean => {
        return !!this.graphicsSurface && (event.type === KeyType.Down || event.type === KeyType.Up) &&
          sendKey(this.graphicsSurface, event.keyCode, event.type === KeyType.Down);
      })
      .onAxisEvent((event: AxisEvent) => this.forwardScroll(event))
      .onTouch((event: TouchEvent) => this.forwardTouch(event));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // Base macOS wallpaper + centered floating macOS App Launcher popover
      Stack({ alignContent: Alignment.Center }) {
        this.launcherBackdrop()
        this.launcherPopover()
      }
      .width('100%').height('100%')
      .blur(this.frostedGlass && (this.settings || this.showDiagnostics) ? 6 : 0)
      .animation({ duration: this.motion ? 220 : 0, curve: Curve.EaseInOut })
      .enabled(!this.settings && !this.showDiagnostics)

      // Right macOS Settings Sidebar
      if (this.settings) {
        Stack({ alignContent: Alignment.End }) {
          Column() {}
            .height('100%').width('100%')
            .backgroundColor(this.theme === 2 ? '#44000000' : '#26000000')
            .transition(TransitionEffect.opacity(0).animation({ duration: this.motion ? 210 : 0 }))
            .accessibilityLevel('no').onClick(() => this.setDrawer(false))
          this.drawer()
        }.width('100%').height('100%')
      }

      // Dedicated Developer & Diagnostics Modal Sheet
      if (this.showDiagnostics) {
        Stack({ alignContent: Alignment.Center }) {
          Column() {}
            .height('100%').width('100%')
            .backgroundColor(this.theme === 2 ? '#58000000' : '#30000000')
            .transition(TransitionEffect.opacity(0).animation({ duration: this.motion ? 180 : 0 }))
            .accessibilityLevel('no').onClick(() => { this.showDiagnostics = false; })
          this.diagnosticsModal()
        }.width('100%').height('100%')
      }

      if (this.showWindowProbe) { this.guestSurface() }
    }
    .width('100%').height('100%').clip(true)
    .onAreaChange((_old: Area, area: Area) => {
      this.wide = Number(area.width);
      this.tall = Number(area.height);
    })
  }
}
