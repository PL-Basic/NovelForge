/** 可跨多个世界观复用的人物资料。世界内的状态仍由 story characters/character_states 管理。 */
export class GlobalCharacter {
  id: number
  name: string
  aliases: string
  description: string
  personality: string
  background: string
  avatarUri: string
  createdAt: number
  updatedAt: number
  sourceJson: string

  constructor(id: number, name: string, aliases: string = '', description: string = '', personality: string = '',
    background: string = '', avatarUri: string = '', createdAt: number = 0, updatedAt: number = 0, sourceJson: string = '') {
    this.id = id
    this.name = name
    this.aliases = aliases
    this.description = description
    this.personality = personality
    this.background = background
    this.avatarUri = avatarUri
    this.createdAt = createdAt
    this.updatedAt = updatedAt
    this.sourceJson = sourceJson
  }
}
