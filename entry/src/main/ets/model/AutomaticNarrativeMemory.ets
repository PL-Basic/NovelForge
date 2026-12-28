export type NarrativeTurnMode = 'advance' | 'recall' | 'forecast' | 'question' | 'correction' | 'uncertain'
export class AutoMemoryMessage {
  id: number = 0
  revision: number = 0
  role: string = ''
  text: string = ''
  // UTF-16 range in the original message. Omitted fields mean the entire message.
  sourceStart?: number
  sourceLength?: number
}

/** Keep sentence boundaries when possible; never drop characters or split a surrogate pair. */
export function autoMemorySlice(message: AutoMemoryMessage, start: number, maximum: number = 24000): AutoMemoryMessage {
  const part = new AutoMemoryMessage()
  part.id = message.id; part.revision = message.revision; part.role = message.role
  const size = Math.max(256, Math.floor(maximum))
  let end = Math.min(message.text.length, start + size)
  if (end < message.text.length) {
    const halfway = start + Math.floor(size / 2)
    const window = message.text.substring(halfway, end)
    const boundary = Math.max(window.lastIndexOf('\n'), window.lastIndexOf('。'), window.lastIndexOf('！'), window.lastIndexOf('？'))
    if (boundary >= 0) { end = halfway + boundary + 1 }
    const code = message.text.charCodeAt(end - 1)
    if (code >= 0xD800 && code <= 0xDBFF) { end-- }
  }
  part.text = message.text.substring(start, end)
  part.sourceStart = start; part.sourceLength = message.text.length
  return part
}
export class AutoMemoryEntity {
  id: number = 0
  name: string = ''
}
export class AutoMemoryChange {
  subjectId: number = 0
  attribute: string = ''
  value: string = ''
  quote: string = ''
  start: number = -1
  end: number = 0
  mode: 'current' | 'past' | 'future' | 'uncertain' = 'uncertain'
  // 非零表示主观认知，不能混入客观世界状态。
  knowerId: number = 0
  readOriginal: boolean = false
  relatedIds?: number[]
  relatedLabels?: string[]
  effectiveNodeId?: number
  targetId?: number
  facet?: string
  basis?: 'explicit' | 'inferred' | 'belief'
}
export class AutoMemoryIssue {
  messageId: number = 0
  ordinal: number = 0
  raw: string = ''
  reason: string = ''
}
export class AutoMemoryTime {
  nodeId: number = 0
  relation: 'at' | 'after' | 'before' | 'unplaced' = 'after'
  // Human-readable event name. Evidence is kept separately in timeQuote/change.quote.
  label: string = ''
}
export class AutoMemoryTurn {
  messageId: number = 0
  mode: NarrativeTurnMode = 'uncertain'
  timeQuote: string = ''
  anchorPassageId: number = 0
  changes: AutoMemoryChange[] = []
  time?: AutoMemoryTime
}
export class AutoMemoryPlan {
  version: string = 'auto-memory-v1'
  turns: AutoMemoryTurn[] = []
  issues?: AutoMemoryIssue[]
}
export class AutoMemoryFrame {
  recallQuery:string|undefined=undefined
  currentMessageId:number=0
  current: string = ''
  advance: string = ''
  trace: string = ''
  states: AutoMemoryCurrentState[] = []
  pendingCount: number = 0
  pendingChangeCount: number = 0
  pendingSourceCount: number = 0
  relatedMessageIds: number[] = []
  requestedEventMessageIds: number[] = []
  organizedMessageIds: number[] = []
  timeDirectory: string = '[]'
  timeNodeId: number = 0
}
export class AutoMemoryPreparation {
  deferred: boolean = false
  warning: string = ''
  attempts: number = 0
}
export class AutoMemoryCurrentState {
  subjectId: number = 0
  attribute: string = ''
  value: string = ''
  knowerId: number = 0
  messageId: number = 0
  revision: number = 0
  basis: string = 'explicit'
}

/** JSON的偏移、身份和值由工具核对；语义分类仍为机器提取，不能冒充人工确认。 */
export function parseAutoMemory(raw: string, messages: AutoMemoryMessage[], entities: AutoMemoryEntity[], passageIds: number[], timeNodeIds: number[] = []): AutoMemoryPlan {
  const plan = JSON.parse(raw) as AutoMemoryPlan
  if (plan === null || plan.version !== 'auto-memory-v1' || !Array.isArray(plan.turns) || plan.turns.length !== messages.length) {
    throw new Error('自动记忆提取协议或消息覆盖不完整')
  }
  const modes: string[] = ['advance', 'recall', 'forecast', 'question', 'correction', 'uncertain']
  for (let index = 0; index < messages.length; index++) {
    const turn = plan.turns[index]; const message = messages[index]
    if (turn === null || turn.messageId !== message.id || modes.indexOf(turn.mode) < 0 ||
      typeof turn.timeQuote !== 'string' || (turn.timeQuote && !message.text.includes(turn.timeQuote)) ||
      !Number.isSafeInteger(turn.anchorPassageId) || turn.anchorPassageId < 0 ||
      (turn.anchorPassageId > 0 && (turn.mode !== 'advance' || passageIds.indexOf(turn.anchorPassageId) < 0)) ||
      !Array.isArray(turn.changes)) { throw new Error('自动时间线候选无效或越界') }
    if (turn.mode === 'correction' && message.role !== 'user') { throw new Error('AI补写不能擅自更正用户设定') }
    if(turn.time!==undefined){
      const time=turn.time
      if(time===null||!Number.isSafeInteger(time.nodeId)||time.nodeId<0||
        (time.nodeId>0&&timeNodeIds.indexOf(time.nodeId)<0)||!['at','after','before','unplaced'].includes(time.relation)||
        (['at','before'].includes(time.relation)&&time.nodeId===0)||typeof time.label!=='string'){
        throw new Error('事件时间节点无效')}
    }
    const keys = new Set<string>()
    for (const change of turn.changes) {
      if (change === null || !Number.isSafeInteger(change.subjectId) || !entities.some((e: AutoMemoryEntity) => e.id === change.subjectId) ||
        typeof change.attribute !== 'string' || !change.attribute.trim() || change.attribute !== change.attribute.trim() ||
        typeof change.value !== 'string' || !change.value.trim() ||
        typeof change.quote !== 'string' || !change.quote || message.text.indexOf(change.quote) < 0 ||
        (change.readOriginal && !change.quote.includes(change.value)) || ['current', 'past', 'future', 'uncertain'].indexOf(change.mode) < 0 ||
        !Number.isSafeInteger(change.knowerId) || change.knowerId < 0 ||
        (change.knowerId > 0 && !entities.some((e: AutoMemoryEntity) => e.id === change.knowerId)) || typeof change.readOriginal !== 'boolean') {
        throw new Error('自动状态候选的身份、值或精确出处无效')
      }
      if(change.basis!==undefined&&!['explicit','inferred','belief'].includes(change.basis)){throw new Error('属性依据类型无效')}
      if(change.targetId!==undefined&&(!Number.isSafeInteger(change.targetId)||!entities.some((e:AutoMemoryEntity)=>e.id===change.targetId))){throw new Error('关联对象身份无效')}
      if(change.facet!==undefined&&(typeof change.facet!=='string'||!change.facet.trim())){throw new Error('属性维度无效')}
      if(change.relatedIds!==undefined&&(!Array.isArray(change.relatedIds)||change.relatedIds.some((id:number)=>!Number.isSafeInteger(id)||!entities.some((e:AutoMemoryEntity)=>e.id===id)))){throw new Error('关联对象身份无效')}
      if(change.relatedLabels!==undefined&&(!Array.isArray(change.relatedLabels)||change.relatedLabels.some((label:string)=>typeof label!=='string'||!label.trim()))){throw new Error('关联名称格式无效')}
      if(change.effectiveNodeId!==undefined&&(!Number.isSafeInteger(change.effectiveNodeId)||timeNodeIds.indexOf(change.effectiveNodeId)<0)){throw new Error('属性生效时间节点无效')}
      // Unique evidence positions are derived; repeated evidence needs a verified explicit position.
      const unique = message.text.indexOf(change.quote) === message.text.lastIndexOf(change.quote)
      if(!unique&&(!Number.isSafeInteger(change.start)||change.start<0||message.text.substring(change.start,change.start+change.quote.length)!==change.quote)){
        throw new Error('重复出处需要明确位置')
      }
      change.start = unique ? message.text.indexOf(change.quote) : change.start
      change.end = change.start + change.quote.length
      const root = change.attribute.split('/')[0]
      if (['能力', '持有物', '身体状态', '关系', '知情', '状态', '经历', '事件'].indexOf(root) >= 0 &&
          (change.attribute.indexOf('/') < 0 || !change.attribute.substring(change.attribute.indexOf('/') + 1).trim())) {
        throw new Error('属性必须使用稳定的受控类型及具体事项，不能把多项能力混为一项')
      }
      const valueStart = change.quote.indexOf(change.value)
      if (change.basis!=='inferred' && valueStart > 0 && /[不未没无非](?:会|能|曾|再)?$/.test(change.quote.substring(Math.max(0, valueStart - 2), valueStart))) {
        throw new Error('候选值丢失紧邻的否定范围')
      }
      if(change.basis==='belief'&&change.knowerId===0){throw new Error('人物认知需要明确知情主体')}
      if (change.readOriginal && ((change.basis!==undefined&&change.basis!=='explicit') || change.knowerId !== change.subjectId || change.mode !== 'current' ||
        ['advance', 'correction'].indexOf(turn.mode) < 0 || change.attribute !== '原作阅读')) {
        throw new Error('原作阅读权限不能从假设、传闻或他人知识推定')
      }
      if (change.readOriginal && change.subjectId === 0 && message.role !== 'user') { throw new Error('AI不能替玩家补造阅读经历并授予全书权限') }
      if (change.mode === 'current' && ['advance', 'correction'].indexOf(turn.mode) < 0) { throw new Error('回忆或讨论不能改写当前状态') }
      const key = JSON.stringify([change.subjectId, change.attribute, change.knowerId, change.mode,change.effectiveNodeId??0])
      if (keys.has(key)) { throw new Error('同一消息有未消解的状态冲突') }; keys.add(key)
    }
  }
  return plan
}
