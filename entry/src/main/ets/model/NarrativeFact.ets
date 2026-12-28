/** 剧情时间是故事内由调用方明确给出的整数坐标；null 表示未知。 */
export type NarrativeFactKind = 'canon' | 'override' | 'branch' | 'belief'

export class NarrativeBranchToken {
  conversationId: string = ''
  storyId: string = ''
  branchId: string = ''
  version: number = 0
  headMessageId: number = 0
  storyTime: number | null = null
  // 请求编译时启用；普通事实写入 token 保留兼容语义。
  evidenceVersion: number | null = null
}

export class MessageDependency {
  messageId: number = 0
  revision: number = 0
  constructor(messageId: number, revision: number) {
    this.messageId = messageId
    this.revision = revision
  }
}

/** 每条仅表达一个主语-谓语-值；对象身份使用 ID，名字不作为身份键。 */
export class NarrativeFactDraft {
  requestKey: string = ''
  storyId: string = ''
  subjectId: number = 0
  predicate: string = ''
  value: string = ''
  objectId: number | null = null
  kind: NarrativeFactKind = 'branch'
  canonScope: 'setting'|'plot' = 'plot'
  knowerId: number | null = null
  // 两者皆 null：时间未知；明确起点后，null 终点表示尚未结束。
  validFrom: number | null = null
  validTo: number | null = null
  confirmed: boolean = false
  chunkId: number | null = null
  evidenceMessageId: number | null = null
  evidenceStart: number = 0
  evidenceEnd: number = 0
  quote: string = ''
  dependencies: MessageDependency[] = []
}

export class NarrativeFact extends NarrativeFactDraft {
  id: number = 0
  branchId: string = ''
  createdVersion: number = 0
  status: string = 'active'
  inheritedAtNode: number = 0
  originalValidTo: number | null = null
}
