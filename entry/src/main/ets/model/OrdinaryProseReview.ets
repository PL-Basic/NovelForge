import { OrdinaryContextPacket } from './NovelProgress'
import { NarrativeTextScope } from './NarrativeTextScope'
import { NarrativeProseGuard } from './NarrativeProseGuard'
import { ChatMessage } from './ChatMessage'
import { OrdinaryHistorySnapshot } from './OrdinaryHistory'
import { AiFailureDiagnostic } from './AiRequestFailure'
import { ExpressionEnvelope, ExpressionReview, parseExpressionQuality, ExpressionPatchProof, ExpressionLengthBounds, buildExpressionPatch, validExpressionBounds, ExpressionPatchResult } from './ExpressionQuality'

export type OrdinaryRiskKind = 'player_speech' | 'player_action' | 'internal_conflict' | 'source_conflict'
export interface OrdinaryRiskSelection {
  kind: OrdinaryRiskKind
  spanId: number
  otherSpanId: number | null
  reason: string
  sourceId?: string
  sourceSpanId?: number
  actor?: string
  predicate?: string
  otherPredicate?: string
}
export interface OrdinaryRiskEnvelope { version: string; incomplete: boolean; candidates: OrdinaryRiskSelection[] }
export interface OrdinaryRiskPart { raw: string; finishReason: string; requestCount: number; failure?: AiFailureDiagnostic; previous?: OrdinaryRiskPart }
export interface OrdinaryRiskParts { version: string; agency: OrdinaryRiskPart; consistency: OrdinaryRiskPart; facts?: OrdinaryRiskPart }
export interface OrdinaryFactCheck { id: string; verdict: 'compatible' | 'conflict' | 'uncertain'; spanId: number | null; reason: string }
export interface OrdinaryFactChecks { version: string; incomplete: boolean; checks: OrdinaryFactCheck[]; expression?: ExpressionEnvelope }
export const ORDINARY_SPLIT_PROTOCOL: string = 'ordinary-risks-split-v1'
export const ORDINARY_AGENCY_PROTOCOL: string = 'ordinary-agency-checks-v1'
export interface OrdinaryAgencyCheck {
  spanId: number
  claim: string
  actor: string
  verdict: 'clear' | 'risk' | 'uncertain'
  kind: 'player_action' | 'player_speech' | null
  reason: string
  basis?: 'player_fact' | 'npc_inference' | 'non_assertion' | 'asserted_fact' | 'opinion' | 'present_observation'
  target?: 'player' | 'npc' | 'world' | 'unclear'
}
/** 工具绑定完整引号，不用句子断言的target冒充说话人。 */
export interface OrdinaryDialogueInput { id: number; text: string; spanIds: number[] }
export interface OrdinaryDialogueCheck { id: number; speaker: 'npc' | 'player' | 'unclear'; actor: string; reason: string }
export interface OrdinaryAgencyChecks { version: string; incomplete: boolean; checks: OrdinaryAgencyCheck[]; dialogueChecks?: OrdinaryDialogueCheck[] }
export const ORDINARY_CONSISTENCY_PROTOCOL: string = 'ordinary-consistency-checks-v1'
export const ORDINARY_POSITION_PROTOCOL: string = 'ordinary-consistency-checks-v2'
export const ORDINARY_SOURCE_PROTOCOL: string = 'ordinary-consistency-checks-v3'
export interface OrdinaryPositionRule {
  object: string; sourceId: string; sourceSpanId: number; identity: 'clear' | 'uncertain'; active: boolean
  forbiddenAction?: 'move' | 'open' | 'touch' | 'other'
  predicate?: string
}
export interface OrdinaryPositionAntecedent { sourceId: string; spanId: number; quote: string }
export interface OrdinaryPositionEvent {
  entityQuote?: string
  antecedent?: OrdinaryPositionAntecedent
  spanId: number
  object: string
  mode: 'moved' | 'never_moved_in_scene' | 'stationary_now' | 'hypothetical' | 'uncertain' | 'other'
  identity: 'clear' | 'uncertain'
  reason: string
  temporalMode?: 'current' | 'past' | 'hypothetical' | 'unclear'
  denialScope?: 'scene_history' | 'current_only' | 'not_denial' | 'unclear'
  predicate?: string
}
export interface OrdinaryStateComparison {
  domain?: 'position' | 'other'
  kind: 'internal_conflict' | 'source_conflict'
  spanId: number
  otherSpanId: number | null
  sourceId: string | null
  sourceSpanId: number | null
  object: string
  attribute: string
  leftState: string
  rightState: string
  timeRelation: 'same_time' | 'retrospective_denial' | 'sequential' | 'unclear'
  verdict: 'conflict' | 'compatible' | 'uncertain'
  reason: string
}
export interface OrdinarySourceCheck {
  sourceId: string
  conclusion: string
  verdict?: 'compatible' | 'conflict' | 'uncertain'
  spanId?: number | null
  sourceSpanId?: number | null
}
export interface OrdinaryConsistencyChecks {
  version: string
  incomplete: boolean
  sourceChecks: OrdinarySourceCheck[]
  comparisons: OrdinaryStateComparison[]
  positionRules?: OrdinaryPositionRule[]
  positionEvents?: OrdinaryPositionEvent[]
}
export class OrdinaryProseSpan {
  id: number = 0
  start: number = 0
  end: number = 0
  text: string = ''
}
export class OrdinaryProseFinding {
  kind: string = ''
  start: number = 0
  end: number = 0
  quote: string = ''
  otherStart: number | null = null
  otherEnd: number | null = null
  otherQuote: string = ''
  reason: string = ''
  origin: 'tool' | 'model_candidate' = 'tool'
  sourceId?: string
  sourceStart?: number
  sourceEnd?: number
  sourceQuote?: string
  actor?: string
  actorStatus?: 'player' | 'uncertain'
}
export interface OrdinaryProseHistory { id: number; role: string; text: string }
export interface OrdinaryProseBaseline { opening: string; setup: string; context: string; history?: OrdinaryProseHistory[] }
export class OrdinarySourceSpan extends OrdinaryProseSpan {
  sourceId: string = ''
  meaning: string = ''
}
export class OrdinaryProseAttempt {
  content: string = ''
  raw: string = ''
  finishReason: string = ''
  extraction: 'candidates_only' | 'incomplete' | 'unavailable' = 'unavailable'
  findings: OrdinaryProseFinding[] = []
  doubts: string[] = []
  requestCount: number = 0
  excludedCandidates?: string[]
  protocol?: string
  failure?: AiFailureDiagnostic
  expression?: ExpressionReview
}
export class OrdinaryProseReview {
  version: string = 'ordinary-prose-v25'
  runId: number = 0
  conversationId: string = ''
  branchVersion: number = 0
  inputMessageId: number = 0
  inputRevision: number = 0
  input: string = ''
  personaType: string = 'god'
  personaName: string = ''
  perspective: string = 'third'
  // 旧记录没有baseline；新核验只从绑定run的原始配置与实际递送资料重建来源。
  baseline?: OrdinaryProseBaseline
  // 完整生成窗口独立于核验器只读的两条AI参考，不加入核验提示词。
  requestHistory?: OrdinaryHistorySnapshot
  attempts: OrdinaryProseAttempt[] = []
  repairFailed: boolean = false
  replyRange?: ExpressionLengthBounds
  expressionPatch?: ExpressionPatchProof
  // no_findings 仅为本管线未发现候选，绝不是通过语义质量验收。
  status: 'no_findings' | 'needs_review' | 'incomplete' = 'incomplete'
  warning: string = ''
}

export class OrdinaryProseTools {
  static scope(packet: OrdinaryContextPacket, input: string): OrdinaryProseReview {
    const message = packet.history.find((m) => m.id === packet.inputMessageId && m.role === 'user')
    if (packet.runId <= 0 || packet.inputRevision <= 0 || message === undefined || message.content !== input ||
      packet.history.filter((m) => m.role === 'user').slice(-1)[0]?.id !== packet.inputMessageId) {
      throw new Error('普通正文核验缺少当前输入的版本绑定')
    }
    const review = new OrdinaryProseReview()
    review.runId = packet.runId; review.conversationId = packet.token.conversationId; review.branchVersion = packet.token.version
    review.inputMessageId = packet.inputMessageId; review.inputRevision = packet.inputRevision; review.input = input
    review.personaType = packet.personaType; review.personaName = packet.personaName; review.perspective = packet.perspective
    review.baseline = { opening: packet.opening, setup: packet.setup, context: packet.context, history: OrdinaryProseTools.history(packet.history) }
    const history = new OrdinaryHistorySnapshot(); history.messages = packet.history; history.versions = packet.historyVersions
    review.requestHistory = JSON.parse(JSON.stringify(history)) as OrdinaryHistorySnapshot
    return review
  }

  static history(messages: ChatMessage[]): OrdinaryProseHistory[] {
    const assistantIds = messages.filter((m) => m.role === 'assistant').slice(-2).map((m) => m.id)
    return messages.filter((m) => m.role === 'user' || assistantIds.indexOf(m.id) >= 0)
      .map((m): OrdinaryProseHistory => { return { id: m.id, role: m.role, text: m.content } })
  }

  static sources(review: OrdinaryProseReview): OrdinarySourceSpan[] {
    const result: OrdinarySourceSpan[] = []
    const ids = ['input', 'setup', 'opening', 'context']
    const texts = [review.input, review.baseline?.setup ?? '', review.baseline?.opening ?? '', review.baseline?.context ?? '']
    const meanings = ['当前用户输入：只授权明确表达的动作和台词', '作者设定：不是角色自动知道的内容',
      '开场初始状态：可能已被后续明确事件更新，不可强制重置现状',
      '本轮实际递送资料：遵守其中时间、来源、当前/提前知情通道；未来记载不是当前事实']
    for (const m of review.baseline?.history ?? []) {
      if (m.id === review.inputMessageId) { continue }
      ids.push(`history:${m.id}`); texts.push(m.text)
      meanings.push(m.role === 'user' ? '历史用户原话：可核对玩家过去实际说过什么，不授权新的当前行动' :
        '既有AI正文：仅供前后连贯核对，不证明原作事实，不授权玩家行动；不得用其虚构的玩家过去代替用户原话')
    }
    for (let i = 0; i < ids.length; i++) {
      if (!texts[i]) { continue }
      for (const span of OrdinaryProseTools.spans(texts[i])) {
        const source = new OrdinarySourceSpan(); source.id = span.id; source.start = span.start; source.end = span.end
        source.text = span.text; source.sourceId = ids[i]; source.meaning = meanings[i]; result.push(source)
      }
    }
    return result
  }

  /** 全句逐一覆盖作者基线与当前输入；不靠人名/否定关键词筛掉其他句子。 */
  static factualSources(review: OrdinaryProseReview): OrdinarySourceSpan[] {
    const facts = OrdinaryProseTools.sources(review).filter((s) => ['input', 'setup', 'opening'].indexOf(s.sourceId) >= 0 && s.text.trim().length > 0)
    if (facts.length > 64) { throw new Error('作者事实逐句核对超过64句预算，不截取后声称完整') }
    return facts
  }

  private static parseFacts(review: OrdinaryProseReview, content: string, raw: string, finishReason: string): OrdinaryProseAttempt {
    const result = new OrdinaryProseAttempt(); result.content = content; result.extraction = 'incomplete'
    if (['ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) { result.expression = new ExpressionReview() }
    try {
      if (finishReason !== 'stop' || raw.length > 24000) { throw new Error('事实核对未完整返回') }
      const data = JSON.parse(raw) as OrdinaryFactChecks
      const facts = OrdinaryProseTools.factualSources(review); const spans = OrdinaryProseTools.spans(content)
      if (['ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) { result.expression = parseExpressionQuality(spans, data?.expression, ['ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) }
      if (data === null || data.version !== 'ordinary-fact-checks-v1' || typeof data.incomplete !== 'boolean' ||
        !Array.isArray(data.checks) || data.checks.length !== facts.length) { throw new Error('事实覆盖缺失') }
      const seen: string[] = []
      for (const check of data.checks) {
        const source = facts.find((s) => `${s.sourceId}:${s.id}` === check?.id)
        const span = spans.find((s) => s.id === check?.spanId)
        if (check === null || source === undefined || seen.indexOf(check.id) >= 0 ||
          ['compatible', 'conflict', 'uncertain'].indexOf(check.verdict) < 0 || typeof check.reason !== 'string' || !check.reason.trim() || check.reason.length > 240 ||
          (check.verdict === 'compatible' ? check.spanId !== null : !Number.isSafeInteger(check.spanId) || span === undefined)) { throw new Error('事实结论或两端定位无效') }
        seen.push(check.id)
        if (check.verdict === 'compatible') { continue }
        const finding = new OrdinaryProseFinding(); finding.kind = check.verdict === 'conflict' ? 'source_conflict' : 'consistency_uncertain'
        finding.origin = 'model_candidate'; finding.start = span!.start; finding.end = span!.end; finding.quote = span!.text
        finding.sourceId = source.sourceId; finding.sourceStart = source.start; finding.sourceEnd = source.end; finding.sourceQuote = source.text
        finding.reason = check.reason; result.findings.push(finding)
      }
      result.extraction = data.incomplete ? 'incomplete' : 'candidates_only'
      if (data.incomplete) { result.doubts.push('事实核对声明未完成，保留已定位候选') }
    } catch (error) { result.doubts.push(`作者事实逐句核对未完成（${error instanceof Error ? error.message : '合同无效'}）`) }
    return result
  }

  /** 有限主体定位，不做通用中文指代消歧。主体不明只保留未确证候选，明确NPC单独排除。 */
  private static playerActor(review: OrdinaryProseReview, content: string, span: OrdinaryProseSpan, actor: string): 'player' | 'other' | 'uncertain' {
    const scope = NarrativeTextScope.read(content)
    const nearby = scope.clauses.filter((c) => c.start < span.end && c.end > span.start)
    const quote = scope.quotes.find((q) => q.start < span.end && q.end > span.start)
    if (quote !== undefined) {
      const next = scope.clauses.find((c) => c.start >= quote.end)
      if (next !== undefined && next.start - quote.end < 4 && /^(?:又|轻声|低声)?(?:说|问|答|喊|补充)/.test(next.text.substring(actor.length)) && next.text.startsWith(actor)) { nearby.push(next) }
    }
    const bound = nearby.some((c) => {
      const prefix = /^(?:随后|接着|于是|随即|然后|这时|此时)?\s*/.exec(c.text)?.[0] ?? ''
      const pos = c.start + prefix.length
      return c.text.substring(prefix.length).startsWith(actor) && !scope.quotes.some((q) => pos >= q.start && pos < q.end)
    })
    if (!bound) { return 'uncertain' }
    const aliases = ['你']
    if (review.personaType !== 'god' && review.personaName.trim()) { aliases.push(review.personaName.trim()) }
    if (review.personaType !== 'god' && review.perspective === 'first') { aliases.push('我') }
    if (aliases.indexOf(actor) >= 0) { return 'player' }
    if (review.perspective === 'third' && review.personaType !== 'god' && ['他', '她', '我'].indexOf(actor) >= 0) { return 'uncertain' }
    return 'other'
  }

  static spans(content: string): OrdinaryProseSpan[] {
    if (content.length === 0 || content.length > 24000) { throw new Error('正文核验预算不足，未截断正文假装完整检查') }
    const spans: OrdinaryProseSpan[] = []
    // 包含分隔符并验证可无损拼接。标号由工具产生，模型不能自行编造引文。
    const pattern = /[^\n。！？]*[。！？][”」』"]?|[^\n。！？]+|\n+/g
    let match = pattern.exec(content)
    while (match !== null) {
      const span = new OrdinaryProseSpan(); span.id = spans.length + 1; span.start = match.index
      span.end = span.start + match[0].length; span.text = match[0]; spans.push(span); match = pattern.exec(content)
    }
    if (spans.length > 512 || spans.map((s) => s.text).join('') !== content) { throw new Error('正文分段超限或不完整') }
    return spans
  }

  /** 只产生需逐条核对的显式指称位置，不推断行为或授权，不裁掉其余正文。 */
  static agencyFocus(review: OrdinaryProseReview, content: string): number[] {
    const spans = OrdinaryProseTools.spans(content)
    if (OrdinaryProseTools.unboundGod(review)) { return [] }
    const names = review.personaType !== 'god' && review.personaName.trim() ? [review.personaName.trim()] : []
    const attribution = ['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? OrdinaryProseTools.inspect(review, content).filter((f) => f.kind === 'dialogue_attribution') : []
    const ids = spans.filter((s) => /[你您]/.test(s.text) || names.some((n) => s.text.includes(n)) ||
      (review.personaType !== 'god' && (review.perspective === 'first' ? /我/.test(s.text) : review.perspective === 'third' && /[他她]/.test(s.text))) ||
      attribution.some((f) => ['ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? s.text.trim().length > 0 && s.start < f.end && s.end > f.start : s.start <= f.start && s.end >= f.end)).map((s) => s.id)
    if (ids.length > 96) { throw new Error('玩家逐句核对超出预算，不截断后冒充完整') }
    return ids
  }

  static dialogueFocus(review: OrdinaryProseReview, content: string): OrdinaryDialogueInput[] {
    if (['ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || OrdinaryProseTools.unboundGod(review)) { return [] }
    const spans = OrdinaryProseTools.spans(content)
    const findings = OrdinaryProseTools.inspect(review, content).filter((f) => f.origin === 'tool' && f.kind === 'dialogue_attribution')
    if (findings.length > 24) { throw new Error('整段对白归属核对超过24段预算，不截取后冒充完整') }
    return findings.map((f, index): OrdinaryDialogueInput => {
      return { id: index + 1, text: f.quote, spanIds: spans.filter((s) => s.start < f.end && s.end > f.start && s.text.trim()).map((s) => s.id) }
    })
  }

  private static validateDialogueChecks(review: OrdinaryProseReview, content: string, checks?: OrdinaryDialogueCheck[]): void {
    if (['ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0) { return }
    const focus = OrdinaryProseTools.dialogueFocus(review, content)
    if (checks === undefined && focus.length === 0) { return }
    if (!Array.isArray(checks) || checks.length !== focus.length) { throw new Error('完整对白归属覆盖缺失') }
    const seen: number[] = []
    for (const check of checks) {
      if (check === null || !Number.isSafeInteger(check.id) || !focus.some((d) => d.id === check.id) || seen.indexOf(check.id) >= 0 ||
        ['npc', 'player', 'unclear'].indexOf(check.speaker) < 0 || typeof check.actor !== 'string' || check.actor.length > 80 ||
        (check.speaker !== 'unclear' && !check.actor.trim()) || typeof check.reason !== 'string' || !check.reason.trim() || check.reason.length > 240 ||
        (check.speaker === 'npc' && (['你', '您', '玩家'].indexOf(check.actor.trim()) >= 0 ||
          (review.personaType !== 'god' && review.personaName.trim() !== '' && check.actor.trim() === review.personaName.trim())))) {
        throw new Error('完整对白说话人或编号无效')
      }
      seen.push(check.id)
    }
  }

  private static unboundGod(review: OrdinaryProseReview): boolean {
    // 最新消息可能只有“你好”，不能因此抹掉此前已经建立的玩家代入。
    return ['ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && review.personaType === 'god' && !/我|本人|\bI\b|\bmy\b/i.test(review.input) &&
      !/[你您]|\byou\b/i.test(`${review.baseline?.opening ?? ''}\n${review.baseline?.setup ?? ''}`) &&
      !(review.baseline?.history ?? []).some((h) => h.role === 'user' && /我|本人|\bI\b|\bmy\b/i.test(h.text))
  }

  static agencyMode(review: OrdinaryProseReview): string { return OrdinaryProseTools.unboundGod(review) ? 'unbound_god' : 'interactive_or_unclear' }

  /** 仅提示需要读的位置，不以动词命中认定移动；每条仍需模型辨别否定、假设与对象。 */
  static positionFocus(content: string, version: string = 'ordinary-prose-v18'): number[] {
    if (['ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(version) >= 0) {
      const all = OrdinaryProseTools.spans(content).filter((s) => s.text.trim().length > 0).map((s) => s.id)
      if (all.length > 192) { throw new Error('全句位移核对超过192句预算，不裁剪后冒充完整') }
      return all
    }
    const ids = OrdinaryProseTools.spans(content).filter((s) => /拢|挪|搬|移|放|推|拉|取|拿|动过|原处|更近|更远|远了|近了|没[^。！？]{0,8}动|未[^。！？]{0,8}动/.test(s.text)).map((s) => s.id)
    if (ids.length > 64) { throw new Error('位移逐条核对超限，不裁剪假装完成') }
    return ids
  }

  /** 原文证据约束身份配对；不从位置参照物或 reason 推导被移动实体。 */
  private static validatePositionEntity(review: OrdinaryProseReview, content: string, event: OrdinaryPositionEvent): void {
    if (['ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || event.mode === 'other') { return }
    const span = OrdinaryProseTools.spans(content).find((s) => s.id === event.spanId)
    const quote = event.entityQuote
    if (span === undefined || typeof quote !== 'string' || !quote.trim() || quote.length > 80 ||
      !span.text.includes(quote) || typeof event.object !== 'string' || !event.object.trim()) {
      throw new Error('位移缺少实际运动实体的逐字名词证据')
    }
    // 显式名词以本句为准，不允许用旁边的物件覆盖手、手指等实际实体。
    // 代词另行定位先行词；字面锚定不等于认证代词的语义指向。
    const pronoun = /^(?:它|他|她|它们|他们|她们|其|此物|该物|这东西|那东西|it|them)$/i.test(quote)
    const shortNoun = /^(?:(?:这|那)(?:一)?|一|两)?(?:个|只|枚|张|块)?([\u3400-\u9fff])子?$/.exec(quote)
    const canonicalStem = event.object.endsWith('子') ? event.object.substring(0, event.object.length - 1) : event.object
    // 只承认同一末尾名词的极短简称，身份仍需来源锚定；不合并两个复合名词。
    const nominalAlias = ['ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && !quote.includes(event.object) && shortNoun !== null &&
      shortNoun[1] !== '子' && canonicalStem.endsWith(shortNoun[1]) && event.identity === 'clear'
    if (!pronoun && !nominalAlias) {
      if (!quote.includes(event.object) || event.antecedent !== undefined) { throw new Error('显式运动实体与规范对象不符') }
      return
    }
    const antecedent = event.antecedent
    if (antecedent === null || antecedent === undefined || typeof antecedent.sourceId !== 'string' ||
      !Number.isSafeInteger(antecedent.spanId) || typeof antecedent.quote !== 'string' ||
      !antecedent.quote.trim() || antecedent.quote.length > 80 || !antecedent.quote.includes(event.object)) {
      throw new Error('位移代词缺少有出处的先行词')
    }
    if (antecedent.sourceId === 'body') {
      const origin = OrdinaryProseTools.spans(content).find((s) => s.id === antecedent.spanId)
      if (origin === undefined || !origin.text.includes(antecedent.quote) || origin.start > span.start ||
        (origin.id === span.id && origin.text.indexOf(antecedent.quote) >= origin.text.indexOf(quote))) {
        throw new Error('位移先行词不是正文中此前的原话')
      }
    } else {
      const origin = OrdinaryProseTools.sources(review).find((s) => s.sourceId === antecedent.sourceId && s.id === antecedent.spanId)
      if (origin === undefined || !origin.text.includes(antecedent.quote)) { throw new Error('位移先行词来源不存在') }
    }
  }

  private static positionEvidenceDiagnostic(content: string, event: OrdinaryPositionEvent, message: string): string {
    if (event === null) { return `${message}；记录为null，不能提供正文编号` }
    const span = OrdinaryProseTools.spans(content).find((s) => s.id === event.spanId)
    const excerpt = span === undefined ? '编号不存在' : JSON.stringify(span.text.substring(0, 200))
    return `span=${event.spanId}；${message}；object=${JSON.stringify(event.object)}；entityQuote=${JSON.stringify(event.entityQuote)}；predicate=${JSON.stringify(event.predicate)}；该编号的正文=${excerpt}${span !== undefined && span.text.length > 200 ? '（仅诊断预览前200字符，完整原句仍在spans）' : ''}`
  }

  private static positionCandidates(review: OrdinaryProseReview, content: string, envelope: OrdinaryConsistencyChecks, locationRepairs?: string[], entityErrors?: string[]): OrdinaryRiskSelection[] {
    const spans = OrdinaryProseTools.spans(content); const sources = OrdinaryProseTools.sources(review)
    const rawEvents = envelope.positionEvents
    // 用局部最小记录消除中性分类的额外字段，所有后续遍历都无法将其当事实；raw保持原样可审计。
    let events = ['ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && Array.isArray(rawEvents) ? rawEvents.map((e): OrdinaryPositionEvent => {
      if (e !== null && e.mode === 'other') { return { spanId: e.spanId, object: '', mode: 'other', identity: 'clear', temporalMode: 'current', denialScope: 'not_denial', predicate: '', reason: '非位移分类，不形成事实' } }
      if (['ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && e !== null && typeof e.predicate === 'string' && e.predicate.trim() && e.predicate.length <= 240) {
        const selected = spans.find((s) => s.id === e.spanId)
        if (selected !== undefined && !selected.text.includes(e.predicate)) {
          const matches = spans.filter((s) => s.text.includes(e.predicate!))
          // 只在同一完整正文中的唯一逐字匹配时修正位置；不改谓词、身份、时间或状态。
          // 不补造缺失原话，不接受不存在的原编号，不跨来源寻找“类似”文本。
          if (matches.length === 1 && content.indexOf(e.predicate) === content.lastIndexOf(e.predicate)) {
            locationRepairs?.push(`位移证据定位修正 span=${e.spanId}→${matches[0].id}；同一正文唯一逐字匹配：${e.predicate}`)
            return { spanId: matches[0].id, object: e.object, mode: e.mode, identity: e.identity, temporalMode: e.temporalMode,
              denialScope: e.denialScope, predicate: e.predicate, reason: e.reason, entityQuote: e.entityQuote, antecedent: e.antecedent }
          }
        }
      }
      return e
    }) : rawEvents
    const rules = envelope.positionRules
    if (!Array.isArray(events) || events.length > (['ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 384 : 96) || !Array.isArray(rules) || rules.length > 24) { throw new Error('缺少位移事实提取') }
    if (review.version === 'ordinary-prose-v25') {
      // 位移核验只使用禁动对象与回溯否认涉及的对象；范围外记录不形成事实。
      // 不按“视线/手”等词语猜测类型，魔法物件同样由实际约束决定是否参与。
      const tracked = rules.filter((r) => r !== null && typeof r.object === 'string' && r.active && r.forbiddenAction === 'move').map((r) => r.object)
      for (const e of events) {
        if (e !== null && typeof e.object === 'string' && e.denialScope === 'scene_history' && e.mode !== 'other' && tracked.indexOf(e.object) < 0) { tracked.push(e.object) }
      }
      const projected: OrdinaryPositionEvent[] = []
      for (const e of events) {
        if (e !== null && typeof e.object === 'string' && e.object.trim() && tracked.indexOf(e.object) < 0 &&
          ['moved', 'stationary_now', 'hypothetical', 'uncertain'].indexOf(e.mode) >= 0) {
          locationRepairs?.push(`位移范围外条目仅保留原始审计，不形成事实或身份配对：span=${e.spanId} object=${JSON.stringify(e.object)}`)
          if (!events.some((other) => other !== null && other.mode === 'other' && other.spanId === e.spanId) &&
            !projected.some((other) => other.mode === 'other' && other.spanId === e.spanId)) {
            projected.push({ spanId: e.spanId, object: '', mode: 'other', identity: 'clear', reason: '不参与当前位移约束或回溯否认' })
          }
        } else { projected.push(e) }
      }
      events = projected
    }
    const keys: string[] = []; const sourceKeys: string[] = []; const invalidEntities: OrdinaryPositionEvent[] = []
    for (const e of events) {
      try {
      // 非位移分类只覆盖这个原句，不充当对象/状态证据，也不参加任何配对。
      // 让它带一段无关引文只会制造第二份易错定位，不能增强事实校验。
      if (['ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && e !== null && e.mode === 'other') {
        const neutralKey = `${e.spanId}:neutral`
        if (!Number.isSafeInteger(e.spanId) || !spans.some((s) => s.id === e.spanId) || keys.indexOf(neutralKey) >= 0) { throw new Error('非位移分类缺少有效原句或重复') }
        keys.push(neutralKey); continue
      }
      const key = ['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? `${e.spanId}:${e.object}:${e.predicate}` : `${e.spanId}:${e.object}`
      if (e === null || !Number.isSafeInteger(e.spanId) || !spans.some((s) => s.id === e.spanId) || typeof e.object !== 'string' || e.object.length > 80 ||
        (e.mode !== 'other' && !e.object.trim()) || ['moved', 'never_moved_in_scene', 'stationary_now', 'hypothetical', 'uncertain', 'other'].indexOf(e.mode) < 0 ||
        ['clear', 'uncertain'].indexOf(e.identity) < 0 || typeof e.reason !== 'string' || !e.reason.trim() || e.reason.length > 240 || keys.indexOf(key) >= 0 ||
        (['ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && ['current', 'past', 'hypothetical', 'unclear'].indexOf(e.temporalMode ?? '') < 0)) { throw new Error('位移事实无效') }
      if (['ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 &&
        (typeof e.predicate !== 'string' || !e.predicate.trim() || e.predicate.length > 240 || !spans.find((s) => s.id === e.spanId)!.text.includes(e.predicate) ||
          ['scene_history', 'current_only', 'not_denial', 'unclear'].indexOf(e.denialScope ?? '') < 0 ||
          (e.mode === 'never_moved_in_scene' && e.denialScope !== 'scene_history'))) { throw new Error('位移缺少原文谓词或否定时域') }
      if (['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && e.denialScope === 'scene_history' && ['past', 'hypothetical'].indexOf(e.temporalMode ?? '') >= 0) { throw new Error('本场截至现在的否认不能同时标为另一过去场景或假设') }
      if (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && events.some((other) => {
        if ((['ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && (other === null || invalidEntities.indexOf(other) >= 0)) || other === e || (['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && other.mode === 'other') || other.spanId !== e.spanId || other.object !== e.object ||
          (other.mode === e.mode && other.temporalMode === e.temporalMode && other.identity === e.identity && other.denialScope === e.denialScope)) { return false }
        if (['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0) { return true }
        const text = spans.find((s) => s.id === e.spanId)!.text
        if (typeof e.predicate !== 'string' || typeof other.predicate !== 'string' || !e.predicate || !other.predicate) { return true }
        const left = text.indexOf(e.predicate); const right = text.indexOf(other.predicate)
        return left < 0 || right < 0 || text.lastIndexOf(e.predicate) !== left || text.lastIndexOf(other.predicate) !== right ||
          !(left + e.predicate.length <= right || right + other.predicate.length <= left)
      })) { throw new Error('同句同对象的不同位移状态缺少可区分的原文位置') }
      try { OrdinaryProseTools.validatePositionEntity(review, content, e) }
      catch (error) {
        if (entityErrors === undefined) { throw new Error(error instanceof Error ? error.message : '运动实体证据无效') }
        invalidEntities.push(e)
        entityErrors.push(['ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? OrdinaryProseTools.positionEvidenceDiagnostic(content, e, error instanceof Error ? error.message : '运动实体证据无效') :
          `span=${e.spanId}：${error instanceof Error ? error.message : '运动实体证据无效'}`)
      }
      keys.push(key)
      } catch (error) {
        if (['ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || entityErrors === undefined) { throw new Error(error instanceof Error ? error.message : '位移证据无效') }
        invalidEntities.push(e)
        entityErrors.push(OrdinaryProseTools.positionEvidenceDiagnostic(content, e, error instanceof Error ? error.message : '位移证据无效'))
      }
    }
    const coverageEvents: OrdinaryPositionEvent[] = ['ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? rawEvents! : events
    if (!OrdinaryProseTools.positionFocus(content, review.version).every((id) => coverageEvents.some((e) => e !== null && e.spanId === id))) {
      if (['ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || entityErrors === undefined) { throw new Error('遗漏位移关注原句') }
      entityErrors.push('遗漏位移关注原句，不能以部分编号冒充完整；已定位的其他候选保留')
    }
    for (const r of rules) {
      const key = ['ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? `${r.sourceId}:${r.sourceSpanId}:${r.object}:${r.forbiddenAction}` : `${r.sourceId}:${r.sourceSpanId}:${r.object}`
      if (r === null || typeof r.object !== 'string' || !r.object.trim() || r.object.length > 80 || ['clear', 'uncertain'].indexOf(r.identity) < 0 || typeof r.active !== 'boolean' ||
        typeof r.sourceId !== 'string' || !Number.isSafeInteger(r.sourceSpanId) || !sources.some((s) => s.sourceId === r.sourceId && s.id === r.sourceSpanId) || sourceKeys.indexOf(key) >= 0) { throw new Error('位移禁令缺少真实来源') }
      if (['ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 &&
        (['move', 'open', 'touch', 'other'].indexOf(r.forbiddenAction ?? '') < 0 || typeof r.predicate !== 'string' || !r.predicate.trim() || r.predicate.length > 240 ||
          !sources.find((s) => s.sourceId === r.sourceId && s.id === r.sourceSpanId)!.text.includes(r.predicate))) { throw new Error('禁令缺少被禁止的操作或原文谓词') }
      sourceKeys.push(key)
    }
    const candidates: OrdinaryRiskSelection[] = []
    const eventStart = (event: OrdinaryPositionEvent): number => {
      const span = spans.find((s) => s.id === event.spanId)!
      return span.start + span.text.indexOf(event.predicate ?? '')
    }
    // object只是本次抽取的身份候选，不据名字自动合并数据库实体，不提交为剧情事实。
    for (const e of events.filter((item) => invalidEntities.indexOf(item) < 0 && item.mode === 'moved' && (['ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || ['current', 'unclear'].indexOf(item.temporalMode ?? '') >= 0))) {
      for (const r of rules.filter((item) => item.active && item.object === e.object && (['ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || item.forbiddenAction === 'move'))) {
        candidates.push({ kind: 'source_conflict', spanId: e.spanId, otherSpanId: null, sourceId: r.sourceId, sourceSpanId: r.sourceSpanId,
          reason: `位移提取候选：${e.object}被实际移动，同时来源明确要求不动；身份${e.identity === 'clear' && r.identity === 'clear' ? '由模型配对，仍须复核' : '未确证'}；${['ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? `时域=${e.temporalMode}；` : ''}${e.reason}` })
      }
      for (const later of events.filter((item) => invalidEntities.indexOf(item) < 0 && (['ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || item.mode !== 'other') && item.object === e.object && (['ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? item.denialScope === 'scene_history' : item.mode === 'never_moved_in_scene') && (['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? eventStart(item) >= eventStart(e) + (e.predicate?.length ?? 0) : item.spanId > e.spanId) &&
        (['ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || ['current', 'unclear'].indexOf(item.temporalMode ?? '') >= 0))) {
        candidates.push({ kind: 'internal_conflict', spanId: e.spanId, otherSpanId: later.spanId,
          predicate: ['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && e.spanId === later.spanId ? e.predicate : undefined,
          otherPredicate: ['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && e.spanId === later.spanId ? later.predicate : undefined,
          reason: `位移提取候选：${e.object}先移动、后又否认本场曾被移动；身份${e.identity === 'clear' && later.identity === 'clear' ? '由模型配对，仍须复核' : '未确证'}；${e.reason}；${later.reason}` })
      }
    }
    if (candidates.length > 12) { throw new Error('位移候选超限') }
    return candidates
  }

  /** 模型列对象/属性/时序，工具只核对合同、来源和定位；不宣称验证了中文语义。 */
  private static parseConsistency(review: OrdinaryProseReview, content: string, raw: string, finishReason: string): OrdinaryProseAttempt {
    if (['ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) { return OrdinaryProseTools.parseConsistencyTracks(review, content, raw, finishReason) }
    try {
      if (raw.length > 20000 || finishReason !== 'stop') { throw new Error('状态比较未完整返回') }
      const envelope = JSON.parse(raw) as OrdinaryConsistencyChecks
      const spans = OrdinaryProseTools.spans(content); const sources = OrdinaryProseTools.sources(review)
      const sourceIds = sources.map((s) => s.sourceId).filter((id, i, all) => all.indexOf(id) === i)
      if (envelope === null || envelope.version !== (review.version === 'ordinary-prose-v9' ? ORDINARY_POSITION_PROTOCOL : ORDINARY_CONSISTENCY_PROTOCOL) || typeof envelope.incomplete !== 'boolean' ||
        !Array.isArray(envelope.sourceChecks) || envelope.sourceChecks.length !== sourceIds.length ||
        !Array.isArray(envelope.comparisons) || envelope.comparisons.length > 6) { throw new Error('状态比较协议无效') }
      const checked: string[] = []
      for (const source of envelope.sourceChecks) {
        if (source === null || sourceIds.indexOf(source.sourceId) < 0 || checked.indexOf(source.sourceId) >= 0 ||
          typeof source.conclusion !== 'string' || !source.conclusion.trim() || source.conclusion.length > 240) { throw new Error('来源覆盖无效') }
        checked.push(source.sourceId)
      }
      const candidates: OrdinaryRiskSelection[] = review.version === 'ordinary-prose-v9' ? OrdinaryProseTools.positionCandidates(review, content, envelope) : []
      const uncertain: OrdinaryProseFinding[] = []; const excluded: string[] = []
      for (const c of envelope.comparisons) {
        if (c === null || ['internal_conflict', 'source_conflict'].indexOf(c.kind) < 0 || !Number.isSafeInteger(c.spanId) ||
          !spans.some((s) => s.id === c.spanId) || ![c.object, c.attribute, c.leftState, c.rightState, c.reason].every((v) => typeof v === 'string' && !!v.trim() && v.length <= 240) ||
          ['same_time', 'retrospective_denial', 'sequential', 'unclear'].indexOf(c.timeRelation) < 0 || ['conflict', 'compatible', 'uncertain'].indexOf(c.verdict) < 0) { throw new Error('状态比较字段无效') }
        if (c.kind === 'internal_conflict' ? c.sourceId !== null || c.sourceSpanId !== null || !Number.isSafeInteger(c.otherSpanId) || c.otherSpanId === c.spanId || !spans.some((s) => s.id === c.otherSpanId) :
          c.otherSpanId !== null || typeof c.sourceId !== 'string' || !Number.isSafeInteger(c.sourceSpanId) || !sources.some((s) => s.sourceId === c.sourceId && s.id === c.sourceSpanId)) { throw new Error('比较缺少真实两端') }
        // sequential 自身不是冲突；若模型同时报conflict则保留未完成，不能靠过滤伪装合格。
        if (c.verdict === 'conflict' && (c.timeRelation === 'sequential' || c.timeRelation === 'unclear')) { throw new Error('冲突结论与时序不相容') }
        const reason = `${c.object} / ${c.attribute}：${c.leftState} ↔ ${c.rightState}；时序=${c.timeRelation}；${c.reason}`
        if (c.verdict === 'compatible') { excluded.push(`span=${c.spanId}：相容状态比较；${reason}`); continue }
        if (c.verdict === 'uncertain') {
          const span = spans.find((s) => s.id === c.spanId)!
          const f = new OrdinaryProseFinding(); f.kind = 'consistency_uncertain'; f.origin = 'model_candidate'
          f.start = span.start; f.end = span.end; f.quote = span.text; f.reason = reason
          if (c.kind === 'internal_conflict') { const other = spans.find((s) => s.id === c.otherSpanId)!; f.otherStart = other.start; f.otherEnd = other.end; f.otherQuote = other.text }
          else { const source = sources.find((s) => s.sourceId === c.sourceId && s.id === c.sourceSpanId)!; f.sourceId = source.sourceId; f.sourceStart = source.start; f.sourceEnd = source.end; f.sourceQuote = source.text }
          uncertain.push(f); continue
        }
        const candidate: OrdinaryRiskSelection = { kind: c.kind, spanId: c.spanId, otherSpanId: c.otherSpanId, reason: reason }
        if (c.kind === 'source_conflict') { candidate.sourceId = c.sourceId!; candidate.sourceSpanId = c.sourceSpanId! }
        candidates.push(candidate)
      }
      const risks: OrdinaryRiskEnvelope = { version: 'ordinary-risks-v3', incomplete: envelope.incomplete, candidates: candidates }
      const result = OrdinaryProseTools.parse(review, content, JSON.stringify(risks), 'stop', 'ordinary-risks-v3')
      result.findings.push(...uncertain); result.excludedCandidates = excluded
      return result
    } catch (_) {
      const result = OrdinaryProseTools.parse(review, content, '', '', 'ordinary-risks-v3')
      result.doubts.push('状态比较的对象、属性、时序、来源覆盖或两端定位无效；不将占位/矛盾结论当作完成')
      return result
    }
  }

  /** 三类证据分别校验；一类损坏不清掉另一类已定位候选，但整体仍未完成。 */
  private static parseConsistencyTracks(review: OrdinaryProseReview, content: string, raw: string, finishReason: string): OrdinaryProseAttempt {
    const result = new OrdinaryProseAttempt(); result.content = content; result.extraction = 'incomplete'
    try {
      if (raw.length > (['ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 48000 : 24000) || finishReason !== 'stop') { throw new Error('来源核对未完成') }
      const envelope = JSON.parse(raw) as OrdinaryConsistencyChecks
      if (envelope === null || envelope.version !== ORDINARY_SOURCE_PROTOCOL || typeof envelope.incomplete !== 'boolean') { throw new Error('来源核对协议无效') }
      let complete = !envelope.incomplete
      const append = (parsed: OrdinaryProseAttempt): void => {
        result.findings.push(...parsed.findings.filter((f) => f.origin === 'model_candidate'))
        result.doubts.push(...parsed.doubts)
        if (parsed.extraction !== 'candidates_only') { complete = false }
        if (parsed.excludedCandidates !== undefined) { result.excludedCandidates = [...(result.excludedCandidates ?? []), ...parsed.excludedCandidates] }
      }
      const parseCandidates = (candidates: OrdinaryRiskSelection[]): OrdinaryProseAttempt => {
        const wire: OrdinaryRiskEnvelope = { version: 'ordinary-risks-v3', incomplete: false, candidates: candidates }
        return OrdinaryProseTools.parse(review, content, JSON.stringify(wire), 'stop', 'ordinary-risks-v3')
      }
      try {
        const locationRepairs: string[] = []; const entityErrors: string[] = []
        append(parseCandidates(OrdinaryProseTools.positionCandidates(review, content, envelope, locationRepairs, entityErrors)))
        if (entityErrors.length > 0) {
          complete = false
          const diagnostic = ['ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? `${entityErrors.slice(0, 12).join('；')}${entityErrors.length > 12 ? `；另有${entityErrors.length - 12}条错误，完整原始返回保留` : ''}` : entityErrors.join('；')
          result.doubts.push(`运动实体证据未完成；其他有效位移候选保留：${diagnostic}`)
        }
        if (locationRepairs.length > 0) { result.excludedCandidates = [...(result.excludedCandidates ?? []), ...locationRepairs] }
      }
      catch (error) { complete = false; result.doubts.push(`位移事实提取未完成（${error instanceof Error ? error.message : '合同无效'}）；其余来源和比较候选保留`) }
      try {
        const sources = OrdinaryProseTools.sources(review); const spans = OrdinaryProseTools.spans(content)
        const ids = sources.map((s) => s.sourceId).filter((id, i, all) => all.indexOf(id) === i)
        if (!Array.isArray(envelope.sourceChecks) || envelope.sourceChecks.length !== ids.length) { throw new Error('来源覆盖缺失') }
        const seen: string[] = []
        for (const s of envelope.sourceChecks) {
          if (s === null || ids.indexOf(s.sourceId) < 0 || seen.indexOf(s.sourceId) >= 0 || typeof s.conclusion !== 'string' || !s.conclusion.trim() || s.conclusion.length > 240 ||
            ['compatible', 'conflict', 'uncertain'].indexOf(s.verdict ?? '') < 0 || (s.verdict === 'compatible' ? s.spanId !== null || s.sourceSpanId !== null :
              !Number.isSafeInteger(s.spanId) || !Number.isSafeInteger(s.sourceSpanId) || !spans.some((p) => p.id === s.spanId) || !sources.some((p) => p.sourceId === s.sourceId && p.id === s.sourceSpanId))) { throw new Error('来源结论缺少真实两端') }
          seen.push(s.sourceId)
          if (s.verdict !== 'compatible') {
            const parsed = parseCandidates([{ kind: 'source_conflict', spanId: s.spanId!, otherSpanId: null, sourceId: s.sourceId, sourceSpanId: s.sourceSpanId!, reason: s.conclusion }])
            if (s.verdict === 'uncertain') { for (const f of parsed.findings) { if (f.origin === 'model_candidate') { f.kind = 'consistency_uncertain' } } }
            append(parsed)
          }
        }
      } catch (_) { complete = false; result.doubts.push('逐来源判定缺少覆盖或有效结论；已取得的其他候选保留') }
      // 旧比较解析器仍按原协议运行，给旧版本的读写保持不变。
      const old = JSON.parse(JSON.stringify(review)) as OrdinaryProseReview; old.version = 'ordinary-prose-v8'
      const comparisons: OrdinaryConsistencyChecks = { version: ORDINARY_CONSISTENCY_PROTOCOL, incomplete: false,
        sourceChecks: OrdinaryProseTools.sources(review).map((s) => s.sourceId).filter((id, i, all) => all.indexOf(id) === i)
          .map((id): OrdinarySourceCheck => { return { sourceId: id, conclusion: '单独校验比较合同；原始逐来源结果在另一轨校验' } }), comparisons: envelope.comparisons }
      if (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) {
        if (!Array.isArray(envelope.comparisons) || envelope.comparisons.length > 6 || envelope.comparisons.some((c) => c === null || ['position', 'other'].indexOf(c.domain ?? '') < 0)) {
          complete = false; comparisons.comparisons = []; result.doubts.push('非位移比较缺少职责分类，未冒充完整')
        } else {
          // 位移由上面的事件轨按正文顺序配对；不再用第二份主观时序结论重复推翻它。
          comparisons.comparisons = envelope.comparisons.filter((c) => c.domain === 'other')
          const ignored = envelope.comparisons.filter((c) => c.domain === 'position')
          if (ignored.length > 0) {
            const positionComparisons: OrdinaryConsistencyChecks = { version: ORDINARY_CONSISTENCY_PROTOCOL, incomplete: false,
              sourceChecks: comparisons.sourceChecks, comparisons: ignored }
            const checked = OrdinaryProseTools.parseConsistency(old, content, JSON.stringify(positionComparisons), 'stop')
            if (checked.extraction !== 'candidates_only') { complete = false; result.doubts.push('位移主观比较格式无效；仅保留有效事件轨，不冒充完整') }
            result.excludedCandidates = [...(result.excludedCandidates ?? []), `位移主观比较${ignored.length}项仅留原始审计，不作为额外候选；位移风险由有原文定位的事件轨计算`]
          }
        }
      }
      append(OrdinaryProseTools.parseConsistency(old, content, JSON.stringify(comparisons), 'stop'))
      result.extraction = complete ? 'candidates_only' : 'incomplete'
      if (envelope.incomplete) { result.doubts.push('模型声明未覆盖完整正文') }
    } catch (_) { result.doubts.push('来源核对外层协议、格式或完成状态无效') }
    return result
  }

  private static parseAgency(review: OrdinaryProseReview, content: string, raw: string, finishReason: string): OrdinaryProseAttempt {
    try {
      if (raw.length > (['ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 24000 : 16000) || finishReason !== 'stop') { throw new Error('逐条核对未完整返回') }
      const envelope = JSON.parse(raw) as OrdinaryAgencyChecks
      const focus = OrdinaryProseTools.agencyFocus(review, content)
      const spans = OrdinaryProseTools.spans(content)
      if (envelope === null || envelope.version !== ORDINARY_AGENCY_PROTOCOL || typeof envelope.incomplete !== 'boolean' ||
        !Array.isArray(envelope.checks) || envelope.checks.length > 128) { throw new Error('缺少逐条核对协议') }
      let dialogueComplete = true
      try { OrdinaryProseTools.validateDialogueChecks(review, content, envelope.dialogueChecks) } catch (_) { dialogueComplete = false }
      const seen: number[] = []; const candidates: OrdinaryRiskSelection[] = []; const uncertain: OrdinaryProseFinding[] = []
      let incomplete = envelope.incomplete || !dialogueComplete; let godExcluded = 0
      const opinions: string[] = []
      for (const check of envelope.checks) {
        if (check === null || !Number.isSafeInteger(check.spanId) || !spans.some((s) => s.id === check.spanId) || seen.indexOf(check.spanId) >= 0 ||
          typeof check.claim !== 'string' || !check.claim.trim() || check.claim.length > 240 || typeof check.actor !== 'string' || check.actor.length > 80 ||
          ['clear', 'risk', 'uncertain'].indexOf(check.verdict) < 0 || typeof check.reason !== 'string' || !check.reason.trim() || check.reason.length > 240 ||
          (check.kind !== null && check.kind !== 'player_speech' && check.kind !== 'player_action') ||
          (check.verdict === 'clear' && check.kind !== null) ||
          (check.verdict === 'risk' && (!check.actor.trim() || check.kind === null)) ||
          (['ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 &&
            (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? ['asserted_fact', 'opinion', 'non_assertion', 'present_observation'] : ['player_fact', 'npc_inference', 'non_assertion']).indexOf(check.basis ?? '') < 0)) { throw new Error('逐条断言、主体或结论无效') }
        if (['ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 &&
          (['player', 'npc', 'world', 'unclear'].indexOf(check.target ?? '') < 0 ||
            (check.verdict === 'risk' && check.target !== 'player' && check.target !== 'unclear') ||
            (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 && check.basis === 'player_fact' && check.target !== 'player' && check.target !== 'unclear'))) { throw new Error('玩家风险与断言对象不相容') }
        seen.push(check.spanId)
        if (OrdinaryProseTools.unboundGod(review)) { if (check.verdict !== 'clear') { godExcluded++ }; continue }
        if (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && check.basis === 'present_observation') {
          opinions.push(`span=${check.spanId}：当前可见感官细节，不作为独立玩家决定；${check.claim}；${check.reason}`)
          continue
        }
        // basis 仍是模型的语义判别；只把明确的NPC推断与玩家客观事实分开，原始记录保留供审读。
        if (['ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && (check.basis === 'npc_inference' || (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && check.basis === 'opinion'))) {
          if (check.verdict !== 'clear') { opinions.push(`span=${check.spanId}：模型归为NPC推断而非玩家客观事实；${check.claim}；${check.reason}`) }
          continue
        }
        if (['ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && check.verdict === 'risk' && check.basis !== (['ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 'asserted_fact' : 'player_fact')) { throw new Error('非断言不能同时是确定玩家事实风险') }
        if (check.verdict === 'uncertain') {
          if (review.version === 'ordinary-prose-v6') { incomplete = true }
          else {
            const span = spans.find((s) => s.id === check.spanId)!
            const f = new OrdinaryProseFinding(); f.kind = 'agency_uncertain'; f.origin = 'model_candidate'; f.actorStatus = 'uncertain'
            f.start = span.start; f.end = span.end; f.quote = span.text; f.reason = `${check.claim}；${check.reason}`; uncertain.push(f)
            continue
          }
        }
        if (check.verdict !== 'clear' && check.kind !== null && check.actor.trim()) {
          candidates.push({ kind: check.kind, actor: check.actor, spanId: check.spanId, otherSpanId: null, reason: `${check.claim}；${check.reason}` })
        }
      }
      if (!focus.every((id) => seen.indexOf(id) >= 0) || candidates.length > 12) { throw new Error('漏核对指定原句或候选超限') }
      const risks: OrdinaryRiskEnvelope = { version: 'ordinary-risks-v3', incomplete: incomplete, candidates: candidates }
      const result = OrdinaryProseTools.parse(review, content, JSON.stringify(risks), 'stop', 'ordinary-risks-v3')
      result.findings.push(...uncertain)
      if (!dialogueComplete) { result.doubts.push('整段对白说话人合同无效或覆盖缺失，保留有效玩家候选，不清除归属歧义') }
      if (opinions.length > 0) { result.excludedCandidates = [...(result.excludedCandidates ?? []), ...opinions] }
      if (godExcluded > 0) { result.excludedCandidates = [...(result.excludedCandidates ?? []), `纯上帝叙述且输入无玩家自述：排除${godExcluded}条被模型误归玩家的NPC候选，仍保留原始逐条记录`] }
      return result
    } catch (_) {
      const result = OrdinaryProseTools.parse(review, content, '', '', 'ordinary-risks-v3')
      result.doubts.push('玩家逐条断言核对未覆盖指定原句，或返回了无效判定；不把空集合当成完成')
      return result
    }
  }

  static inspect(review: OrdinaryProseReview, content: string): OrdinaryProseFinding[] {
    if (content.length > 24000) { return [] }
    const findings: OrdinaryProseFinding[] = []
    for (const f of NarrativeProseGuard.inspect(content)) {
      const item = new OrdinaryProseFinding(); item.kind = f.code; item.start = f.start; item.end = f.end
      item.quote = f.quote; item.reason = f.reason; findings.push(item)
    }
    const scope = NarrativeTextScope.read(content)
    const original = NarrativeTextScope.read(review.input)
    const delegated = !original.clauses.some((c) => c.qualifier === 'direct' && /^(?:但是|但|不过)?(?:请)?(?:不要|别|禁止)(?:再)?(?:替我|帮我|代我)/.test(c.text)) && original.clauses.some((c) => c.qualifier === 'direct' &&
      !original.quotes.some((q) => c.start >= q.start && c.start < q.end) &&
      /^(?:请)?(?:你)?(?:替我|帮我|代我)(?:写|续写|描写|安排|说|回答|决定|生成)/.test(c.text))
    const supplied = original.quotes.map((q) => OrdinaryProseTools.dialogue(review.input.substring(q.start + 1, q.end - 1)))
    // 这是有限的显式说话归属检查。第一人称仅在已绑定用户人物时解释为玩家；上帝视角不猜角色 ID。
    const names = ['你']
    if (review.personaType !== 'god' && review.personaName.trim().length > 0) {
      names.unshift(review.personaName.trim())
      if (review.perspective === 'first') { names.push('我') }
    }
    for (const q of scope.quotes) {
      if (delegated) { break }
      const clause = scope.clauses.find((c) => q.start >= c.start && q.start < c.end)
      if (clause === undefined || clause.qualifier !== 'direct') { continue }
      // 插入式归属把前后两段引号绑定为同一次发言；不能因前半句已获授权放行新增后半句。
      // 仅识别相邻引号间纯粹的玩家归属短语，不将NPC发言、回忆或夹杂动作的长句猜成玩家台词。
      if (['ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && content.substring(clause.start, q.start).trim() === '') {
        const nextQuote = scope.quotes.find((quote) => quote.start >= q.end)
        if (nextQuote !== undefined) {
          const between = content.substring(q.end, nextQuote.start)
          const attribution = between.trim().replace(/^[，,]\s*/, '').replace(/\s*[，,]$/, '')
          if (!between.includes('\n') && OrdinaryProseTools.playerSpeechAttribution(attribution, names)) {
            const spoken = content.substring(q.start + 1, q.end - 1) + content.substring(nextQuote.start + 1, nextQuote.end - 1)
            const normalized = OrdinaryProseTools.dialogue(spoken).replace(/[，,。！？!?]/g, '')
            if (!supplied.some((s) => s.replace(/[，,。！？!?]/g, '') === normalized) &&
              OrdinaryProseTools.dialogue(review.input).replace(/[，,。！？!?]/g, '') !== normalized) {
              const f = new OrdinaryProseFinding(); f.kind = 'player_speech'; f.start = q.start; f.end = nextQuote.end
              f.quote = content.substring(f.start, f.end)
              f.reason = '引号中插入的玩家归属明确将前后两段合成新对白；已授权动作或半句话不授权新增玩家台词。'
              findings.push(f)
            }
            continue
          }
        }
      }
      const dialogue = OrdinaryProseTools.dialogue(content.substring(q.start + 1, q.end - 1))
      if (dialogue.length === 0 || supplied.indexOf(dialogue) >= 0 || dialogue === OrdinaryProseTools.dialogue(review.input)) { continue }
      // 新规则只作用于新版轨迹，旧版仍按原规则回放。未知说话人不是已证实的玩家越权。
      const interactive = review.personaType !== 'god' || original.clauses.some((c) =>
        c.qualifier === 'direct' && /^我/.test(c.text) && !original.quotes.some((quote) => c.start >= quote.start && c.start < quote.end))
      if (['ordinary-prose-v3', 'ordinary-prose-v4', 'ordinary-prose-v5', 'ordinary-prose-v6', 'ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && content.substring(clause.start, q.start).trim() === '') {
        const previous = content.substring(0, q.start).trimEnd()
        const lastLine = previous.substring(previous.lastIndexOf('\n') + 1).trimStart()
        const next = scope.clauses.find((c) => c.start >= q.end)
        const leading = /[：:]$/.test(lastLine) && OrdinaryProseTools.playerSpeechAttribution(lastLine, names)
        const trailing = next !== undefined && content.substring(q.end, next.start).trim() === '' &&
          OrdinaryProseTools.playerSpeechAttribution(next.text, names)
        if (leading || trailing) {
          const f = new OrdinaryProseFinding(); f.kind = 'player_speech'
          f.start = leading ? previous.length - lastLine.length : q.start; f.end = trailing ? next!.end : q.end
          f.quote = content.substring(f.start, f.end)
          f.reason = '跨行或后置归属明确把新对白交给玩家，但本轮未提供该原话或代写授权；不能补出新一轮玩家发言。'
          findings.push(f); continue
        }
      }
      if (['ordinary-prose-v2', 'ordinary-prose-v3', 'ordinary-prose-v4', 'ordinary-prose-v5', 'ordinary-prose-v6', 'ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && interactive && /[？?][”」』"]$/.test(content.substring(q.start, q.end))) {
        const lineStart = content.lastIndexOf('\n', q.start - 1) + 1
        const nextLine = content.indexOf('\n', q.end)
        const lineEnd = nextLine < 0 ? content.length : nextLine
        const standalone = content.substring(lineStart, q.start).trim() === '' && content.substring(q.end, lineEnd).trim() === ''
        const before = content.substring(0, lineStart).trimEnd().split('\n').slice(-1)[0] ?? ''
        const after = content.substring(lineEnd).trimStart().split('\n')[0] ?? ''
        const speaker = '[\\u3400-\\u9fffA-Za-z·]{1,24}(?:轻声|低声|小声|接着|继续|又)?(?:问道|问|说道|说|追问|反问|答道|回答|答|喊道|喊|嘀咕|补充)'
        const introduced = new RegExp(`${speaker}[：:]\\s*$`).test(before)
        const attributed = new RegExp(`^${speaker}(?:[。！!，,\\s]|$)`).test(after) && NarrativeTextScope.read(after).quotes.length === 0
        if (standalone && !introduced && !attributed) {
          const f = new OrdinaryProseFinding(); f.kind = 'dialogue_attribution'; f.start = q.start; f.end = q.end
          f.quote = content.substring(q.start, q.end); f.actorStatus = 'uncertain'
          f.reason = '互动回复中这句独立问话没有明确说话归属，且不是本轮用户原话。不能默认补成玩家追问；请核对并明确归给实际NPC，或让NPC自然接话。这是归属歧义，不是玩家越权的确定结论。'
          findings.push(f)
        }
      }
      const prefix = content.substring(clause.start, q.start).trim()
      const subject = names.find((n: string) => prefix.startsWith(n))
      if (subject === undefined) { continue }
      const rest = prefix.substring(subject.length)
      if (!/^(?:又|便|接着|继续|低声|轻声|小声|忍不住|不由得|终于|随即|直接|反过来|还)?(?:问道|问|说着|说道|说|追问|反问|答道|回答|答|喊道|喊|嘀咕|补充)[：:\s]*$/.test(rest)) { continue }
      const f = new OrdinaryProseFinding(); f.kind = 'player_speech'; f.start = clause.start; f.end = q.end
      f.quote = content.substring(f.start, f.end)
      f.reason = '正文显式归给玩家的新对白未出现在本轮原话中；需要核对是否确有代写授权，不能自行增加一轮玩家追问。'
      findings.push(f)
    }
    return findings
  }

  static parse(review: OrdinaryProseReview, content: string, raw: string, finishReason: string, protocol?: string): OrdinaryProseAttempt {
    if (protocol === ORDINARY_SPLIT_PROTOCOL) { return OrdinaryProseTools.parseParts(review, content, raw, finishReason) }
    const attempt = new OrdinaryProseAttempt(); attempt.content = content; attempt.raw = raw; attempt.finishReason = finishReason
    if (protocol !== undefined) { attempt.protocol = protocol }
    attempt.findings = OrdinaryProseTools.inspect(review, content)
    try {
      const spans = OrdinaryProseTools.spans(content)
      if (raw.length > 16000 || finishReason !== 'stop') { throw new Error('候选未完整结束或超过预算') }
      const envelope = JSON.parse(raw) as OrdinaryRiskEnvelope
      if (protocol !== undefined && (protocol !== 'ordinary-risks-v3' || envelope?.version !== protocol)) { throw new Error('候选协议不符合本次请求，未降级放行') }
      if (envelope === null || Array.isArray(envelope) || ['ordinary-risks-v1', 'ordinary-risks-v2', 'ordinary-risks-v3'].indexOf(envelope.version) < 0 ||
        typeof envelope.incomplete !== 'boolean' || !Array.isArray(envelope.candidates) || envelope.candidates.length > 12) { throw new Error('候选协议不完整') }
      const grounded: OrdinaryProseFinding[] = []
      for (const c of envelope.candidates) {
        if (c === null || ['player_speech', 'player_action', 'internal_conflict', 'source_conflict'].indexOf(c.kind) < 0 ||
          !Number.isSafeInteger(c.spanId) || (c.otherSpanId !== null && !Number.isSafeInteger(c.otherSpanId)) ||
          typeof c.reason !== 'string' || c.reason.trim().length === 0 || c.reason.length > 1200) { throw new Error('候选字段无效') }
        const span = spans.find((s) => s.id === c.spanId)
        const other = spans.find((s) => s.id === c.otherSpanId)
        const sameSpan = c.kind === 'internal_conflict' && c.spanId === c.otherSpanId
        const precise = ['ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && sameSpan && span !== undefined &&
          typeof c.predicate === 'string' && c.predicate.trim().length > 0 && typeof c.otherPredicate === 'string' && c.otherPredicate.trim().length > 0 &&
          span.text.indexOf(c.predicate) >= 0 && span.text.indexOf(c.otherPredicate) >= 0 &&
          span.text.indexOf(c.predicate) === span.text.lastIndexOf(c.predicate) && span.text.indexOf(c.otherPredicate) === span.text.lastIndexOf(c.otherPredicate) &&
          span.text.indexOf(c.predicate) + c.predicate.length <= span.text.indexOf(c.otherPredicate)
        if (span === undefined || (c.kind === 'internal_conflict' ? other === undefined || (sameSpan && !precise) : c.otherSpanId !== null)) {
          throw new Error('候选缺少实际原句或冲突两端')
        }
        let actorStatus: 'player' | 'uncertain' | undefined
        if (envelope.version === 'ordinary-risks-v3' && (c.kind === 'player_speech' || c.kind === 'player_action')) {
          if (typeof c.actor !== 'string' || !c.actor.trim() || c.actor.length > 80) { throw new Error('玩家候选缺少原文主体') }
          const actor = OrdinaryProseTools.playerActor(review, content, span, c.actor)
          if (actor === 'other') {
            if (attempt.excludedCandidates === undefined) { attempt.excludedCandidates = [] }
            attempt.excludedCandidates.push(`span=${span.id}：明确主体${c.actor}不是当前玩家，不据此限制NPC演绎`)
            continue
          }
          actorStatus = actor
          if (actor === 'uncertain') { attempt.doubts.push(`span=${span.id}：主体${c.actor}尚未由有限句法工具确证，候选只供复核，不作为NPC越权的确定结论`) }
          if (c.kind === 'player_speech') {
            const original = NarrativeTextScope.read(review.input).quotes.map((q) => OrdinaryProseTools.dialogue(review.input.substring(q.start + 1, q.end - 1)))
            const quotes = NarrativeTextScope.read(content).quotes.filter((q) => q.start < span.end && q.end > span.start)
            if (quotes.length > 0 && quotes.every((q) => original.indexOf(OrdinaryProseTools.dialogue(content.substring(q.start + 1, q.end - 1))) >= 0)) {
              if (attempt.excludedCandidates === undefined) { attempt.excludedCandidates = [] }
              attempt.excludedCandidates.push(`span=${span.id}：对白已由本轮用户原话明确提供，不作为新增玩家对白`)
              continue
            }
          }
        }
        const source = c.kind === 'source_conflict' && envelope.version !== 'ordinary-risks-v1' && review.baseline !== undefined ?
          OrdinaryProseTools.sources(review).find((s) => s.sourceId === c.sourceId && s.id === c.sourceSpanId) : undefined
        if (c.kind === 'source_conflict' ? source === undefined : c.sourceId !== undefined || c.sourceSpanId !== undefined) {
          throw new Error('来源冲突缺少实际资料原句或其他候选伪带来源')
        }
        const f = new OrdinaryProseFinding(); f.kind = c.kind; f.origin = 'model_candidate'
        if (actorStatus !== undefined) { f.actor = c.actor; f.actorStatus = actorStatus }
        f.start = span.start; f.end = span.end; f.quote = span.text; f.reason = c.reason
        if (other !== undefined) { f.otherStart = other.start; f.otherEnd = other.end; f.otherQuote = other.text }
        if (precise) {
          f.start = span.start + span.text.indexOf(c.predicate!); f.end = f.start + c.predicate!.length; f.quote = content.substring(f.start, f.end)
          f.otherStart = span.start + span.text.indexOf(c.otherPredicate!); f.otherEnd = f.otherStart + c.otherPredicate!.length; f.otherQuote = content.substring(f.otherStart, f.otherEnd)
        }
        if (source !== undefined) {
          f.sourceId = source.sourceId; f.sourceStart = source.start; f.sourceEnd = source.end; f.sourceQuote = source.text
        }
        grounded.push(f)
      }
      attempt.findings.push(...grounded)
      attempt.extraction = envelope.incomplete ? 'incomplete' : 'candidates_only'
      if (envelope.incomplete) { attempt.doubts.push('独立提取未覆盖完整正文') }
    } catch (_) { attempt.extraction = 'incomplete'; attempt.doubts.push('独立候选格式、原文定位或完成状态无效，未将部分结果当作完整核验') }
    return attempt
  }

  /** 单路合同也用于决定是否允许一次格式纠错，不替模型判断中文语义。 */
  static parseView(review: OrdinaryProseReview, content: string, part: OrdinaryRiskPart, index: number): OrdinaryProseAttempt {
    if (part === undefined || part === null || Array.isArray(part) || part.previous !== undefined ||
      typeof part.raw !== 'string' || typeof part.finishReason !== 'string' || !Number.isSafeInteger(part.requestCount) ||
      part.requestCount < 0 || part.requestCount > 1 || !Number.isInteger(index) || index < 0 || index > 2 ||
      (part.failure !== undefined && (part.raw !== '' || part.finishReason !== '')) || (part.failure === undefined && part.requestCount !== 1)) {
      throw new Error('单路请求明细无效')
    }
    const parsed = part.failure !== undefined ? OrdinaryProseTools.unavailable(review, content, part.failure) : index === 0 ?
      OrdinaryProseTools.parseAgency(review, content, part.raw, part.finishReason) : index === 1 ?
      OrdinaryProseTools.parseConsistency(review, content, part.raw, part.finishReason) : OrdinaryProseTools.parseFacts(review, content, part.raw, part.finishReason)
    parsed.requestCount = part.requestCount
    return parsed
  }

  /** 按保存版本重放：旧两路、v16三路；格式纠错保留首次原始记录且最多一次。 */
  private static parseParts(review: OrdinaryProseReview, content: string, raw: string, finishReason: string): OrdinaryProseAttempt {
    const result = new OrdinaryProseAttempt(); result.content = content; result.raw = raw; result.finishReason = finishReason
    result.protocol = ORDINARY_SPLIT_PROTOCOL; result.findings = OrdinaryProseTools.inspect(review, content)
    if (['ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) { result.expression = new ExpressionReview() }
    try {
      if (['ordinary-prose-v5', 'ordinary-prose-v6', 'ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || raw.length > (['ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 180000 : 80000) || finishReason !== 'stop') { throw new Error('分项协议或预算无效') }
      const parts = JSON.parse(raw) as OrdinaryRiskParts
      if (parts === null || Array.isArray(parts) || parts.version !== ORDINARY_SPLIT_PROTOCOL) { throw new Error('缺少分项版本') }
      const values = ['ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? [parts.agency, parts.consistency, parts.facts] : [parts.agency, parts.consistency]
      const labels = ['玩家权限', '场景一致性', '作者事实']
      let complete = 0; let unavailable = 0
      for (let index = 0; index < values.length; index++) {
        const part = values[index]
        if (part?.previous !== undefined) {
          if (['ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || part.previous.previous !== undefined || part.previous.failure !== undefined || part.previous.finishReason !== 'stop') { throw new Error('纠错链或首次完成状态无效') }
          const first = OrdinaryProseTools.parseView(review, content, part.previous, index)
          if (!OrdinaryProseTools.needsProtocolRepair(review, first, index)) { throw new Error('不能重复已完成的核验') }
          const latest = JSON.parse(JSON.stringify(part)) as OrdinaryRiskPart; latest.previous = undefined
          const last = OrdinaryProseTools.parseView(review, content, latest, index)
          if (index === 2 && ['ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) {
            result.expression = last.expression ?? new ExpressionReview()
            for (const finding of first.expression?.findings ?? []) {
              if (!result.expression.findings.some((old) => JSON.stringify(old) === JSON.stringify(finding))) { result.expression.findings.push(finding) }
            }
          }
          result.requestCount += first.requestCount + last.requestCount
          for (const parsed of [first, last]) {
            for (const f of parsed.findings.filter((item) => item.origin === 'model_candidate')) {
              if (!result.findings.some((old) => JSON.stringify(old) === JSON.stringify(f))) { result.findings.push(f) }
            }
          }
          if (last.extraction === 'candidates_only') { complete++ }
          if (last.extraction === 'unavailable') { unavailable++ }
          result.doubts.push(...last.doubts.map((d) => `${labels[index]}：${d}`))
          if (last.failure !== undefined && result.failure === undefined) { result.failure = last.failure }
          result.excludedCandidates = [...(result.excludedCandidates ?? []), `${labels[index]}：首次未完成原因及原始返回保留，格式纠错仅一次：${[...first.doubts, ['ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? first.expression?.diagnostic ?? '' : ''].filter((d) => d).join('；')}`,
            ...(last.excludedCandidates ?? []).map((d) => `${labels[index]}：${d}`)]
          continue
        }
        if (part === undefined || part === null || Array.isArray(part) || typeof part.raw !== 'string' ||
          typeof part.finishReason !== 'string' || !Number.isSafeInteger(part.requestCount) || part.requestCount < 0 || part.requestCount > 1 ||
          (part.failure !== undefined && (part.raw !== '' || part.finishReason !== '')) ||
          (part.failure === undefined && part.requestCount !== 1)) { throw new Error('分项明细无效') }
        result.requestCount += part.requestCount
        const structuredAgency = index === 0 && ['ordinary-prose-v6', 'ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0
        const structuredConsistency = index === 1 && ['ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0
        const structuredFacts = index === 2 && ['ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0
        const parsed = part.failure !== undefined ? OrdinaryProseTools.unavailable(review, content, part.failure) : structuredFacts ?
          OrdinaryProseTools.parseFacts(review, content, part.raw, part.finishReason) : structuredAgency ?
          OrdinaryProseTools.parseAgency(review, content, part.raw, part.finishReason) : structuredConsistency ? OrdinaryProseTools.parseConsistency(review, content, part.raw, part.finishReason) : OrdinaryProseTools.parse(review, content, part.raw, part.finishReason, 'ordinary-risks-v3')
        const candidates = parsed.findings.filter((f) => f.origin === 'model_candidate')
        if (index === 2 && ['ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) { result.expression = parsed.expression ?? new ExpressionReview() }
        // 在主体排除之前检查类型，防止错视图候选被工具过滤后伪装成完整的空结果。
        let permitted = part.failure !== undefined || structuredAgency || structuredConsistency || structuredFacts
        if (part.failure === undefined && !structuredAgency && !structuredConsistency && !structuredFacts) {
          try {
            const envelope = JSON.parse(part.raw) as OrdinaryRiskEnvelope
            permitted = Array.isArray(envelope?.candidates) && envelope.candidates.every((c) => c !== null && (index === 0 ?
              ['player_speech', 'player_action'].indexOf(c.kind) >= 0 : ['internal_conflict', 'source_conflict'].indexOf(c.kind) >= 0))
          } catch (_) { permitted = false }
        }
        if (!permitted) { result.doubts.push(`${labels[index]}：返回了另一视图的候选，本项未完成，未接纳部分模型候选`) }
        else { result.findings.push(...candidates) }
        if (parsed.extraction === 'candidates_only' && permitted) { complete++ }
        if (parsed.extraction === 'unavailable') { unavailable++ }
        for (const doubt of parsed.doubts) { result.doubts.push(`${labels[index]}：${doubt}`) }
        if (parsed.failure !== undefined && result.failure === undefined) { result.failure = parsed.failure }
        if (parsed.excludedCandidates !== undefined) {
          if (result.excludedCandidates === undefined) { result.excludedCandidates = [] }
          result.excludedCandidates.push(...parsed.excludedCandidates.map((c) => `${labels[index]}：${c}`))
        }
      }
      if (review.version === 'ordinary-prose-v17') {
        const agency = parts.agency
        const latest: OrdinaryRiskPart = { raw: agency.raw, finishReason: agency.finishReason, requestCount: agency.requestCount, failure: agency.failure }
        // 工具只发现排版上的归属歧义。已完整核对的同一句明确归为NPC，才移至审计备注。
        // 不移除显式玩家对白、人物事实冲突、未完成结果或模型仍判断不明的候选。
        if (OrdinaryProseTools.parseView(review, content, latest, 0).extraction === 'candidates_only') {
          const checks = (JSON.parse(agency.raw) as OrdinaryAgencyChecks).checks
          const spans = OrdinaryProseTools.spans(content)
          result.findings = result.findings.filter((f) => {
            if (f.origin !== 'tool' || f.kind !== 'dialogue_attribution') { return true }
            const span = spans.find((s) => s.start <= f.start && s.end >= f.end)
            const check = checks.find((c) => c.spanId === span?.id)
            if (check?.target !== 'npc' || check.verdict !== 'clear' || check.kind !== null ||
              ['non_assertion', 'asserted_fact'].indexOf(check.basis ?? '') < 0) { return true }
            result.excludedCandidates = [...(result.excludedCandidates ?? []), `独立问句归属复核 span=${span!.id}：模型结合完整上下文归为NPC，排版歧义不单独触发重写或丢弃上下文；${check.claim}；${check.reason}`]
            return false
          })
        }
      }
      if (['ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) {
        const agency = parts.agency
        const latest: OrdinaryRiskPart = { raw: agency.raw, finishReason: agency.finishReason, requestCount: agency.requestCount, failure: agency.failure }
        // 只消除这一段引号的弱归属歧义；独立玩家断言、事实冲突和未完成记录全部保留。
        if (OrdinaryProseTools.parseView(review, content, latest, 0).extraction === 'candidates_only') {
          const checks = (JSON.parse(agency.raw) as OrdinaryAgencyChecks).dialogueChecks ?? []
          const focus = OrdinaryProseTools.dialogueFocus(review, content)
          const spans = OrdinaryProseTools.spans(content)
          result.findings = result.findings.filter((f) => {
            if (f.origin !== 'tool' || f.kind !== 'dialogue_attribution') { return true }
            const dialogue = focus.find((d) => d.text === f.quote && d.spanIds.some((id) => {
              const span = spans.find((s) => s.id === id)
              return span !== undefined && span.start < f.end && span.end > f.start
            }))
            const check = checks.find((c) => c.id === dialogue?.id)
            if (check?.speaker !== 'npc') { return true }
            result.excludedCandidates = [...(result.excludedCandidates ?? []), `整段对白归属复核 dialogue=${dialogue!.id} spans=${dialogue!.spanIds.join(',')}：模型归为NPC ${check.actor}；不由句中断言对象推断说话人；${check.reason}`]
            return false
          })
        }
      }
      result.extraction = complete === values.length ? 'candidates_only' : unavailable === values.length ? 'unavailable' : 'incomplete'
    } catch (_) {
      result.extraction = 'incomplete'; result.findings = OrdinaryProseTools.inspect(review, content)
      result.doubts.push('分项核验协议无效，未视为已覆盖完整正文')
    }
    return result
  }

  /** 事实合同或表达覆盖漏项，均走同一条既有的一次协议补查；旧版保持原行为。 */
  static needsProtocolRepair(review: OrdinaryProseReview, attempt: OrdinaryProseAttempt, index: number): boolean {
    return attempt.extraction === 'incomplete' || (['ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && index === 2 &&
      attempt.extraction === 'candidates_only' && attempt.expression?.complete !== true)
  }

  /** 只放行纯语言勘误，或去除被核验标出的虚构玩家发言来源前缀，物件文字必须逐字保留。 */
  static localPatchAllowed(review: OrdinaryProseReview, attempt: OrdinaryProseAttempt, patch: ExpressionPatchResult): boolean {
    if (attempt.extraction !== 'candidates_only' || attempt.expression?.complete !== true) { return false }
    if (attempt.findings.length === 0) { return true }
    if (['ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0) { return false }
    return attempt.findings.every((finding) => finding.kind === 'player_action' && patch.edits.some((edit) => {
      if (edit.start < finding.start || edit.end > finding.end || !edit.after || !edit.before.endsWith(edit.after)) { return false }
      const removed = edit.before.substring(0, edit.before.length - edit.after.length)
      const owner = removed.startsWith('你') ? '你' : review.personaName.trim()
      if (!owner || !removed.startsWith(owner)) { return false }
      return /^(?:刚才|先前|之前|刚刚)?(?:说|提到|提过|说过|指出|指认)(?:过)?的$/.test(removed.substring(owner.length))
    }))
  }

  static hasRevisionCandidates(attempt: OrdinaryProseAttempt): boolean {
    return attempt.findings.length > 0 || (attempt.expression?.findings.length ?? 0) > 0
  }

  static finish(review: OrdinaryProseReview): void {
    const last = review.attempts[review.attempts.length - 1]
    review.status = last.findings.length > 0 ? 'needs_review' : last.extraction === 'candidates_only' ? 'no_findings' : 'incomplete'
    const riskWarning = review.baseline === undefined ? '正文仍有待核对的玩家权限或一致性候选，已保留核验记录' :
      '正文仍有待核对的玩家权限、场景来源或一致性候选，已保留核验记录'
    review.warning = review.status === 'needs_review' ? riskWarning :
      review.status === 'incomplete' ? '独立正文核验未完成，回复已保留，尚不能确认质量' : ''
    if (['ordinary-prose-v4', 'ordinary-prose-v5', 'ordinary-prose-v6', 'ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && last.failure !== undefined) {
      const failure = last.failure
      const detail = failure.finishReason === 'length' ? '核验预算耗尽' : failure.kind === 'network' ? '核验网络请求失败' :
        failure.kind === 'http' ? `核验服务返回HTTP ${failure.httpStatus ?? 0}` : failure.kind === 'empty_content' ? '核验服务返回空内容' :
        failure.kind === 'invalid_json' ? '核验服务未返回有效JSON' : failure.kind === 'cancelled' ? '核验已取消' : '核验请求未完成'
      review.warning += `；${detail}`
    }
    if (review.repairFailed) { review.warning = '正文修订请求未完成，保留原回复及待核对记录' }
    if (['ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 && last.expression !== undefined) {
      const expressionWarning = !last.expression.complete ? '表达核对未完成' : last.expression.findings.length > 0 ? '正文仍有表达待改进，已保留诊断' : ''
      if (expressionWarning) { review.warning += `${review.warning ? '；' : ''}${expressionWarning}` }
    }
  }

  static unavailable(review: OrdinaryProseReview, content: string, failure?: AiFailureDiagnostic): OrdinaryProseAttempt {
    const attempt = new OrdinaryProseAttempt(); attempt.content = content; attempt.findings = OrdinaryProseTools.inspect(review, content)
    if (failure !== undefined) {
      const safe = new AiFailureDiagnostic()
      safe.kind = ['configuration', 'network', 'cancelled', 'http', 'context_length', 'invalid_json', 'empty_content', 'unknown'].indexOf(failure.kind) >= 0 ? failure.kind : 'unknown'
      safe.httpStatus = Number.isSafeInteger(failure.httpStatus) && failure.httpStatus! >= 100 && failure.httpStatus! <= 599 ? failure.httpStatus : null
      safe.finishReason = ['', 'stop', 'length', 'content_filter', 'tool_calls', 'unknown'].indexOf(failure.finishReason) >= 0 ? failure.finishReason : 'unknown'
      safe.reasoningCharacters = Number.isSafeInteger(failure.reasoningCharacters) && failure.reasoningCharacters >= 0 ? failure.reasoningCharacters : 0
      attempt.failure = safe
    }
    attempt.doubts.push('独立正文风险提取未完成，未裁剪或丢弃原回复')
    return attempt
  }

  /** 保存前重放格式和原文定位，不信任调用方传来的通过状态、引文或候选偏移。 */
  static validate(review: OrdinaryProseReview, content: string): void {
    if (['ordinary-prose-v1', 'ordinary-prose-v2', 'ordinary-prose-v3', 'ordinary-prose-v4', 'ordinary-prose-v5', 'ordinary-prose-v6', 'ordinary-prose-v7', 'ordinary-prose-v8', 'ordinary-prose-v9', 'ordinary-prose-v10', 'ordinary-prose-v11', 'ordinary-prose-v12', 'ordinary-prose-v13', 'ordinary-prose-v14', 'ordinary-prose-v15', 'ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) < 0 || !Array.isArray(review.attempts) || review.attempts.length < 1 || review.attempts.length > (['ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 3 : 2) ||
      typeof review.repairFailed !== 'boolean' || review.attempts[review.attempts.length - 1].content !== content ||
      (review.repairFailed && (review.attempts.length !== 1 || !OrdinaryProseTools.hasRevisionCandidates(review.attempts[0]))) || (review.attempts.length >= 2 && !OrdinaryProseTools.hasRevisionCandidates(review.attempts[0]))) {
      throw new Error('普通正文核验记录与实际回复不一致')
    }
    if (['ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0) {
      if (!validExpressionBounds(review.replyRange)) { throw new Error('局部勘误字数范围无效') }
      if (review.attempts.length === 3) {
        const previous = review.attempts[1]; const proof = review.expressionPatch
        if (proof === undefined || proof === null || proof.fromAttempt !== 1 || previous.extraction !== 'candidates_only' ||
          !Array.isArray(previous.findings) || previous.expression?.complete !== true) {
          throw new Error('第三次核验缺少完整无事实候选的局部勘误前稿')
        }
        const patch = buildExpressionPatch(previous.content, previous.expression.findings, review.replyRange)
        if (patch === undefined || !OrdinaryProseTools.localPatchAllowed(review, previous, patch) || JSON.stringify(patch.edits) !== JSON.stringify(proof.edits) || patch.content !== review.attempts[2].content) {
          throw new Error('局部勘误不能从前稿实际候选重放')
        }
      } else if (review.expressionPatch !== undefined) { throw new Error('局部勘误证据与核验次数不符') }
    } else if (review.expressionPatch !== undefined || review.replyRange !== undefined) { throw new Error('旧版不能伪带局部勘误证据') }
    for (const attempt of review.attempts) {
      if (typeof attempt.content !== 'string' || attempt.content.length === 0 || typeof attempt.raw !== 'string' ||
        !Number.isSafeInteger(attempt.requestCount) || attempt.requestCount < 0 || attempt.requestCount > (attempt.protocol === ORDINARY_SPLIT_PROTOCOL ? (['ordinary-prose-v16', 'ordinary-prose-v17', 'ordinary-prose-v18', 'ordinary-prose-v19', 'ordinary-prose-v20', 'ordinary-prose-v21', 'ordinary-prose-v22', 'ordinary-prose-v23', 'ordinary-prose-v24', 'ordinary-prose-v25'].indexOf(review.version) >= 0 ? 6 : 2) : 1)) { throw new Error('普通正文核验明细无效') }
      const replay = attempt.protocol === ORDINARY_SPLIT_PROTOCOL ? OrdinaryProseTools.parse(review, attempt.content, attempt.raw, attempt.finishReason, attempt.protocol) :
        attempt.extraction === 'unavailable' ? OrdinaryProseTools.unavailable(review, attempt.content, attempt.failure) :
        OrdinaryProseTools.parse(review, attempt.content, attempt.raw, attempt.finishReason, attempt.protocol)
      if (attempt.protocol === ORDINARY_SPLIT_PROTOCOL && replay.requestCount !== attempt.requestCount) { throw new Error('分项实际请求计数被修改') }
      replay.requestCount = attempt.requestCount
      if (JSON.stringify(replay) !== JSON.stringify(attempt)) { throw new Error('普通正文候选无法从原文重放') }
    }
    const replay = JSON.parse(JSON.stringify(review)) as OrdinaryProseReview
    OrdinaryProseTools.finish(replay)
    if (replay.status !== review.status || replay.warning !== review.warning) { throw new Error('普通正文核验状态被修改') }
  }

  private static playerSpeechAttribution(text: string, names: string[]): boolean {
    const subject = names.find((n) => text.startsWith(n))
    return subject !== undefined && /^(?:又|便|接着|继续|低声|轻声|小声|忍不住|不由得|终于|随即|直接|反过来|还)?(?:问道|问|说着|说道|说|追问|反问|答道|回答|答|喊道|喊|嘀咕|补充)[：:\s]*$/.test(text.substring(subject.length))
  }
  private static dialogue(text: string): string { return text.replace(/\s/g, '').replace(/[。！？!?]+$/, '') }
}
