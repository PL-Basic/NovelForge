export type StoryObjectType = 'character' | 'location' | 'event' | 'animal' | 'ecology' | 'item' | 'organization' | 'ability' | 'other'

export class StoryObjectEvidence {
  id: number = 0
  sourceId: string = ''
  start: number = 0
  end: number = 0
  quote: string = ''
  matchesSource: boolean = false
}

/** 统一故事对象。对象是否相同由调用方确认，保存接口不会按名称自动合并。 */
export class StoryObject {
  id: number
  storyId: string
  objectType: StoryObjectType
  canonicalName: string
  aliases: string
  summary: string
  status: string
  createdAt: number
  updatedAt: number
  isConfirmed: boolean

  constructor(id: number, storyId: string, objectType: StoryObjectType, canonicalName: string,
    aliases: string, summary: string, status: string, createdAt: number, updatedAt: number,
    isConfirmed: boolean) {
    this.id = id
    this.storyId = storyId
    this.objectType = objectType
    this.canonicalName = canonicalName
    this.aliases = aliases
    this.summary = summary
    this.status = status
    this.createdAt = createdAt
    this.updatedAt = updatedAt
    this.isConfirmed = isConfirmed
  }
}
