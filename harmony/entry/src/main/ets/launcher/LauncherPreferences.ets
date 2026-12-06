import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo, fileShare, fileUri, picker } from '@kit.CoreFileKit';

export interface SharedFolder {
  name: string;
  uri: string;
}

export interface LauncherSettings {
  theme: number;
  iconSize: number;
  blur: boolean;
  motion: boolean;
  desktopScale: number;
  desktopTouchpad: boolean;
  wordInstalled: boolean;
  folders: SharedFolder[];
}

export class LauncherPreferences {
  static open(context: common.UIAbilityContext): preferences.Preferences {
    return preferences.getPreferencesSync(context, { name: 'hsm-launcher' });
  }

  static load(context: common.UIAbilityContext): LauncherSettings {
    const store = LauncherPreferences.open(context);
    const theme = Number(store.getSync('theme', 0));
    const iconSize = Number(store.getSync('iconSize', 1));
    const desktopScale = Number(store.getSync('desktopScale', 150));
    return {
      theme: theme === 1 || theme === 2 ? theme : 0,
      iconSize: iconSize === 0 || iconSize === 2 ? iconSize : 1,
      blur: store.getSync('blur', true) === true,
      motion: store.getSync('motion', true) === true,
      desktopScale: [100, 125, 150, 175].includes(desktopScale) ? desktopScale : 150,
      desktopTouchpad: store.getSync('desktopTouchpad', false) === true,
      wordInstalled: store.getSync('wordInstalled', false) === true,
      folders: JSON.parse(String(store.getSync('folders', '[]'))) as SharedFolder[]
    };
  }

  static save(context: common.UIAbilityContext, key: string, value: preferences.ValueType): void {
    const store = LauncherPreferences.open(context);
    const previous = store.getSync(key, value);
    store.putSync(key, value);
    try { store.flushSync(); }
    catch (error) {
      store.putSync(key, previous);
      throw new Error((error as Error).message);
    }
  }

  private static policy(uri: string): fileShare.PolicyInfo[] {
    return [{ uri: uri, operationMode: fileShare.OperationMode.READ_MODE }];
  }

  static async addFolder(context: common.UIAbilityContext, current: SharedFolder[]): Promise<SharedFolder[]> {
    if (!canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection') ||
      !canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')) {
      throw new Error('当前设备暂不支持授权共享目录');
    }
    const result = await new picker.DocumentViewPicker(context).select({
      selectMode: picker.DocumentSelectMode.FOLDER, maxSelectNumber: 1
    });
    if (result.length === 0) { return current; }
    const uri = result[0];
    const folder = new fileUri.FileUri(uri);
    if (!uri.startsWith('file://') || folder.isRemoteUri()) { throw new Error('请选择本机目录'); }
    if (current.some((item: SharedFolder) => item.uri === uri)) { throw new Error('该目录已添加'); }
    const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      if (!(await fileIo.stat(file.fd)).isDirectory()) { throw new Error('请选择一个目录'); }
    } finally { await fileIo.close(file); }
    const policy = LauncherPreferences.policy(uri);
    await fileShare.persistPermission(policy);
    const after = current.concat([{ name: folder.name || '共享目录', uri: uri }]);
    try { LauncherPreferences.save(context, 'folders', JSON.stringify(after)); }
    catch (error) {
      await fileShare.revokePermission(policy);
      throw new Error((error as Error).message);
    }
    return after;
  }

  static async removeFolder(context: common.UIAbilityContext, current: SharedFolder[],
    folder: SharedFolder): Promise<SharedFolder[]> {
    const policy = LauncherPreferences.policy(folder.uri);
    if ((await fileShare.checkPersistentPermission(policy))[0]) { await fileShare.revokePermission(policy); }
    const after = current.filter((item: SharedFolder) => item.uri !== folder.uri);
    LauncherPreferences.save(context, 'folders', JSON.stringify(after));
    return after;
  }

  static async activateFolder(folder: SharedFolder): Promise<void> {
    await fileShare.activatePermission(LauncherPreferences.policy(folder.uri));
  }
}
