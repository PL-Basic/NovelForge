import { ChatMessage } from './ChatMessage'

/** 协作进度属于一条精确版本的用户发言，不是整个会话的累计限额。 */
export class ConversationAiControl {
  conversationId: string
  maxRounds: number
  maxRepliesPerRound: number
  manualContinue: boolean
  currentRound: number
  stopped: boolean
  runId: string = ''
  nextReply: number = 0
  inputMessageId: number = 0
  inputTimestamp: number = 0

  constructor(conversationId: string, maxRounds: number = 6, maxRepliesPerRound: number = 1, manualContinue: boolean = true, currentRound: number = 0, stopped: boolean = false) {
    this.conversationId = conversationId
    this.maxRounds = maxRounds
    this.maxRepliesPerRound = maxRepliesPerRound
    this.manualContinue = manualContinue
    this.currentRound = currentRound
    this.stopped = stopped
  }

  begin(input: ChatMessage): void {
    if (input.role !== 'user' || input.isError || input.id <= 0) { throw new Error('协作必须绑定已保存的用户消息') }
    this.runId = `${Date.now()}-${Math.floor(Math.random() * 1000000000)}`
    this.currentRound = 0; this.nextReply = 0; this.stopped = false
    this.inputMessageId = input.id; this.inputTimestamp = input.timestamp
  }

  canContinue(history: ChatMessage[], enabledCount: number = 3): boolean {
    if (!this.runId || this.inputMessageId <= 0 || this.currentRound >= this.maxRounds) { return false }
    const users = history.filter((m: ChatMessage): boolean => m.role === 'user' && !m.isError)
    const latest = users[users.length - 1]
    const committed = history.filter((m: ChatMessage): boolean => m.role === 'assistant' && !m.isError && m.collaborationId === this.runId).length
    const expected = this.currentRound * Math.min(this.maxRepliesPerRound, enabledCount) + this.nextReply
    return latest !== undefined && latest.id === this.inputMessageId && latest.timestamp === this.inputTimestamp && committed === expected
  }
}
