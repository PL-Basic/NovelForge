import { fileIo } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { NovelImportTask } from '../model/NovelImportTask'
import { NovelImportStore } from './NovelImportStore'

/** 每个分块处理一次，处理器可以替换为端侧模型或正则回退实现。 */
export interface NovelChunkProcessor {
  processChunk(task: NovelImportTask, chunkIndex: number, text: string, startOffset?: number): Promise<void>
  /** 任务结束、暂停或取消后释放端侧模型资源。 */
  dispose(): Promise<void>
  completeSource?(task: NovelImportTask): Promise<void>
  /** 新版证据恢复旧检查点；不重新执行旧的已确认实体提取。 */
  restoreEvidenceChunk?(task: NovelImportTask, chunkIndex: number, text: string, startOffset: number): Promise<void>
}

/** 仅用于验证分块、检查点和任务状态，不产生故事实体。 */
export class EmptyNovelChunkProcessor implements NovelChunkProcessor {
  async processChunk(_task: NovelImportTask, _chunkIndex: number, _text: string): Promise<void> {
  }

  async dispose(): Promise<void> {
  }
}

/** 协作式导入 worker：每处理完一个分块就保存检查点。 */
export class NovelImportWorker {
  private readonly store: NovelImportStore
  private readonly processor: NovelChunkProcessor
  private readonly chunkSizeBytes: number = 64 * 1024
  private readonly overlapCharacters: number = 256
  private readonly onProgress: ((taskId: string) => Promise<void>) | undefined

  constructor(store: NovelImportStore, processor: NovelChunkProcessor, onProgress?: (taskId: string) => Promise<void>) {
    this.store = store
    this.processor = processor
    this.onProgress = onProgress
  }

  async run(taskId: string): Promise<void> {
    const task = await this.store.getTask(taskId)
    if (task === undefined) {
      throw new Error('导入任务不存在')
    }
    if (task.status === 'cancelled' || task.status === 'completed') {
      return
    }

    try {
      const fileStat = await fileIo.stat(task.sourceUri)
      const totalChunks = Math.max(1, Math.ceil(fileStat.size / this.chunkSizeBytes))
      const startChunk = Math.min(totalChunks, Math.max(0, task.currentChunk))
      const fileDescriptor = await fileIo.open(task.sourceUri, 0)
      try {
        await this.store.updateProgress(taskId, totalChunks, startChunk, startChunk)
        await this.notifyProgress(taskId)

        let overlap = ''
        let decodedOffset = 0
        // 恢复时累计已经解码的 UTF-16 长度，不能把字节偏移冒充字符偏移。
        for (let previous = 0; previous < startChunk; previous++) {
          const current = await this.store.getTask(taskId)
          if (current === undefined || current.status === 'cancelled' || current.status === 'paused') { return }
          const previousText = await this.readUtf8Chunk(fileDescriptor, previous, fileStat.size)
          await this.processor.restoreEvidenceChunk?.(task, previous, overlap + previousText, decodedOffset - overlap.length)
          decodedOffset += previousText.length
          overlap = (overlap + previousText).slice(-this.overlapCharacters)
          await this.yieldToUi(0)
        }
        for (let chunkIndex = startChunk; chunkIndex < totalChunks; chunkIndex++) {
          const current = await this.store.getTask(taskId)
          if (current === undefined || current.status === 'cancelled') {
            return
          }
          if (current.status === 'paused') {
            return
          }

          const chunkText = await this.readUtf8Chunk(fileDescriptor, chunkIndex, fileStat.size)
          // 重叠覆盖跨块文字；候选按来源出现位置去重，不按名字确认身份。
          const text = overlap + chunkText
          await this.processor.processChunk(task, chunkIndex, text, decodedOffset - overlap.length)
          decodedOffset += chunkText.length
          overlap = text.length > this.overlapCharacters
            ? text.substring(text.length - this.overlapCharacters)
            : text
          await this.store.updateProgress(taskId, totalChunks, chunkIndex + 1, chunkIndex + 1)
          await this.notifyProgress(taskId)
          // 新任务首块保留更长的渲染窗口，方便用户立即暂停/取消；
          // 从检查点恢复时不再额外停留，避免页面长时间停在上一个百分比。
          const firstChunkOfNewTask: boolean = startChunk === 0 && chunkIndex === startChunk
          await this.yieldToUi(firstChunkOfNewTask ? 1000 : 250)
        }
        await this.processor.completeSource?.(task)
        await this.store.completeTask(taskId)
        await this.notifyProgress(taskId)
      } finally {
        await fileIo.close(fileDescriptor.fd)
      }
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      await this.store.failTask(taskId, message)
      await this.notifyProgress(taskId)
      throw new Error(message)
    } finally {
      // 处理器可能持有 MindSpore Lite 模型；暂停、取消和异常路径也必须释放。
      try {
        await this.processor.dispose()
      } catch (disposeError) {
        console.error(`导入处理器资源释放失败：${String(disposeError)}`)
      }
    }
  }

  /** 为旧的已完成导入补建证据，不更改既有任务进度或旧会话。 */
  async rebuildEvidence(task: NovelImportTask): Promise<void> {
    const stat = await fileIo.stat(task.sourceUri)
    const file = await fileIo.open(task.sourceUri, 0)
    let offset = 0
    let overlap = ''
    try {
      for (let index = 0; index < Math.max(1, Math.ceil(stat.size / this.chunkSizeBytes)); index++) {
        const text = await this.readUtf8Chunk(file, index, stat.size)
        await this.processor.processChunk(task, index, overlap + text, offset - overlap.length)
        offset += text.length
        overlap = (overlap + text).slice(-this.overlapCharacters)
        await this.yieldToUi(0)
      }
      await this.processor.completeSource?.(task)
    } finally {
      await fileIo.close(file.fd)
      await this.processor.dispose()
    }
  }

  private async notifyProgress(taskId: string): Promise<void> {
    if (this.onProgress !== undefined) {
      await this.onProgress(taskId)
    }
  }

  private async yieldToUi(delayMs: number): Promise<void> {
    await new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, delayMs)
    })
  }

  /**
   * 按字节分块读取 UTF-8，并在边界处保留最多 3 个字节。
   * UTF-8 单个字符最多 4 个字节，因此前后重叠可以避免中文被截断。
   */
  private async readUtf8Chunk(fileDescriptor: fileIo.File, chunkIndex: number, fileSize: number): Promise<string> {
    const nominalStart = chunkIndex * this.chunkSizeBytes
    const nominalEnd = Math.min(fileSize, nominalStart + this.chunkSizeBytes)
    const remaining = Math.max(0, fileSize - nominalStart)
    const readLength = Math.min(this.chunkSizeBytes + 3, remaining)
    if (readLength <= 0) {
      return ''
    }

    const buffer = new ArrayBuffer(readLength)
    fileIo.lseek(fileDescriptor.fd, nominalStart, 0)
    const bytesRead = await fileIo.read(fileDescriptor.fd, buffer)
    const bytes = new Uint8Array(buffer, 0, bytesRead)
    let startOffset = 0
    while (startOffset < bytes.length && this.isUtf8Continuation(bytes[startOffset])) {
      startOffset++
    }
    let endOffset = Math.min(Math.max(0, nominalEnd - nominalStart), bytes.length)
    while (endOffset < bytes.length && this.isUtf8Continuation(bytes[endOffset])) {
      endOffset++
    }
    if (endOffset < startOffset) {
      return ''
    }
    const decoder = new util.TextDecoder('utf-8', { fatal: false, ignoreBOM: false })
    return decoder.decodeToString(bytes.slice(startOffset, endOffset))
  }

  private isUtf8Continuation(value: number): boolean {
    return value >= 0x80 && value <= 0xBF
  }
}
