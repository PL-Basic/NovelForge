import { picker, fileIo } from '@kit.CoreFileKit'
import { NovelImportTask } from '../model/NovelImportTask'
import { NovelImportStore } from './NovelImportStore'
import { NovelImportWorker, NovelChunkProcessor } from './NovelImportWorker'
import { NovelFileStore } from './NovelFileStore'
import { RegexNovelChunkProcessor } from './RegexNovelChunkProcessor'
import { StoryIndexStore } from './StoryIndexStore'
import { ConversationStore } from './ConversationStore'
import { RagStore } from './RagStore'
import { NovelEvidenceIndexer } from './NovelEvidenceIndexer'

/** 页面共享的 TXT 导入协调器，负责选文件、复制私有目录和后台索引。 */
export class NovelImportCoordinator {
  private static instance: NovelImportCoordinator | undefined
  private readonly context: Context
  private importStore: NovelImportStore | undefined
  private indexStore: StoryIndexStore | undefined
  private conversationStore: ConversationStore | undefined
  private runningTaskId: string = ''
  private readonly evidenceJobs: Map<string, Promise<void>> = new Map()

  private constructor(context: Context) {
    this.context = context
  }

  static getInstance(context: Context): NovelImportCoordinator {
    if (NovelImportCoordinator.instance === undefined) {
      NovelImportCoordinator.instance = new NovelImportCoordinator(context)
    }
    return NovelImportCoordinator.instance
  }

  async init(): Promise<void> {
    await this.getImportStore()
    await this.getConversationStore()
  }

  async listTasks(includeHidden: boolean = false): Promise<NovelImportTask[]> {
    return await (await this.getImportStore()).listTasks(includeHidden)
  }

  async assertIdle(storyId: string): Promise<void> {
    const running = this.runningTaskId ? await (await this.getImportStore()).getTask(this.runningTaskId) : undefined
    if (this.evidenceJobs.has(storyId) || running?.storyId === storyId) {
      throw new Error('原文正在写入，请稍后再删除故事')
    }
  }

  async ensureNovelEvidence(storyId: string): Promise<void> {
    const pending = this.evidenceJobs.get(storyId)
    if (pending !== undefined) { await pending; return }
    const job = this.rebuildMissingEvidence(storyId)
    this.evidenceJobs.set(storyId, job)
    try { await job } finally { this.evidenceJobs.delete(storyId) }
  }

  private async rebuildMissingEvidence(storyId: string): Promise<void> {
    const rag = new RagStore(this.context)
    try {
      const tasks = (await this.listTasks(true)).filter((task) => task.storyId === storyId && task.status === 'completed')
      for (const task of tasks) {
        if (await rag.hasCompleteNovelSource(storyId, task.id)) { continue }
        if (!await fileIo.access(task.sourceUri)) { throw new Error(`找不到「${task.fileName}」的原文副本，请重新导入 TXT`) }
        const index = await this.getIndexStore()
        const evidence = new NovelEvidenceIndexer(index, new RagStore(this.context))
        // 只补原文/候选证据，避免改写用户已经修订的旧实体描述。
        const processor = new EvidenceOnlyProcessor(evidence)
        await new NovelImportWorker(await this.getImportStore(), processor).rebuildEvidence(task)
      }
    } finally { await rag.close() }
  }

  async importText(addToLibrary: boolean = true): Promise<NovelImportTask | undefined> {
    let privateUri = ''
    let storyId = ''
    try {
      const documentPicker = new picker.DocumentViewPicker(this.context)
      const options = new picker.DocumentSelectOptions()
      options.fileSuffixFilters = ['文本文件|.txt']
      const uris = await documentPicker.select(options)
      if (uris.length === 0) {
        return undefined
      }
      const sourceUri = uris[0]
      const fileName = this.fileNameFromUri(sourceUri)
      privateUri = await new NovelFileStore(this.context).copyToPrivateStorage(sourceUri, fileName)
      const store = await this.getConversationStore()
      if (addToLibrary) {
        storyId = await store.createStory(fileName)
      } else {
        const conversation = await store.createConversation(fileName)
        storyId = conversation.storyId
      }
      const task = await (await this.getImportStore()).createTask(storyId, fileName, privateUri)
      this.resumePending().catch((error: Error) => console.error(error.message))
      return task
    } catch (error) {
      if (privateUri.length > 0) {
        try {
          await fileIo.unlink(privateUri)
        } catch (_) {
        }
      }
      if (storyId.length > 0) {
        try {
          await (await this.getConversationStore()).softDeleteStory(storyId)
        } catch (_) {
        }
      }
      throw new Error(error instanceof Error ? error.message : String(error))
    }
  }

  async pause(taskId: string): Promise<void> {
    await (await this.getImportStore()).pauseTask(taskId)
  }

  async resume(taskId: string): Promise<void> {
    await (await this.getImportStore()).resumeTask(taskId)
    await this.resumePending()
  }

  async cancel(taskId: string): Promise<void> {
    await (await this.getImportStore()).cancelTask(taskId)
  }

  async deleteTask(taskId: string): Promise<void> {
    await (await this.getImportStore()).deleteTask(taskId)
  }

  async restoreHistory(storyId: string): Promise<void> {
    await (await this.getImportStore()).restoreHistory(storyId)
  }

  async resumePending(): Promise<void> {
    if (this.runningTaskId.length > 0) {
      return
    }
    const tasks = await this.listTasks()
    for (let index = 0; index < tasks.length; index++) {
      if (tasks[index].status === 'queued' || tasks[index].status === 'processing') {
        this.start(tasks[index].id)
        return
      }
    }
  }

  private start(taskId: string): void {
    if (this.runningTaskId.length > 0) {
      return
    }
    this.runningTaskId = taskId
    this.run(taskId)
  }

  private async run(taskId: string): Promise<void> {
    try {
      const index = await this.getIndexStore()
      const processor = new RegexNovelChunkProcessor(index, new NovelEvidenceIndexer(index, new RagStore(this.context)))
      const worker = new NovelImportWorker(await this.getImportStore(), processor)
      await worker.run(taskId)
    } catch (error) {
      console.error(`小说导入失败：${String(error)}`)
    } finally {
      this.runningTaskId = ''
      try {
        await this.resumePending()
      } catch (error) {
        console.error(`导入队列恢复失败：${String(error)}`)
      }
    }
  }

  private async getImportStore(): Promise<NovelImportStore> {
    if (this.importStore === undefined) {
      this.importStore = new NovelImportStore(this.context)
      await this.importStore.init()
    }
    return this.importStore
  }

  private async getIndexStore(): Promise<StoryIndexStore> {
    if (this.indexStore === undefined) {
      this.indexStore = new StoryIndexStore(this.context)
      await this.indexStore.init()
    }
    return this.indexStore
  }

  private async getConversationStore(): Promise<ConversationStore> {
    if (this.conversationStore === undefined) {
      this.conversationStore = new ConversationStore(this.context)
      await this.conversationStore.init()
    }
    return this.conversationStore
  }

  private fileNameFromUri(uri: string): string {
    const slash = uri.lastIndexOf('/')
    const rawName = slash >= 0 ? uri.substring(slash + 1) : uri
    try {
      return decodeURIComponent(rawName) || '导入小说.txt'
    } catch (_) {
      return rawName || '导入小说.txt'
    }
  }
}

class EvidenceOnlyProcessor implements NovelChunkProcessor {
  private readonly evidence: NovelEvidenceIndexer
  constructor(evidence: NovelEvidenceIndexer) { this.evidence = evidence }
  async processChunk(task: NovelImportTask, index: number, text: string, offset: number = 0): Promise<void> {
    await this.evidence.indexBlock(task.storyId, task.id, index, text, offset, true)
  }
  async dispose(): Promise<void> { await this.evidence.dispose() }
  async completeSource(task: NovelImportTask): Promise<void> { await this.evidence.completeSource(task.storyId, task.id) }
}
