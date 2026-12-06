export function runProbe(path: string, diagnoseCalls?: boolean, args?: string[], surface?: string,
  compositorMode?: number, applicationKey?: string): Promise<string>;
export function desktopReady(surface: string): boolean;
export function rehostWindow(desktopSurface: string, windowSurface: string, detach: boolean, token?: string): boolean;
export function desktopFullscreen(surface: string, appKey?: string): string;
export function detachedWindowStatus(windowSurface: string): number;
export function sendWindowInput(surface: string, x: number, y: number, width: number, height: number, button: number): boolean;
export function sendKey(surface: string, code: number, down: boolean): boolean;
export function sendScroll(surface: string, x: number, y: number, width: number, height: number,
  horizontal: number, vertical: number, wheel: boolean, ended: boolean): boolean;
export function copyApplication(sourceFd: number, destination: string): Promise<string>;
export function diskImageImportAvailable(): boolean;
export function openGuestDocument(installation: string, path: string, directory: boolean): number;
export interface ApplicationIcon {
  pixels: ArrayBuffer;
  width: number;
  height: number;
}
export function applicationIcon(bundle: string): Promise<ApplicationIcon | undefined>;
export function applicationTitle(bundle: string): Promise<string>;
export function desktopMenu(surface: string, fullscreenToken?: string): string;
export function desktopMenuAction(surface: string, key: string, action: string, fullscreenToken?: string): boolean;
export function desktopOpenDocument(surface: string, key: string, document: string): boolean;
export function activateDesktopApplication(surface: string, key: string): boolean;
export function terminateDesktopApplication(surface: string, key: string, force: boolean): boolean;
