import { NarrativeBranchToken, MessageDependency } from './NarrativeFact'
import { ChatMessage } from './ChatMessage'
import { AutoMemoryCurrentState } from './AutomaticNarrativeMemory'
import { AiDataReference } from './AiCallRecord'

export class SceneActor {
  objectId: number = 0
  slotIndex: number = -1
  constructor(objectId: number, slotIndex: number = -1) { this.objectId = objectId; this.slotIndex = slotIndex }
}

export class NarrativeSceneDraft {
  requestKey: string = ''
  storyTime: number | null = null
  locationId: number | null = null
  userId: number | null = null
  focusId: number | null = null
  pendingAction: string = ''
  actors: SceneActor[] = []
  source: MessageDependency | null = null
}

export class NarrativeScene extends NarrativeSceneDraft {
  id: number = 0
  version: number = 0
}

export class KnowledgeDraft {
  requestKey: string = ''
  factId: number = 0
  knowerId: number = 0
  acquiredAt: number | null = null
  mode: 'witnessed' | 'told' | 'inferred' = 'told'
  source: MessageDependency = new MessageDependency(0, 0)
  evidenceStart: number = 0
  evidenceEnd: number = 0
  quote: string = ''
}

export class KnowledgeRecord extends KnowledgeDraft {
  id: number = 0
}

/** 角色何时获知这条消息；不是消息描述事件的发生时刻。null 不推断为现在。 */
export class NarrativeHistoryStamp {
  messageId: number = 0
  acquiredAt: number | null = null
  // 只有版本匹配的已保存回复才有生成场景；它仍不是文中事件的发生时间。
  generatedSceneId: number | null = null
  generatedStoryTime: number | null = null
  generatedActorId: number | null = null
  constructor(messageId: number, acquiredAt: number | null) { this.messageId = messageId; this.acquiredAt = acquiredAt }
}

export class NarrativeFrameFact {
  factId: number = 0
  subjectId: number = 0
  predicate: string = ''
  value: string = ''
  objectId: number | null = null
  layer: string = ''
  validFrom: number | null = null
  validTo: number | null = null
  access: 'truth' | 'witnessed' | 'told' | 'inferred' | 'belief' = 'truth'
}

/** 数据库同一编译事务的当前状态投影；不把历史正文、信念或获知日期当当前事实。 */
export class NarrativeStateFrame {
  version: string = 'state-frame-v1'
  conversationId: string = ''
  branchVersion: number = 0
  sceneId: number = 0
  storyTime: number | null = null
  actorId: number | null = null
  userId: number | null = null
  locationName: string = ''
  participants: NarrativeParticipantBinding[] = []
  inputEvidence: NarrativeInputEvidence | null = null
  facts: NarrativeFrameFact[] = []
  truncated: boolean = false
}

/** 当前已确认的在场身份；只取规范名，不把别名/摘要当身份键。 */
export class NarrativeParticipantBinding {
  objectId: number = 0
  canonicalName: string = ''
  constructor(objectId: number, canonicalName: string) { this.objectId = objectId; this.canonicalName = canonicalName }
}

/** 编译事务读取的本轮用户原文，不能用生成正文或外部query冒充授权。 */
export class NarrativeInputEvidence {
  messageId: number = 0
  revision: number = 0
  text: string = ''
  constructor(messageId: number = 0, revision: number = 0, text: string = '') {
    this.messageId = messageId; this.revision = revision; this.text = text
  }
}

/** 首次作为本轮输入编译时的身份绑定；获知时间不等于发言/事件发生时间。旧数据未知不回填。 */
export class NarrativeUserHistoryEvidence {
  messageId: number = 0
  revision: number | null = null
  text: string = ''
  userId: number | null = null
  acquiredAt: number | null = null
  sourceRunId: number | null = null
  sourceBranchVersion: number | null = null
}

/** 知情资料可以驱动表演，但不等于正文可读取每个在场人物的内心。 */
export class NarrativeNarrationScope {
  sceneId: number = 0
  actorId: number | null = null
  userId: number | null = null
  internalActorIds: number[] = []
}

export class NarrativeContextPacket {
  references:AiDataReference[]=[]
  token: NarrativeBranchToken = new NarrativeBranchToken()
  sceneId: number = 0
  actorId: number | null = null
  userId: number | null = null
  participants: NarrativeParticipantBinding[] = []
  locationName: string = ''
  inputEvidence: NarrativeInputEvidence | null = null
  narrationScope: NarrativeNarrationScope | null = null
  context: string = ''
  factIds: number[] = []
  beliefIds: number[] = []
  grantIds: number[] = []
  objectIds: number[] = []
  messageIds: number[] = []
  messages: ChatMessage[] = []
  historyStamps: NarrativeHistoryStamp[] = []
  userHistory: NarrativeUserHistoryEvidence[] = []
  currentState: NarrativeStateFrame | null = null
  automaticTrace: string = ''
  automaticStates: AutoMemoryCurrentState[] = []
}
