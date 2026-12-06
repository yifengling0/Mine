import { desktopMenu, desktopMenuAction } from 'libmine_ohos_host.so';
import {
  INK, POPOVER_GLASS, TOOL_GLASS, TOOL_EDGE, OUTLINE, HOVER_FILL,
  ACCENT_FILL, MENUBAR_INK
} from './LauncherPalette';

export const MENU_BAR_HEIGHT: number = 26;

export interface DesktopMenuItem {
  index: number;
  title: string;
  enabled: boolean;
  submenu: boolean;
  separator: boolean;
  checked: boolean;
  shortcut: string;
}

export interface DesktopGuestMenu {
  acceptsDocuments?: boolean;
  root: DesktopMenuItem[];
  path: string;
  items: DesktopMenuItem[];
  revision: number;
}

interface DesktopMenuSnapshot {
  key: string;
  menu: DesktopGuestMenu | null;
}

export class GuestMenuSession {
  private key: string = '';
  private menu: DesktopGuestMenu | null = null;
  private path: string = '';
  private previous: string = '';
  private replyTimer: number = -1;
  private surface: () => string;
  private token: () => string;
  private update: (key: string, menu: DesktopGuestMenu | null, path: string) => void;

  constructor(surface: () => string, update: (key: string, menu: DesktopGuestMenu | null, path: string) => void,
    token: () => string = () => '') {
    this.surface = surface;
    this.update = update;
    this.token = token;
  }

  refresh(): void {
    if (!this.surface()) { return; }
    const contents = desktopMenu(this.surface(), this.token());
    if (contents === this.previous) { return; }
    this.previous = contents;
    try {
      const snapshot = JSON.parse(contents) as DesktopMenuSnapshot;
      if (snapshot.key !== this.key || (this.path && snapshot.menu && this.menu &&
          snapshot.menu.revision > this.menu.revision && !snapshot.menu.path)) {
        this.path = '';
      }
      this.key = snapshot.key;
      this.menu = snapshot.menu;
    } catch (_) {
      this.key = '';
      this.menu = null;
      this.path = '';
    }
    this.publish();
  }

  open(path: string): void {
    if (!this.send('open:' + path)) { return; }
    this.path = path;
    this.publish();
    this.stopWaiting();
    const deadline = Date.now() + 1500;
    this.replyTimer = setInterval(() => {
      this.refresh();
      if (this.path !== path || this.menu?.path === path) { this.stopWaiting(); }
      else if (Date.now() >= deadline) { this.close(); }
    }, 16);
  }

  close(): void {
    this.stopWaiting();
    if (!this.path) { return; }
    this.send('close');
    this.path = '';
    this.publish();
  }

  choose(item: DesktopMenuItem): boolean {
    if (!item.enabled || !this.menu || this.menu.path !== this.path) { return false; }
    if (item.submenu) {
      this.open(this.path + '/' + item.index);
      return false;
    }
    const invoked = this.send('invoke:' + this.menu.revision + ':' + item.index);
    this.stopWaiting();
    this.path = '';
    this.publish();
    return invoked;
  }

  private send(command: string): boolean {
    return !!this.surface() && !!this.key && desktopMenuAction(this.surface(), this.key, command, this.token());
  }

  private stopWaiting(): void {
    if (this.replyTimer >= 0) { clearInterval(this.replyTimer); }
    this.replyTimer = -1;
  }

  private publish(): void {
    this.update(this.key, this.menu, this.path);
  }
}

@Component
export struct ApplicationMenuTitles {
  @Prop appTitle: string = '';
  @Prop guestMenu: DesktopGuestMenu | null = null;
  @Prop menuPath: string = '';
  @Prop theme: number = 0;
  switchMenu: (path: string, x: number) => void = () => {};

  build() {
    Scroll() {
      Row({ space: 2 }) {
        if (!this.guestMenu || this.guestMenu.root.length === 0) {
          Text(this.appTitle)
            .fontSize(12.5).fontWeight(FontWeight.Bold).fontColor(MENUBAR_INK[this.theme])
            .padding({ left: 8, right: 8 })
        }
        ForEach(this.guestMenu?.root ?? [], (item: DesktopMenuItem, index: number) => {
          Button(index === 0 && this.appTitle ? this.appTitle : item.title, { type: ButtonType.Normal })
            .height(22).padding({ left: 8, right: 8 }).borderRadius(5).focusable(false)
            .fontSize(12.5)
            .fontWeight(index === 0 ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(MENUBAR_INK[this.theme])
            .backgroundColor(this.menuPath.split('/')[0] === String(item.index) ? HOVER_FILL[this.theme] : Color.Transparent)
            .onClick((event: ClickEvent) => this.switchMenu(String(item.index), Math.max(8, event.windowX - event.x)))
        }, (item: DesktopMenuItem) => String(item.index) + ':' + item.title)
      }
    }.height('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .align(Alignment.Start).width('100%')
  }
}

@Component
export struct ApplicationMenuPopover {
  @Prop guestMenu: DesktopGuestMenu | null = null;
  @Prop @Watch('resetHover') menuPath: string = '';
  @Prop menuX: number = 12;
  @Prop theme: number = 0;
  @Prop availableWidth: number = 0;
  @Prop availableHeight: number = 0;
  @State private hoveredMenuItem: number = -1;
  openMenu: (path: string) => void = () => {};
  chooseItem: (item: DesktopMenuItem) => void = () => {};

  private resetHover(): void {
    this.hoveredMenuItem = -1;
  }

  build() {
    Column() {
      if (this.menuPath.includes('/')) {
        Button('‹ 上一级', { type: ButtonType.Normal })
          .height(26).width('100%').borderRadius(6).fontSize(12.5).fontColor(INK[this.theme])
          .backgroundColor(TOOL_GLASS[this.theme]).margin({ bottom: 3 })
          .onClick(() => this.openMenu(this.menuPath.substring(0, this.menuPath.lastIndexOf('/'))))
      }
      if (this.guestMenu?.path === this.menuPath) {
        Scroll() {
          Column({ space: 1 }) {
            ForEach(this.guestMenu?.items ?? [], (item: DesktopMenuItem) => {
              if (item.separator) {
                Divider().strokeWidth(0.5).color(OUTLINE[this.theme])
                  .margin({ top: 4, bottom: 4, left: 8, right: 8 })
              } else {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 8 }) {
                    Text(item.checked ? '✓' : '').width(12).fontSize(12)
                      .fontColor(this.hoveredMenuItem === item.index ? Color.White : INK[this.theme])
                    Text(item.title).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      .fontSize(12.5).fontColor(this.hoveredMenuItem === item.index ? Color.White : INK[this.theme])
                    Text(item.submenu ? '›' : item.shortcut).fontSize(12)
                      .fontColor(this.hoveredMenuItem === item.index ? Color.White : INK[this.theme]).opacity(0.68)
                  }.width('100%').padding({ left: 8, right: 9 })
                }
                .width('100%').height(25).padding(0).borderRadius(6).focusable(false)
                .backgroundColor(this.hoveredMenuItem === item.index ? ACCENT_FILL[this.theme] : Color.Transparent)
                .enabled(item.enabled).opacity(item.enabled ? 1 : 0.42)
                .onHover((hovered: boolean) => {
                  if (hovered && item.enabled) { this.hoveredMenuItem = item.index; }
                  else if (this.hoveredMenuItem === item.index) { this.hoveredMenuItem = -1; }
                })
                .onClick(() => this.chooseItem(item))
              }
            }, (item: DesktopMenuItem) => String(item.index) + ':' + item.title + ':' +
              String(item.enabled) + ':' + String(item.checked))
          }.width('100%')
        }.width('100%').constraintSize({ maxHeight: Math.max(120, this.availableHeight - 40) }).scrollBar(BarState.Auto)
      } else {
        LoadingProgress().width(21).height(21).margin(8).color(ACCENT_FILL[this.theme])
      }
    }
    .width(240).padding(5).borderRadius(11)
    .backgroundColor(POPOVER_GLASS[this.theme])
    .backdropBlur(24)
    .border({ width: 0.7, color: TOOL_EDGE[this.theme] })
    .shadow({ radius: 24, color: '#4E0A1424', offsetY: 9 })
    .position({ x: Math.min(this.menuX, Math.max(8, this.availableWidth - 248)), y: MENU_BAR_HEIGHT + 4 })
    .hitTestBehavior(HitTestMode.Default).zIndex(15)
  }
}
