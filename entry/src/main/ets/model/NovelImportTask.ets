export type NovelImportStatus = 'queued' | 'processing' | 'paused' | 'cancelled' | 'completed' | 'failed'

/** 导入任务允许的人工状态转换；completed 是不可逆终态。 */
export function canTransitionImportStatus(from: NovelImportStatus, to: NovelImportStatus): boolean {
  if (from === to) {
    return true
  }
  if (to === 'paused') {
    return from === 'queued' || from === 'processing'
  }
  if (to === 'cancelled') {
    return from === 'queued' || from === 'processing' || from === 'paused'
  }
  if (to === 'queued') {
    return from === 'paused' || from === 'cancelled' || from === 'failed'
  }
  return false
}

export class NovelImportTask {
  id: string
  storyId: string
  fileName: string
  sourceUri: string
  status: NovelImportStatus
  totalChunks: number
  processedChunks: number
  currentChunk: number
  errorMessage: string
  createdAt: number
  updatedAt: number

  constructor(
    id: string,
    storyId: string,
    fileName: string,
    sourceUri: string,
    status: NovelImportStatus,
    totalChunks: number,
    processedChunks: number,
    currentChunk: number,
    errorMessage: string,
    createdAt: number,
    updatedAt: number
  ) {
    this.id = id
    this.storyId = storyId
    this.fileName = fileName
    this.sourceUri = sourceUri
    this.status = status
    this.totalChunks = totalChunks
    this.processedChunks = processedChunks
    this.currentChunk = currentChunk
    this.errorMessage = errorMessage
    this.createdAt = createdAt
    this.updatedAt = updatedAt
  }

  get progress(): number {
    if (this.totalChunks <= 0) {
      return 0
    }
    return Math.min(1, this.processedChunks / this.totalChunks)
  }
}
