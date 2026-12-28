/** 人物在故事时间线中的一个可确认状态版本。validTo 为 0 表示当前仍然有效。 */
export class CharacterState {
  id: number
  storyId: string
  characterId: number
  alias: string
  stateName: string
  description: string
  validFrom: number
  validTo: number
  sourceSequence: number
  isConfirmed: boolean
  createdAt: number
  updatedAt: number

  constructor(id: number, storyId: string, characterId: number, alias: string, stateName: string, description: string, validFrom: number, validTo: number, sourceSequence: number, isConfirmed: boolean, createdAt: number, updatedAt: number) {
    this.id = id
    this.storyId = storyId
    this.characterId = characterId
    this.alias = alias
    this.stateName = stateName
    this.description = description
    this.validFrom = validFrom
    this.validTo = validTo
    this.sourceSequence = sourceSequence
    this.isConfirmed = isConfirmed
    this.createdAt = createdAt
    this.updatedAt = updatedAt
  }
}
