import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { GuestApplication, readGuestApplicationIcon } from './RuntimeProbe';

const icons: Map<string, Promise<image.PixelMap | undefined>> = new Map();

async function loadIcon(context: common.UIAbilityContext, app: GuestApplication): Promise<image.PixelMap | undefined> {
  const bitmap = await readGuestApplicationIcon(context, app);
  if (!bitmap) { return undefined; }
  return await image.createPixelMap(bitmap.pixels, {
    size: { width: bitmap.width, height: bitmap.height },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: false
  });
}

@Component
export struct MacDesktopIcon {
  @Prop iconSize: number = 43;
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  build() {
    Stack() {
      Row() {
        Column().layoutWeight(1).height('100%').linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#5BC0FF', 0], ['#1B6CF2', 1]]
        })
        Column().layoutWeight(1).height('100%').linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#ECF6FF', 0], ['#B8D7FA', 1]]
        })
      }.width('100%').height('100%').clip(true).borderRadius(this.iconSize * 0.225)
      Canvas(this.canvas).width('100%').height('100%').hitTestBehavior(HitTestMode.None).onReady(() => {
        const draw = this.canvas;
        draw.clearRect(0, 0, draw.width, draw.height);
        draw.save();
        draw.scale(draw.width / 43, draw.height / 43);
        draw.strokeStyle = '#182C59';
        draw.lineWidth = 1.95;
        draw.lineCap = 'round';
        draw.lineJoin = 'round';
        draw.beginPath();
        draw.moveTo(12, 13.5);
        draw.lineTo(12, 17.5);
        draw.moveTo(30, 13.5);
        draw.lineTo(30, 17.5);
        draw.moveTo(23, 9.5);
        draw.lineTo(20, 22);
        draw.lineTo(24.5, 22);
        draw.moveTo(10.5, 26.5);
        draw.quadraticCurveTo(21.5, 36.5, 32.5, 25);
        draw.stroke();
        draw.restore();
      })
    }
    .width(this.iconSize).height(this.iconSize)
    .borderRadius(this.iconSize * 0.225)
    .border({ width: 0.6, color: '#50FFFFFF' })
    .shadow({ radius: this.iconSize * 0.16, color: '#380D1B30', offsetY: Math.max(2, this.iconSize * 0.05) })
    .accessibilityLevel('no')
  }
}

@Component
export struct MacAppsLaunchIcon {
  @Prop iconSize: number = 44;

  private innerSize(): number {
    // Match Apple macOS .icns 824/1024 (80.5%) optical squircle canvas inset.
    return Math.round(this.iconSize * 0.805);
  }

  @Builder
  private miniTile(c1: string, c2: string) {
    Column()
      .width('100%').height('100%')
      .borderRadius(Math.max(2, this.innerSize() * 0.065))
      .linearGradient({
        direction: GradientDirection.Bottom,
        colors: [[c1, 0], [c2, 1]]
      })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        Grid() {
          GridItem() { this.miniTile('#64D2FF', '#0A84FF') }
          GridItem() { this.miniTile('#FF9F0A', '#FF6B00') }
          GridItem() { this.miniTile('#30D158', '#1CA64C') }
          GridItem() { this.miniTile('#BF5AF2', '#8944AB') }
          GridItem() { this.miniTile('#FF6961', '#E53935') }
          GridItem() { this.miniTile('#5AC8FA', '#007AFF') }
          GridItem() { this.miniTile('#FFD60A', '#F59E0B') }
          GridItem() { this.miniTile('#5E5CE6', '#3634A3') }
          GridItem() { this.miniTile('#FF375F', '#D81B60') }
        }
        .columnsTemplate('1fr 1fr 1fr')
        .rowsTemplate('1fr 1fr 1fr')
        .columnsGap(Math.max(2, this.innerSize() * 0.075))
        .rowsGap(Math.max(2, this.innerSize() * 0.075))
        .width(this.innerSize() * 0.64)
        .height(this.innerSize() * 0.64)
      }
      .width(this.innerSize()).height(this.innerSize())
      .borderRadius(this.innerSize() * 0.225)
      .linearGradient({
        direction: GradientDirection.Bottom,
        colors: [['#F5F7FA', 0], ['#D8DFE9', 1]]
      })
      .border({ width: 0.6, color: '#88FFFFFF' })
      .shadow({ radius: this.innerSize() * 0.14, color: '#380D1B30', offsetY: Math.max(1.5, this.innerSize() * 0.05) })
    }
    .width(this.iconSize).height(this.iconSize)
    .accessibilityLevel('no')
  }
}

@Component
export struct GuestApplicationIcon {
  @Prop @Watch('reloadIcon') app: GuestApplication = { title: '', executable: '' };
  @Prop iconSize: number = 43;
  @Prop fallbackColor: string = '#007AFF';
  @State private bitmap: image.PixelMap | undefined = undefined;
  private loadedKey: string = '';

  private appIconKey(): string {
    return (this.app.installation ?? 'bundled') + '/' + this.app.executable;
  }

  aboutToAppear(): void {
    this.reloadIcon();
  }

  private reloadIcon(): void {
    const key = this.appIconKey();
    if (!this.app.executable || key === this.loadedKey) { return; }
    this.loadedKey = key;
    this.bitmap = undefined;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let cached = icons.get(key);
    if (!cached) {
      if (icons.size >= 48) {
        const oldest = icons.keys().next();
        if (!oldest.done) { icons.delete(oldest.value); }
      }
      cached = loadIcon(context, this.app).catch(() => undefined);
      icons.set(key, cached);
    }
    void cached.then((bitmap: image.PixelMap | undefined) => {
      if (this.loadedKey === key) { this.bitmap = bitmap; }
    });
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.bitmap) {
        Image(this.bitmap)
          .width('100%').height('100%')
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.High)
          .id('mine-guest-icon')
      } else {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph($r('sys.symbol.square_grid_2x2'))
            .fontSize(this.iconSize * 0.36).fontColor([Color.White])
        }
        .width(Math.round(this.iconSize * 0.805)).height(Math.round(this.iconSize * 0.805))
        .borderRadius(Math.round(this.iconSize * 0.805) * 0.225)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [[this.fallbackColor, 0], ['#1D4FA8', 1]]
        })
        .border({ width: 0.6, color: '#45FFFFFF' })
        .shadow({ radius: this.iconSize * 0.12, color: '#33000000', offsetY: Math.max(1.5, this.iconSize * 0.04) })
      }
    }
    .width(this.iconSize).height(this.iconSize)
    .backgroundColor(Color.Transparent)
    .accessibilityLevel('no')
  }
}
