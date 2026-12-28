import { fileIo, picker } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { WorldCard, parseWorldCardJson } from '../model/WorldCard'

export class WorldCardImport {
  static async select(context: Context): Promise<WorldCard | undefined> {
    const options = new picker.DocumentSelectOptions(); options.fileSuffixFilters = ['世界卡|.json']; options.maxSelectNumber = 1
    const uris = await new picker.DocumentViewPicker(context).select(options)
    if (!uris.length) { return undefined }
    const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_ONLY)
    try {
      const size = (await fileIo.stat(file.fd)).size
      if (size <= 0 || size > 512000) { throw new Error('请选择小于 500 KB 的世界卡 JSON') }
      const buffer = new ArrayBuffer(size); const read = await fileIo.read(file.fd, buffer)
      return parseWorldCardJson(util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer, 0, read)))
    } finally { await fileIo.close(file) }
  }
}
