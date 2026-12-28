import { NovelImportTask } from '../model/NovelImportTask'
import { StoryIndexStore } from './StoryIndexStore'
import { NovelChunkProcessor } from './NovelImportWorker'
import { NovelChunkExtractor } from './NovelChunkExtractor'
import { NovelEvidenceIndexer } from './NovelEvidenceIndexer'

/** 没有端侧模型时的确定性回退：优先读取标签，也识别少量稳定的叙事句式。 */
export class RegexNovelChunkProcessor implements NovelChunkProcessor {
  private readonly indexStore: StoryIndexStore
  private readonly extractor: NovelChunkExtractor = new NovelChunkExtractor()
  private readonly evidence: NovelEvidenceIndexer | undefined

  constructor(indexStore: StoryIndexStore, evidence?: NovelEvidenceIndexer) {
    this.indexStore = indexStore
    this.evidence = evidence
  }

  async processChunk(task: NovelImportTask, chunkIndex: number, text: string, startOffset: number = 0): Promise<void> {
    if (this.evidence !== undefined) {
      await this.evidence.indexBlock(task.storyId, task.id, chunkIndex, text, startOffset)
      // 规则只写未确认的出现证据，不把同块共现升级成已确认身份/时间线。
      return
    }
    const extraction = this.extractor.extract(text)
    // 将当前分块交给索引层，由索引层按实体名称截取局部摘要，
    // 避免实体出现在分块后半段时只得到无关的前 200 字。
    await this.indexStore.saveExtraction(task.storyId, extraction, text, chunkIndex)
  }

  /** 正则回退不持有模型；保留统一生命周期契约，便于替换为端侧模型。 */
  async dispose(): Promise<void> {
    await this.evidence?.dispose()
  }

  async completeSource(task: NovelImportTask): Promise<void> { await this.evidence?.completeSource(task.storyId, task.id) }

  async restoreEvidenceChunk(task: NovelImportTask, chunkIndex: number, text: string, startOffset: number): Promise<void> {
    await this.evidence?.indexBlock(task.storyId, task.id, chunkIndex, text, startOffset)
  }

}
