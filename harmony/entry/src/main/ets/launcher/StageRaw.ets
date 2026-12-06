import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';

export async function stageRaw(context: common.UIAbilityContext, name: string, path: string): Promise<void> {
  const bytes = await context.resourceManager.getRawFileContent(name);
  const output = await fileIo.open(path, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE |
    fileIo.OpenMode.TRUNC);
  try {
    const payload = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
      bytes.buffer : bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    let offset = 0;
    while (offset < bytes.byteLength) {
      const written = await fileIo.write(output.fd, offset === 0 ? payload : payload.slice(offset));
      if (written <= 0) { throw new Error('运行时文件写入不完整'); }
      offset += written;
    }
  } finally {
    await fileIo.close(output);
  }
}
