import { util } from '@kit.ArkTS'
import { fileIo, fileUri, picker } from '@kit.CoreFileKit'
import { GlobalCharacter } from '../model/GlobalCharacter'

interface CharacterCardData {
  name?: string
  aliases?: string
  description?: string
  personality?: string
  background?: string
  scenario?: string
  first_mes?: string
  mes_example?: string
}

interface CharacterCardDocument extends CharacterCardData {
  spec?: string
  data?: CharacterCardData
}

/** 导入酒馆 JSON 卡，以及包含 chara/ccv3 文本块的 PNG 卡。只解析资料，不执行卡片里的指令。 */
export function parseCharacterCardJson(text: string): GlobalCharacter {
  const document = JSON.parse(text.replace(/^\uFEFF/, '')) as CharacterCardDocument
  if (document === null || typeof document !== 'object' || Array.isArray(document)) {
    throw new Error('人物卡必须是 JSON 对象')
  }
  let data: CharacterCardData = document
  if (document.spec !== undefined) {
    if (document.spec !== 'chara_card_v2' && document.spec !== 'chara_card_v3') {
      throw new Error('暂不支持此人物卡格式')
    }
    if (document.data === undefined || document.data === null || typeof document.data !== 'object' || Array.isArray(document.data)) {
      throw new Error('人物卡缺少 data 资料')
    }
    data = document.data
  }
  if (typeof data.name !== 'string' || data.name.trim().length === 0) {
    throw new Error('人物卡缺少人物名称')
  }
  const sections: string[] = []
  if (typeof data.background === 'string' && data.background.trim().length > 0) { sections.push(data.background.trim()) }
  if (typeof data.scenario === 'string' && data.scenario.trim().length > 0) { sections.push(`场景设定：\n${data.scenario.trim()}`) }
  if (typeof data.first_mes === 'string' && data.first_mes.trim().length > 0) { sections.push(`参考开场：\n${data.first_mes.trim()}`) }
  if (typeof data.mes_example === 'string' && data.mes_example.trim().length > 0) { sections.push(`对话示例：\n${data.mes_example.trim()}`) }
  return new GlobalCharacter(0, data.name.trim(), typeof data.aliases === 'string' ? data.aliases : '',
    typeof data.description === 'string' ? data.description : '', typeof data.personality === 'string' ? data.personality : '',
    sections.join('\n\n'), '', 0, 0, text)
}

export function isCharacterCardPng(bytes: Uint8Array): boolean {
  const signature: number[] = [137, 80, 78, 71, 13, 10, 26, 10]
  if (bytes.length < signature.length) { return false }
  for (let index = 0; index < signature.length; index++) { if (bytes[index] !== signature[index]) { return false } }
  return true
}

export function parseCharacterCard(bytes: Uint8Array): GlobalCharacter {
  const decoder = util.TextDecoder.create('utf-8')
  if (!isCharacterCardPng(bytes)) { return parseCharacterCardJson(decoder.decodeToString(bytes)) }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  let offset = 8
  let json = ''
  while (offset + 12 <= bytes.length) {
    const length = view.getUint32(offset, false)
    if (length > bytes.length - offset - 12) { throw new Error('PNG 人物卡数据损坏') }
    const type = String.fromCharCode(bytes[offset + 4], bytes[offset + 5], bytes[offset + 6], bytes[offset + 7])
    if (type === 'tEXt') {
      const chunk = bytes.slice(offset + 8, offset + 8 + length)
      const separator = chunk.indexOf(0)
      if (separator > 0) {
        const keyword = decoder.decodeToString(chunk.slice(0, separator))
        if (keyword === 'chara' || keyword === 'ccv3') {
          const encoded = decoder.decodeToString(chunk.slice(separator + 1)).trim()
          json = decoder.decodeToString(new util.Base64Helper().decodeSync(encoded))
          if (keyword === 'ccv3') { return parseCharacterCardJson(json) }
        }
      }
    }
    offset += length + 12
    if (type === 'IEND') { break }
  }
  if (json.length === 0) { throw new Error('这张 PNG 没有可读取的人物卡资料，请导出 JSON 后导入') }
  return parseCharacterCardJson(json)
}

export class CharacterCardImport {
  static async select(context: Context): Promise<GlobalCharacter | undefined> {
    const options = new picker.DocumentSelectOptions()
    options.fileSuffixFilters = ['人物卡|.json,.png']
    options.maxSelectNumber = 1
    const uris = await new picker.DocumentViewPicker(context).select(options)
    if (uris.length === 0) { return undefined }
    const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_ONLY)
    let bytes: Uint8Array
    try {
      const size = (await fileIo.stat(file.fd)).size
      if (size <= 0 || size > 8 * 1024 * 1024) { throw new Error('请选择小于 8 MB 的人物卡') }
      const buffer = new ArrayBuffer(size)
      let offset = 0
      while (offset < size) {
        const part = new ArrayBuffer(size - offset)
        const count = await fileIo.read(file.fd, part)
        if (count <= 0) { throw new Error('人物卡未读取完整，请重新选择') }
        new Uint8Array(buffer).set(new Uint8Array(part, 0, count), offset)
        offset += count
      }
      bytes = new Uint8Array(buffer)
    } finally {
      await fileIo.close(file.fd)
    }
    const character = parseCharacterCard(bytes)
    if (isCharacterCardPng(bytes)) {
      character.avatarUri = await CharacterCardImport.copyImage(context, uris[0])
    }
    return character
  }

  static async copyImage(context: Context, uri: string): Promise<string> {
    const directory = `${context.filesDir}/character-images`
    if (!await fileIo.access(directory)) { await fileIo.mkdir(directory) }
    const path = `${directory}/${Date.now()}-${Math.floor(Math.random() * 1000000)}.png`
    await fileIo.copy(uri, fileUri.getUriFromPath(path))
    return path
  }
}
