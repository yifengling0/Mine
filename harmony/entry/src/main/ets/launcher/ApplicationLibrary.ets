import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { KeyCode } from '@kit.InputKit';
import { copyApplication, desktopOpenDocument, diskImageImportAvailable, openGuestDocument } from 'libmine_ohos_host.so';
import { GuestApplication, loadGuestApplication, readGuestApplicationTitle } from './RuntimeProbe';

function libraryRoot(context: common.UIAbilityContext): string {
  return context.getApplicationContext().filesDir + '/Applications';
}

export function applicationKey(app: GuestApplication): string {
  return app.installation ?? 'bundled';
}

export function isOpenDocumentShortcut(event: KeyEvent): boolean {
  return event.type === KeyType.Down && event.keyCode === KeyCode.KEYCODE_O && event.metaKey === 1 &&
    !event.getModifierKeyState?.(['Ctrl']) && !event.getModifierKeyState?.(['Alt']) &&
    !event.getModifierKeyState?.(['Shift']);
}

export async function openDesktopDocument(context: common.UIAbilityContext, surface: string,
  installation: string): Promise<boolean> {
  const document = await pickGuestDocument(context, installation);
  if (!document) { return false; }
  if (!desktopOpenDocument(surface, installation, document)) {
    throw new Error('应用已退出，请重新打开文档');
  }
  return true;
}

export async function listApplications(context: common.UIAbilityContext): Promise<GuestApplication[]> {
  const applications: GuestApplication[] = [];
  const root = libraryRoot(context);
  if (await fileIo.access(root)) {
    for (const directory of (await fileIo.listFile(root)).sort()) {
      if (!/^app-[a-zA-Z0-9]+$/.test(directory)) { continue; }
      const path = root + '/' + directory;
      const recorded = JSON.parse(await fileIo.readText(path + '/application.json')) as GuestApplication;
      recorded.installation = path;
      applications.push(recorded);
    }
  }
  await Promise.all(applications.map(async (app: GuestApplication) => {
    app.title = await readGuestApplicationTitle(app);
  }));
  const bundled = await loadGuestApplication(context);
  if (bundled) { applications.push(bundled); }
  return applications;
}

export async function removeApplication(context: common.UIAbilityContext, app: GuestApplication): Promise<void> {
  if (!app.installation) {
    throw new Error('内置应用不可移除');
  }
  const prefix = libraryRoot(context) + '/app-';
  if (!app.installation.startsWith(prefix)) {
    throw new Error('应用路径无效');
  }
  if (await fileIo.access(app.installation)) {
    await fileIo.rmdir(app.installation);
  }
}

export async function pickApplication(context: common.UIAbilityContext): Promise<GuestApplication | undefined> {
  const supportsDmg = diskImageImportAvailable();
  const uris = await new picker.DocumentViewPicker(context).select({
    selectMode: supportsDmg ? picker.DocumentSelectMode.MIXED : picker.DocumentSelectMode.FOLDER, maxSelectNumber: 1
  });
  if (!uris.length) { return undefined; }
  const uri = uris[0];
  if (!uri.startsWith('file://')) { throw new Error('请选择本地的 macOS 应用'); }
  const name = new fileUri.FileUri(uri).name;
  const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try { return await importApplication(context, source.fd, name); }
  finally { await fileIo.close(source); }
}

export function applicationImportLabel(): string {
  return diskImageImportAvailable() ? '导入 macOS 应用（.dmg / .app）' : '导入 macOS 应用（.app）';
}

export async function pickGuestDocument(context: common.UIAbilityContext, installation: string):
  Promise<string | undefined> {
  const uris = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: 1 });
  if (!uris.length) { return undefined; }
  const uri = uris[0];
  const name = new fileUri.FileUri(uri).name;
  if (!name || name === '.' || name === '..' || /[/\\\x00-\x1f]/.test(name)) {
    throw new Error('文件名称无效');
  }
  const guest = installation + '/guest/';
  const documents = guest + 'home/Documents';
  if (!(await fileIo.access(documents))) { await fileIo.mkdir(documents, true); }
  const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const directory = await fileIo.mkdtemp(documents + '/import-XXXXXX');
    const destination = directory + '/' + name;
    try {
      await fileIo.copyFile(source.fd, destination);
    } catch (error) {
      await fileIo.rmdir(directory);
      throw new Error((error as Error).message);
    }
    return destination.substring(guest.length);
  } finally {
    await fileIo.close(source);
  }
}

export interface GuestDocumentEntry {
  name: string;
  directory: boolean;
}

export async function guestDocuments(installation: string, path: string): Promise<GuestDocumentEntry[]> {
  if (!path && !(await fileIo.access(installation + '/guest/home/Documents'))) { return []; }
  const fd = openGuestDocument(installation, path, true);
  try {
    const directory = '/proc/self/fd/' + fd;
    const names = await fileIo.listFile(directory);
    const result: GuestDocumentEntry[] = [];
    for (const name of names) {
      if (!name || name.startsWith('.') || /[/\\\x00-\x1f\x7f]/.test(name)) { continue; }
      try {
        const stat = await fileIo.lstat(directory + '/' + name);
        if (stat.isFile() || stat.isDirectory()) { result.push({ name, directory: stat.isDirectory() }); }
      } catch (_) { /* A running guest can move a file while we list it. */ }
    }
    return result.sort((left: GuestDocumentEntry, right: GuestDocumentEntry) =>
      left.directory === right.directory ? left.name.localeCompare(right.name) : left.directory ? -1 : 1);
  } finally { await fileIo.close(fd); }
}

export async function exportGuestDocument(context: common.UIAbilityContext, installation: string,
  path: string): Promise<boolean> {
  const source = openGuestDocument(installation, path, false);
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [path.substring(path.lastIndexOf('/') + 1)];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (!uris.length) { return false; }
    const target = await fileIo.open(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      await fileIo.copyFile(source, target.fd);
      await fileIo.fsync(target.fd);
    } finally { await fileIo.close(target); }
    return true;
  } finally { await fileIo.close(source); }
}

export async function importApplication(context: common.UIAbilityContext, source: number,
  name: string): Promise<GuestApplication> {
  const isDmg = /^[^/\\\x00-\x1f]+\.dmg$/i.test(name) && diskImageImportAvailable();
  if (!isDmg && !/^[^/\\\x00-\x1f]+\.app$/.test(name)) {
    throw new Error(diskImageImportAvailable() ? '请选择 macOS .dmg 文件或 .app 文件夹' :
      '请选择完整的 macOS .app 文件夹');
  }
  const root = libraryRoot(context);
  if (!(await fileIo.access(root))) {
    try { await fileIo.mkdir(root); }
    catch (error) {
      if (!(await fileIo.access(root)) || !(await fileIo.stat(root)).isDirectory()) {
        throw new Error((error as Error).message);
      }
    }
  }
  const pending = await fileIo.mkdtemp(root + '/import-XXXXXX');
  let published = false;
  try {
    const applications = pending + '/guest/Applications';
    await fileIo.mkdir(applications, true);
    const metadata = await copyApplication(source, isDmg ? applications : applications + '/' + name);
    const manifest = await fileIo.open(pending + '/application.json',
      fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE);
    try { await fileIo.write(manifest.fd, metadata); }
    finally { await fileIo.close(manifest); }
    const app = JSON.parse(metadata) as GuestApplication;
    app.installation = root + '/app-' + pending.substring(pending.lastIndexOf('-') + 1);
    await fileIo.rename(pending, app.installation);
    published = true;
    return app;
  } finally {
    if (!published) { await fileIo.rmdir(pending); }
  }
}
