export type StoryMemoryType = 'character' | 'location' | 'event'

/** 供上下文拼装使用的轻量故事记忆。 */
export class StoryMemory {
  entityType: StoryMemoryType
  name: string
  summary: string
  score: number
  updatedAt: number
  sourceSequence: number
  validFrom: number
  validTo: number
  sourceLabel: string

  constructor(entityType: StoryMemoryType, name: string, summary: string, score: number, updatedAt: number, sourceSequence: number = 0, validFrom: number = 0, validTo: number = 0, sourceLabel: string = '') {
    this.entityType = entityType
    this.name = name
    this.summary = summary
    this.score = score
    this.updatedAt = updatedAt
    this.sourceSequence = sourceSequence
    this.validFrom = validFrom
    this.validTo = validTo
    this.sourceLabel = sourceLabel
  }
}
