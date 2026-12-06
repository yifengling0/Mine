import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

export function prepareGuestMachineId(context: common.UIAbilityContext): boolean {
  let staged = '';
  try {
    const odid = deviceInfo.ODID?.toLowerCase();
    if (!odid || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(odid) ||
        odid === '00000000-0000-0000-0000-000000000000') {
      return false;
    }
    const digest = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: util.TextEncoder.create().encodeInto('com.pomelotech.hsm.darwin.machine-id.v1/' + odid) });
    const bytes = digest.digestSync().data;
    let id = '';
    for (let index = 0; index < 16; index++) {
      id += bytes[index].toString(16).padStart(2, '0');
    }
    const path = context.filesDir + '/hsm-machine-id';
    if (fileIo.accessSync(path) && fileIo.readTextSync(path) === id) {
      return true;
    }
    staged = path + '.' + util.generateRandomUUID(true);
    const output = fileIo.openSync(staged, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
    try {
      if (fileIo.writeSync(output.fd, id) !== id.length) {
        return false;
      }
    } finally {
      fileIo.closeSync(output);
    }
    fileIo.renameSync(staged, path);
    staged = '';
    return true;
  } catch (_) {
    hilog.warn(0x1200, 'HSM', 'Unable to prepare the Darwin guest machine ID');
    return false;
  } finally {
    if (staged) {
      try { fileIo.unlinkSync(staged); } catch (_) {}
    }
  }
}
