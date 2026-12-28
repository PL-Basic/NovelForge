import { NarrativeContextPacket, NarrativeStateFrame, NarrativeNarrationScope, NarrativeUserHistoryEvidence } from './NarrativeScene'
import { AiFailureDiagnostic } from './AiRequestFailure'
import { NarrativeStateTools } from './NarrativeStateTools'
import { NarrativeNarrationTools } from './NarrativeNarrationTools'

export type NarrativeClaimCategory = 'state' | 'presence' | 'user_action' | 'user_history' | 'mental' | 'knowledge'
export type NarrativeClaimMode = 'current' | 'past' | 'conditional' | 'question' | 'uncertain'
export type NarrativeClaimTask = 'state' | 'agency'

/** 模型只提取待核对断言；模式、解释和主语绑定仍是候选，不是事实或通过结论。 */
export interface NarrativeClaimSelection {
  category: NarrativeClaimCategory
  subjectId: number | null
  spanId: number
  mode: NarrativeClaimMode
  predicate: string
  value: string
  factIds: number[]
  authorizationQuote: string
  reason: string
}
export interface NarrativeClaimCandidate extends NarrativeClaimSelection { quote: string }
export interface NarrativeClaimEnvelope {
  version: string
  candidates: NarrativeClaimSelection[]
  incomplete: boolean
}
export class NarrativeClaimSpan {
  id: number = 0
  start: number = 0
  end: number = 0
  text: string = ''
}
export class NarrativeClaimInput {
  version: string = 'claim-input-v3'
  draft: string = ''
  currentState: NarrativeStateFrame | null = null
  narrationScope: NarrativeNarrationScope | null = null
  task: NarrativeClaimTask = 'state'
  spans: NarrativeClaimSpan[] = []
  userHistory: NarrativeUserHistoryEvidence[] = []
}
export interface NarrativeClaimWireSpan { id: number; text: string }
export interface NarrativeClaimWireInput {
  version: string
  task: NarrativeClaimTask
  currentState: NarrativeStateFrame | null
  narrationScope: NarrativeNarrationScope | null
  spans: NarrativeClaimWireSpan[]
  userHistory: NarrativeUserHistoryEvidence[]
}
export class NarrativeGroundedClaim {
  candidate: NarrativeClaimCandidate
  start: number = 0
  end: number = 0
  sourceFactIds: number[] = []
  authorizationStart: number | null = null
  authorizationEnd: number | null = null
  doubts: string[] = []
  constructor(candidate: NarrativeClaimCandidate) { this.candidate = candidate }
}
export class NarrativeClaimExtraction {
  version: string = 'claim-candidates-v2'
  raw: string = ''
  finishReason: string = ''
  requestCount: number = 0
  claims: NarrativeGroundedClaim[] = []
  doubts: string[] = []
  // 此合同只核对格式/原文/ID/来源。无候选也不证明正文没有语义错误。
  status: 'candidates_only' | 'incomplete' = 'incomplete'
  passes: NarrativeClaimExtraction[] = []
  failure: AiFailureDiagnostic | null = null
}

const CATEGORIES: string[] = ['state', 'presence', 'user_action', 'user_history', 'mental', 'knowledge']
const MODES: string[] = ['current', 'past', 'conditional', 'question', 'uncertain']

export class NarrativeClaimTools {
  static input(packet: NarrativeContextPacket, draft: string): NarrativeClaimInput {
    if (draft.length === 0 || draft.length > 24000) {
      throw new Error('候选提取输入为空或超过预算，未截断正文伪装完整核验')
    }
    if (packet.currentState === null || packet.inputEvidence === null || packet.narrationScope === null) {
      throw new Error('候选提取缺少版本绑定的当前状态、用户原文或叙述范围')
    }
    const frame = packet.currentState
    NarrativeStateTools.validate(packet, frame)
    if (JSON.stringify(packet.narrationScope) !== JSON.stringify(NarrativeNarrationTools.scope(packet))) {
      throw new Error('候选提取的叙述范围与本轮人物绑定不一致')
    }
    const input = new NarrativeClaimInput(); input.draft = draft
    // 同步深拷贝，调用方修改packet不能影响正在进行的提取；不带普通assistant历史。
    input.currentState = JSON.parse(JSON.stringify(frame)) as NarrativeStateFrame
    input.narrationScope = JSON.parse(JSON.stringify(packet.narrationScope)) as NarrativeNarrationScope
    // 仅编译事务筛过可见性、当前消息版本的用户证据。旧包没有此字段时保持空，不能猜身份。
    const history = packet.userHistory ?? []
    if (!Array.isArray(history) || history.length > 12) { throw new Error('历史用户证据超过编译预算') }
    const ids: number[] = []
    for (const h of history) {
      const message = packet.messages.find((m) => m.id === h.messageId && m.role === 'user')
      if (!Number.isSafeInteger(h.messageId) || h.messageId <= 0 || ids.indexOf(h.messageId) >= 0 ||
        h.messageId === packet.inputEvidence.messageId || message === undefined || message.content !== h.text ||
        typeof h.text !== 'string' || h.text.length === 0 ||
        (h.revision !== null && (!Number.isSafeInteger(h.revision) || h.revision <= 0)) ||
        (h.userId !== null && (!Number.isSafeInteger(h.userId) || h.userId <= 0)) ||
        (h.sourceRunId !== null && (!Number.isSafeInteger(h.sourceRunId) || h.sourceRunId <= 0)) ||
        (h.sourceBranchVersion !== null && (!Number.isSafeInteger(h.sourceBranchVersion) || h.sourceBranchVersion < 0 || h.sourceBranchVersion > packet.token.version)) ||
        (packet.actorId !== null && (h.acquiredAt === null || packet.token.storyTime === null || h.acquiredAt > packet.token.storyTime))) {
        throw new Error('历史用户证据与本轮可见原文或版本来源不一致')
      }
      if (h.acquiredAt !== null && (!Number.isSafeInteger(h.acquiredAt) || h.acquiredAt < 0)) { throw new Error('历史获知时间无效') }
      ids.push(h.messageId)
    }
    input.userHistory = JSON.parse(JSON.stringify(history)) as NarrativeUserHistoryEvidence[]
    const matcher = /[^\n。！？]*[。！？][”’"]?|[^\n。！？]+|\n+/g
    let match: RegExpExecArray | null = matcher.exec(draft)
    while (match !== null) {
      const span = new NarrativeClaimSpan(); span.id = input.spans.length + 1
      span.start = match.index; span.end = span.start + match[0].length; span.text = match[0]
      input.spans.push(span); match = matcher.exec(draft)
    }
    if (input.spans.length === 0 || input.spans.length > 512 || input.spans.map((s) => s.text).join('') !== draft) {
      throw new Error('原文句段索引不完整或超过预算，未截断核验')
    }
    if (JSON.stringify(NarrativeClaimTools.wire(input)).length > 48000) { throw new Error('候选输入总预算超限，未丢弃来源') }
    return input
  }

  static wire(input: NarrativeClaimInput): NarrativeClaimWireInput {
    return { version: input.version, task: input.task, currentState: input.currentState, narrationScope: input.narrationScope,
      userHistory: input.userHistory,
      spans: input.spans.map((s): NarrativeClaimWireSpan => { return { id: s.id, text: s.text } }) }
  }

  static parse(input: NarrativeClaimInput, raw: string, finishReason: string = 'stop'): NarrativeClaimExtraction {
    const result = new NarrativeClaimExtraction(); result.raw = raw; result.finishReason = finishReason
    if (finishReason !== 'stop') { result.doubts.push('候选输出未正常结束（' + finishReason + '），不能视为完整核验') }
    if (raw.length > 64000) { result.doubts.push('候选响应超过格式预算'); return result }
    let envelope: NarrativeClaimEnvelope
    try {
      envelope = JSON.parse(raw) as NarrativeClaimEnvelope
      if (envelope === null || Array.isArray(envelope) || envelope.version !== 'claim-candidates-v2' ||
        !Array.isArray(envelope.candidates) || typeof envelope.incomplete !== 'boolean' || envelope.candidates.length > 24) {
        throw new Error('invalid envelope')
      }
      // 整份响应先验证再定位，不能把部分有效项误作完整提取。
      for (const candidate of envelope.candidates) {
        NarrativeClaimTools.validateCandidate(candidate)
        const state = candidate.category === 'state' || candidate.category === 'presence'
        if (state !== (input.task === 'state')) { throw new Error('候选类别超出本次任务范围') }
      }
    } catch (_) { result.doubts.push('候选响应不是完整的版本化JSON，未猜测或修补字段'); return result }
    if (envelope.incomplete) { result.doubts.push('提取器声明未覆盖完整正文') }
    if (input.currentState?.truncated) { result.doubts.push('当前事实投影超过预算，缺项不能证明原作未定义') }
    for (const selection of envelope.candidates) {
        const span = input.spans.find((s) => s.id === selection.spanId)
        if (span === undefined) { result.doubts.push('候选句段编号不存在：' + selection.spanId); continue }
        const candidate: NarrativeClaimCandidate = { category: selection.category, subjectId: selection.subjectId,
          spanId: selection.spanId, quote: span.text, mode: selection.mode, predicate: selection.predicate, value: selection.value,
          factIds: selection.factIds.slice(), authorizationQuote: selection.authorizationQuote, reason: selection.reason }
        const claim = new NarrativeGroundedClaim(candidate); claim.start = span.start; claim.end = span.end
        const frame = input.currentState
        const known = candidate.subjectId !== null && frame !== null &&
          (frame.participants.some((p) => p.objectId === candidate.subjectId) || frame.facts.some((f) => f.subjectId === candidate.subjectId || f.objectId === candidate.subjectId))
        if (!known) { claim.doubts.push('主体ID未绑定已召回对象，不能凭同名确定身份') }
        for (const id of candidate.factIds) {
          const fact = frame?.facts.find((f) => f.factId === id && f.subjectId === candidate.subjectId)
          if (fact === undefined) { claim.doubts.push('事实ID不属于本轮主体的可用来源：' + id) }
          else {
            claim.sourceFactIds.push(id)
            if (fact.access === 'belief' || fact.access === 'inferred') { claim.doubts.push('来源是信念/推测，不能直接核对为确定世界事实：' + id) }
          }
        }
        const userText = frame?.inputEvidence?.text ?? ''
        if (candidate.authorizationQuote.length > 0) {
          const start = userText.indexOf(candidate.authorizationQuote)
          if (candidate.subjectId !== frame?.userId || start < 0) { claim.doubts.push('授权引用不属于用户人物的本轮原文') }
          else { claim.authorizationStart = start; claim.authorizationEnd = start + candidate.authorizationQuote.length }
        }
        // 这是来源定位，不能由exact substring推断语义许可或矛盾。
        if (candidate.factIds.length === 0) { claim.doubts.push('没有已召回事实来源；缺失不等于矛盾或不存在') }
        result.claims.push(claim)
    }
    if (result.doubts.length === 0) { result.status = 'candidates_only' }
    return result
  }

  private static validateCandidate(candidate: NarrativeClaimSelection): void {
    if (candidate === null || Array.isArray(candidate) || CATEGORIES.indexOf(candidate.category) < 0 ||
      MODES.indexOf(candidate.mode) < 0 || (candidate.subjectId !== null && (!Number.isSafeInteger(candidate.subjectId) || candidate.subjectId <= 0)) ||
      !Number.isSafeInteger(candidate.spanId) || candidate.spanId <= 0 ||
      typeof candidate.predicate !== 'string' || candidate.predicate.length === 0 || candidate.predicate.length > 200 ||
      typeof candidate.value !== 'string' || candidate.value.length === 0 || candidate.value.length > 2000 ||
      typeof candidate.reason !== 'string' || candidate.reason.length === 0 || candidate.reason.length > 2000 ||
      typeof candidate.authorizationQuote !== 'string' || candidate.authorizationQuote.length > 2000 ||
      !Array.isArray(candidate.factIds) || candidate.factIds.length > 16 ||
      candidate.factIds.some((id: number) => !Number.isSafeInteger(id) || id <= 0) ||
      new Set<number>(candidate.factIds).size !== candidate.factIds.length) { throw new Error('invalid candidate') }
  }
}
