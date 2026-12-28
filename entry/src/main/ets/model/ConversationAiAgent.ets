export const AI_BUBBLE_COLORS: string[] = ['#2F6BEE', '#2D8A73', '#8A5A9C', '#B87838', '#C04444']

export class ConversationAiAgent {
  id: number
  conversationId: string
  slotIndex: number
  model: string
  roleName: string
  avatarUri: string
  bubbleColor: string
  enabled: boolean

  constructor(id: number, conversationId: string, slotIndex: number, model: string = '', roleName: string = '', avatarUri: string = '', bubbleColor: string = AI_BUBBLE_COLORS[0], enabled: boolean = true) {
    this.id = id
    this.conversationId = conversationId
    this.slotIndex = slotIndex
    this.model = model
    this.roleName = roleName
    this.avatarUri = avatarUri
    this.bubbleColor = bubbleColor
    this.enabled = enabled
  }
}
