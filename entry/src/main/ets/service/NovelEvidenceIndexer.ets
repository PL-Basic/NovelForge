import { StoryIndexStore } from './StoryIndexStore'
import { RagStore, splitRagText } from './RagStore'
import { StoryObjectType } from '../model/StoryObject'
import { ObjectCandidate } from '../model/ObjectCandidate'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { util } from '@kit.ArkTS'

/** 每个标签/句式捕获位置独立记录；同名出现不自动解析为同一个身份。 */
export function extractObjectCandidates(text: string): ObjectCandidate[] {
  const result: ObjectCandidate[] = []
  const labels = new Map<string, StoryObjectType>([
    ['人物', 'character'], ['角色', 'character'], ['地点', 'location'], ['场景', 'location'],
    ['事件', 'event'], ['剧情', 'event'],
    ['动物', 'animal'], ['生态', 'ecology'], ['生态圈', 'ecology'], ['物品', 'item'], ['道具', 'item'],
    ['组织', 'organization'], ['能力', 'ability'], ['其他', 'other']
  ])
  let lineStart = 0
  for (const line of text.split('\n')) {
    const label = /^\s*([^：:]+)[：:]([^\r\n]*)/.exec(line)
    const type = label === null ? undefined : labels.get(label[1].trim())
    if (label !== null && type !== undefined) {
      const payloadStart = line.indexOf('：') >= 0 &&
        (line.indexOf(':') < 0 || line.indexOf('：') < line.indexOf(':')) ? line.indexOf('：') + 1 : line.indexOf(':') + 1
      const values = /[^、,，;；|]+/g
      let value = values.exec(label[2])
      while (value !== null) {
        const name = value[0].trim()
        const start = lineStart + payloadStart + value.index + value[0].indexOf(name)
        if (name.length > 0 && name.length <= 40) {
          result.push(new ObjectCandidate(type, name, start, start + name.length, 'label'))
        }
        value = values.exec(label[2])
      }
    } else {
      appendPatternCandidates(result, line, lineStart, 'character', /([\u4e00-\u9fff]{2,4}?)(?:说道|说|道|问道|答道|笑道|喊道|叹道)/g)
      appendPatternCandidates(result, line, lineStart, 'location', /(?:在|到|从|于|向)([\u4e00-\u9fff]{2,8}(?:城|村|镇|宫|殿|府|山|河|街|楼|院|谷|国|岛|湖|海|大陆))/g)
      appendPatternCandidates(result, line, lineStart, 'event', /(?:发生|爆发|开始|结束|迎来)([\u4e00-\u9fff]{1,16}?(?:战役|战争|会议|仪式|婚礼|袭击|行动|叛乱|事故|灾难|冲突))/g)
    }
    lineStart += line.length + 1
  }
  return result
}

function appendPatternCandidates(result: ObjectCandidate[], line: string, offset: number,
  type: StoryObjectType, pattern: RegExp): void {
  const noise = ['然后', '于是', '因为', '所以', '但是', '我们', '他们', '自己', '这个', '那个']
  let match = pattern.exec(line)
  while (match !== null) {
    const name = match[1]
    const start = offset + match.index + match[0].indexOf(name)
    if (noise.indexOf(name) < 0) { result.push(new ObjectCandidate(type, name, start, start + name.length, 'pattern')) }
    match = pattern.exec(line)
  }
}

/** 全文证据和词索引优先落盘；对象识别失败不意味着原文被丢弃。 */
export class NovelEvidenceIndexer {
  private readonly objects: StoryIndexStore
  private readonly rag: RagStore
  constructor(objects: StoryIndexStore, rag: RagStore) { this.objects = objects; this.rag = rag }

  async indexBlock(storyId: string, sourceId: string, blockIndex: number, text: string, offset: number = 0, repairing: boolean = false): Promise<void> {
    if (!storyId.trim() || !sourceId.trim() || !Number.isSafeInteger(blockIndex) || blockIndex < 0 ||
      !Number.isSafeInteger(offset) || offset < 0 || !Number.isSafeInteger(offset + text.length) ||
      !Number.isSafeInteger(blockIndex * 10000)) { throw new Error('对象索引来源或偏移无效') }
    const md = cryptoFramework.createMd('SHA256')
    await md.update({ data: new util.TextEncoder().encodeInto(text) })
    let digest = ''
    for (const value of (await md.digest()).data) { digest += value.toString(16).padStart(2, '0') }
    await this.objects.verifyImportBlock(storyId, sourceId, blockIndex, offset, offset + text.length, digest, text, repairing)
    await this.rag.invalidateNovelSource(storyId, sourceId)
    await this.objects.quarantineLegacyImportCandidates(storyId, sourceId)
    const passages = splitRagText(text)
    const chunkIds: number[] = []
    for (let index = 0; index < passages.length; index++) {
      const passage = passages[index]
      chunkIds.push(await this.objects.saveStoryChunk(storyId, sourceId, blockIndex * 10000 + index,
        offset + passage.startOffset, offset + passage.endOffset, passage.text))
    }
    await this.rag.indexSource(storyId, '', `${sourceId}:block:${blockIndex}`, 'novel', text, blockIndex, offset)
    for (const candidate of extractObjectCandidates(text)) {
      const passageIndex = passages.findIndex((item) => item.startOffset <= candidate.startOffset && item.endOffset >= candidate.endOffset)
      // 标签名可能恰好跨分段边界；补存最小原文段，不丢弃候选。
      if (passageIndex < 0) {
        const chunk = await this.objects.saveStoryChunk(storyId, sourceId, blockIndex * 10000 + passages.length,
          offset + candidate.startOffset, offset + candidate.endOffset, candidate.name)
        await this.objects.saveImportCandidate(storyId, sourceId, chunk, candidate, offset)
      } else {
        await this.objects.saveImportCandidate(storyId, sourceId, chunkIds[passageIndex], candidate, offset)
      }
    }
    await this.objects.finishImportBlock(storyId, sourceId, blockIndex)
  }

  async dispose(): Promise<void> { await this.rag.close() }
  async completeSource(storyId: string, sourceId: string): Promise<void> {
    if (!await this.objects.hasCompleteImportBlocks(storyId, sourceId)) {
      throw new Error('原文证据分块未全部完成，不能标记导入完成')
    }
    await this.rag.markNovelSourceComplete(storyId, sourceId)
  }
}
