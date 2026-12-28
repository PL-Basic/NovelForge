import { NarrativeBranchToken } from './NarrativeFact'

/** A durable save marker for one conversation's independent play line. */
export class NarrativePlayCheckpoint {
  id: number = 0
  conversationId: string = ''
  branchId: string = ''
  branchVersion: number = 0
  headMessageId: number = 0
  inputMessageId: number | null = null
  inputRevision: number | null = null
  replyMessageId: number = 0
  replyRevision: number = 1
  storyTime: number | null = null
  sceneId: number | null = null
  stateJson: string = ''
  createdAt: number = 0
  status: 'active' | 'retracted' = 'active'

  static fromToken(token: NarrativeBranchToken): NarrativePlayCheckpoint {
    const checkpoint = new NarrativePlayCheckpoint()
    checkpoint.conversationId = token.conversationId
    checkpoint.branchId = token.branchId
    checkpoint.branchVersion = token.version
    checkpoint.headMessageId = token.headMessageId
    checkpoint.storyTime = token.storyTime
    return checkpoint
  }
}
