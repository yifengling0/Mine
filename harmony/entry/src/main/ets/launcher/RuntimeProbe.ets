import { bundleManager, common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { stageRaw } from './StageRaw';
import { prepareGuestMachineId } from './GuestIdentity';
import { ApplicationIcon, applicationIcon, applicationTitle, runProbe } from 'libmine_ohos_host.so';

const ARCHIVE: string = 'mine-arm64-runtime.zip';
const ARCHIVE_DIGEST: string = 'mine-arm64-runtime.sha256';
const GEEKBENCH_ARCHIVE: string = 'mine-geekbench7.zip';
const APPLICATION_ARCHIVE: string = 'mine-application.zip';
const APPLICATION_MANIFEST: string = 'mine-application.json';

export interface GuestApplication {
  title: string;
  executable: string;
  arguments?: string[];
  identifier?: string;
  installation?: string;
}

export interface GuestLaunchRequest {
  key: string;
  document: string;
}

export async function loadGuestApplication(context: common.UIAbilityContext): Promise<GuestApplication | undefined> {
  let manifest: string;
  const debugArchive = getDebugApplicationArchive(context);
  if (debugArchive) {
    manifest = await fileIo.readText(context.getApplicationContext().filesDir + '/' + APPLICATION_MANIFEST);
  } else {
    const resources = await context.resourceManager.getRawFileList('');
    if (!resources.includes(APPLICATION_ARCHIVE) || !resources.includes(APPLICATION_MANIFEST)) { return undefined; }
    const bytes = await context.resourceManager.getRawFileContent(APPLICATION_MANIFEST);
    manifest = util.TextDecoder.create('utf-8').decodeToString(bytes);
  }
  const app = JSON.parse(manifest) as GuestApplication;
  if (!app.title || !/^Applications\/[^/\\]+\.app\/Contents\/MacOS\/[^/\\]+$/.test(app.executable) ||
    app.executable.endsWith('/.') || app.executable.endsWith('/..')) {
    throw new Error('应用组件清单无效');
  }
  return app;
}

function getDebugApplicationArchive(context: common.UIAbilityContext): string | undefined {
  if (!context.applicationInfo.debug) { return undefined; }
  const files = context.getApplicationContext().filesDir;
  const archive = files + '/' + APPLICATION_ARCHIVE;
  const manifest = files + '/' + APPLICATION_MANIFEST;
  return fileIo.accessSync(archive) && fileIo.accessSync(manifest) ? archive : undefined;
}

export async function hasRuntimeProbe(context: common.UIAbilityContext): Promise<boolean> {
  return (await context.resourceManager.getRawFileList('')).includes(ARCHIVE);
}

export async function hasGeekbenchProbe(context: common.UIAbilityContext): Promise<boolean> {
  return (await context.resourceManager.getRawFileList('')).includes(GEEKBENCH_ARCHIVE);
}

async function unpack(context: common.UIAbilityContext, staging: string, name: string): Promise<void> {
  const archive = staging + '/' + name;
  await stageRaw(context, name, archive);
  await zlib.decompressFile(archive, staging + '/guest');
}

const runtimePreparations: Map<string, Promise<void>> = new Map<string, Promise<void>>();

async function cleanRuntimeDirectory(path: string): Promise<void> {
  try {
    if (fileIo.accessSync(path)) { await fileIo.rmdir(path); }
  } catch (error) {
    hilog.warn(0x1200, 'MineRuntime', 'Remove temporary runtime: %{public}s', (error as Error).message);
  }
}

async function runtimeReceipt(context: common.UIAbilityContext): Promise<string> {
  const resources = await context.resourceManager.getRawFileList('');
  if (resources.includes(ARCHIVE_DIGEST)) {
    const bytes = await context.resourceManager.getRawFileContent(ARCHIVE_DIGEST);
    const digest = util.TextDecoder.create('utf-8').decodeToString(bytes);
    if (!/^[a-f0-9]{64}$/.test(digest)) { throw new Error('运行时指纹无效'); }
    return '/.mine-ready-sha256-' + digest;
  }
  const bundle = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
  return '/.mine-ready-' + bundle.versionCode + '-' + bundle.updateTime;
}

async function installRuntime(context: common.UIAbilityContext, installation: string): Promise<void> {
  const started = Date.now();
  const live = installation + '/guest/runtime';
  const previous = installation + '/.runtime-previous';
  const stage = installation + '/.runtime-stage';
  let step = '检查已安装运行时';
  try {
    const receipt = await runtimeReceipt(context);
    if (fileIo.accessSync(previous) && !fileIo.accessSync(live)) { await fileIo.rename(previous, live); }
    if (fileIo.accessSync(live + receipt) && fileIo.accessSync(live + '/arm64/usr/lib/libSystem.B.dylib')) {
      await cleanRuntimeDirectory(previous);
      hilog.info(0x1200, 'MineRuntime', 'reused runtime in %{public}d ms', Date.now() - started);
      return;
    }
    step = '创建暂存目录';
    if (fileIo.accessSync(stage)) { await fileIo.rmdir(stage); }
    await fileIo.mkdir(stage + '/guest', true);
    step = '解压运行时';
    await unpack(context, stage, ARCHIVE);
    const prepared = stage + '/guest/runtime';
    if (!fileIo.accessSync(prepared + '/arm64/usr/lib/libSystem.B.dylib')) { throw new Error('运行时缺少 libSystem'); }
    step = '写入版本标记';
    fileIo.closeSync(fileIo.openSync(prepared + receipt, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY));
    step = '替换旧运行时';
    if (fileIo.accessSync(previous)) { await fileIo.rmdir(previous); }
    if (fileIo.accessSync(live)) { await fileIo.rename(live, previous); }
    try { await fileIo.rename(prepared, live); }
    catch (error) {
      if (fileIo.accessSync(previous)) { await fileIo.rename(previous, live); }
      throw error as Error;
    }
    await cleanRuntimeDirectory(previous);
    hilog.info(0x1200, 'MineRuntime', 'installed runtime in %{public}d ms', Date.now() - started);
  } catch (error) {
    throw new Error(step + '：' + (error as Error).message);
  } finally {
    await cleanRuntimeDirectory(stage);
  }
}

function prepareInstalledRuntime(context: common.UIAbilityContext, installation: string): Promise<void> {
  const current = runtimePreparations.get(installation);
  if (current) { return current; }
  const preparation = installRuntime(context, installation).finally(() => { runtimePreparations.delete(installation); });
  runtimePreparations.set(installation, preparation);
  return preparation;
}

async function prepareDebugApplication(context: common.UIAbilityContext, archive: string): Promise<string> {
  const stat = await fileIo.stat(archive);
  const staging = context.cacheDir + '/mine-app-' + stat.size + '-' + stat.mtime + '-' + stat.ctime;
  if (await fileIo.access(staging)) { return staging; }
  const pending = await fileIo.mkdtemp(context.cacheDir + '/mine-app-extract-XXXXXX');
  try {
    await fileIo.mkdir(pending + '/guest');
    await zlib.decompressFile(archive, pending + '/guest');
    await fileIo.rename(pending, staging);
  } finally {
    if (await fileIo.access(pending)) { await fileIo.rmdir(pending); }
  }
  return staging;
}

function guestBundlePath(app: GuestApplication): string {
  const bundle = app.executable.substring(0, app.executable.lastIndexOf('/Contents/MacOS/'));
  return /^Applications\/[^/\\]+\.app$/.test(bundle) ? bundle : '';
}

export async function readGuestApplicationTitle(app: GuestApplication): Promise<string> {
  const bundle = guestBundlePath(app);
  if (!bundle || !app.installation) { return app.title; }
  try { return await applicationTitle(app.installation + '/guest/' + bundle); }
  catch (_) { return app.title; }
}

export async function readGuestApplicationIcon(context: common.UIAbilityContext,
  app: GuestApplication): Promise<ApplicationIcon | undefined> {
  const bundle = guestBundlePath(app);
  if (!bundle) { return undefined; }
  if (app.installation) { return await applicationIcon(app.installation + '/guest/' + bundle); }
  const archive = getDebugApplicationArchive(context);
  if (archive) {
    const staging = await prepareDebugApplication(context, archive);
    return await applicationIcon(staging + '/guest/' + bundle);
  }
  const staging = await fileIo.mkdtemp(context.cacheDir + '/mine-icon-XXXXXX');
  try {
    await fileIo.mkdir(staging + '/guest');
    await unpack(context, staging, APPLICATION_ARCHIVE);
    return await applicationIcon(staging + '/guest/' + bundle);
  } finally {
    await fileIo.rmdir(staging);
  }
}

export async function runGeekbenchProbe(context: common.UIAbilityContext, cpu: boolean): Promise<string> {
  const staging = await fileIo.mkdtemp(context.cacheDir + '/mine-arm64-XXXXXX');
  try {
    const root = staging + '/guest';
    await fileIo.mkdir(root);
    await unpack(context, staging, ARCHIVE);
    await unpack(context, staging, GEEKBENCH_ARCHIVE);
    if (prepareGuestMachineId(context)) {
      await fileIo.copyFile(context.filesDir + '/hsm-machine-id', root + '/.mine-machine-id');
    }
    const args: string[] = cpu ? ['--cpu'] : ['--sysinfo'];
    return await runProbe(root + '/geekbench_aarch64', true, args);
  } finally {
    await fileIo.rmdir(staging);
  }
}

export async function runRuntimeProbe(context: common.UIAbilityContext, diagnoseCalls: boolean): Promise<string> {
  const staging = await fileIo.mkdtemp(context.cacheDir + '/mine-arm64-XXXXXX');
  try {
    const root = staging + '/guest';
    await fileIo.mkdir(root);
    await unpack(context, staging, ARCHIVE);
    if (!diagnoseCalls) return await runProbe(root + '/mine-runtime-probe');
    const names: string[] = ['mine-runtime-probe', 'ohos-runtime-objc', 'ohos-runtime-cxx', 'ohos-runtime-foundation',
      'ohos-runtime-services'];
    const labels: string[] = ['C 与多线程', 'Objective-C', 'C++ 异常', 'Foundation', 'libc、图像、加密与电源'];
    const reports: string[] = [];
    let passed = true;
    for (let index = 0; index < names.length; index++) {
      try {
        const result = await runProbe(root + '/' + names[index], true);
        const status = result.split('\n')[0];
        const ok = /\| exit=0$/.test(status);
        passed = passed && ok;
        // The detailed trace can contain thousands of lines. Keep the probe's
        // measurements and exit status in the operator-facing summary.
        const measurements = result.split('\n').filter((line: string) =>
          line.startsWith('file read ') || line.startsWith('power=') || line.startsWith('sources='));
        reports.push(labels[index] + ' · ' + status + (measurements.length ? '\n' + measurements.join('\n') : ''));
      } catch (error) {
        passed = false;
        reports.push(labels[index] + ' · ' + (error as Error).message.split('\n')[0]);
      }
    }
    return reports.join('\n') + (passed ? '\nexit=0' : '\n存在失败项');
  } finally {
    await fileIo.rmdir(staging);
  }
}

export async function runWindowProbe(context: common.UIAbilityContext, surface: string,
  executable: string, app?: GuestApplication, desktop: boolean = false, document: string = ''): Promise<string> {
  if (app?.installation) {
    const guest = app.installation + '/guest';
    await prepareInstalledRuntime(context, app.installation);
    if (prepareGuestMachineId(context)) {
      try { await fileIo.copyFile(context.filesDir + '/hsm-machine-id', guest + '/.mine-machine-id'); }
      catch (error) { throw new Error('准备应用标识：' + (error as Error).message); }
    }
    const args = document ? ['--mine-open-document=' + document, ...(app.arguments ?? [])] : app.arguments ?? [];
    const diagnose = context.applicationInfo.debug;
    return desktop ? await runProbe(guest + '/' + app.executable, diagnose, args, surface, 2, app.installation) :
      await runProbe(guest + '/' + app.executable, diagnose, args, surface, 0);
  }
  const debugArchive = app ? getDebugApplicationArchive(context) : undefined;
  const staging = debugArchive ? await prepareDebugApplication(context, debugArchive) :
    await fileIo.mkdtemp(context.cacheDir + '/mine-arm64-XXXXXX');
  try {
    if (!debugArchive) { await fileIo.mkdir(staging + '/guest'); }
    await unpack(context, staging, ARCHIVE);
    if ((await context.resourceManager.getRawFileList('')).includes('mine-us.xkb')) {
      await stageRaw(context, 'mine-us.xkb', staging + '/guest/us.xkb');
    }
    if (app) {
      if (!debugArchive) { await unpack(context, staging, APPLICATION_ARCHIVE); }
      if (prepareGuestMachineId(context)) {
        await fileIo.copyFile(context.filesDir + '/hsm-machine-id', staging + '/guest/.mine-machine-id');
      }
      return desktop ?
        await runProbe(staging + '/guest/' + app.executable, true, app.arguments ?? [], surface, 2, 'bundled') :
        await runProbe(staging + '/guest/' + app.executable, true, app.arguments ?? [], surface, 0);
    }
    return await runProbe(staging + '/guest/' + executable, true,
      executable === 'ohos-appkit-probe' ? ['--diagnose'] : [], surface, desktop ? 2 : 0);
  } finally {
    if (!debugArchive) { await fileIo.rmdir(staging); }
  }
}

export async function runDesktop(context: common.UIAbilityContext, surface: string,
  shouldStart: () => boolean): Promise<string> {
  const staging = await fileIo.mkdtemp(context.cacheDir + '/desk-XXXXXX');
  try {
    if ((await context.resourceManager.getRawFileList('')).includes('mine-us.xkb')) {
      await stageRaw(context, 'mine-us.xkb', staging + '/us.xkb');
    }
    if (!shouldStart()) { return '桌面已关闭'; }
    return await runProbe(staging + '/wayland', false, [], surface, 1);
  } finally {
    await fileIo.rmdir(staging);
  }
}
