export type StoryEntityType = 'character' | 'location' | 'event'

/** 故事索引库中可由用户直接维护的一条实体记录。 */
export class StoryEntity {
  id: number
  storyId: string
  type: StoryEntityType
  name: string
  description: string
  updatedAt: number

  constructor(id: number, storyId: string, type: StoryEntityType, name: string, description: string, updatedAt: number) {
    this.id = id
    this.storyId = storyId
    this.type = type
    this.name = name
    this.description = description
    this.updatedAt = updatedAt
  }
}
