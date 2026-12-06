const TOUCH_CHORD_INTERVAL: number = 100;
const TOUCH_DRAG_THRESHOLD: number = 5;

export class DirectTouchPress {
  private timer: number = -1;
  private pending: (() => void) | undefined;
  private x: number = 0;
  private y: number = 0;

  start(x: number, y: number, press: () => void): void {
    this.cancel();
    this.x = x;
    this.y = y;
    this.pending = press;
    this.timer = setTimeout(() => this.flush(), TOUCH_CHORD_INTERVAL);
  }

  move(x: number, y: number): void {
    if (Math.abs(x - this.x) + Math.abs(y - this.y) >= TOUCH_DRAG_THRESHOLD) { this.flush(); }
  }

  flush(): void {
    const press = this.pending;
    this.cancel();
    if (press) { press(); }
  }

  cancel(): void {
    if (this.timer >= 0) { clearTimeout(this.timer); }
    this.timer = -1;
    this.pending = undefined;
  }
}

export class ThreeFingerSwipe {
  private tracking: boolean = false;
  private startX: number = 0;
  private startY: number = 0;
  private switched: boolean = false;

  handle(event: TouchEvent, cancelInput: () => void, switchSpace: (direction: number) => void): boolean {
    if (event.type === TouchType.Down && event.touches.length === 1) {
      this.tracking = false;
      this.switched = false;
    }
    if (event.touches.length === 3 && (event.type === TouchType.Down || event.type === TouchType.Move)) {
      const x = (event.touches[0].x + event.touches[1].x + event.touches[2].x) / 3;
      const y = (event.touches[0].y + event.touches[1].y + event.touches[2].y) / 3;
      if (!this.tracking) {
        this.tracking = true;
        this.startX = x;
        this.startY = y;
        cancelInput();
      }
      const horizontal = x - this.startX;
      const vertical = y - this.startY;
      if (!this.switched && Math.abs(horizontal) >= 52 && Math.abs(horizontal) > Math.abs(vertical) * 1.5) {
        this.switched = true;
        switchSpace(horizontal < 0 ? 1 : -1);
      }
    }
    if (!this.tracking) { return false; }
    if (event.type === TouchType.Cancel) {
      this.tracking = false;
      this.switched = false;
    }
    return true;
  }
}
