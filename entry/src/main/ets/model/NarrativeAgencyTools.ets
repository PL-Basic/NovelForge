import { NarrativeContextPacket } from './NarrativeScene'
import { NarrativeTextScope } from './NarrativeTextScope'

export type NarrativeAgencyPerspective = 'first' | 'second' | 'third'

/** 工具候选不是已确认剧情状态；所有位置均为原文UTF-16偏移。 */
export class NarrativeActionCandidate {
  subjectId: number = 0
  start: number = 0
  end: number = 0
  quote: string = ''
  predicate: string = ''
  mode: 'performed' | 'pending' | 'uncertain' = 'performed'
  sourceStart: number | null = null
  sourceEnd: number | null = null
}

export class NarrativeAgencyAudit {
  version: string = 'agency-tools-v1'
  perspective: NarrativeAgencyPerspective = 'third'
  enabled: boolean = true
  candidates: NarrativeActionCandidate[] = []
  doubts: string[] = []
}

/** 有限中文句法定位器。后续独立提取器可提供更广候选，仍须精确原文和ID核对。
 * 本版覆盖句首明确主语，以及等/待/在...后配合已发生后件的时间从句。
 * 不把老师的邀请、等待、条件、回忆或旧AI回复转换为玩家许可。
 */
export class NarrativeAgencyTools {
  static audit(packet: NarrativeContextPacket, content: string, perspective: NarrativeAgencyPerspective,
    enabled: boolean = true): NarrativeAgencyAudit {
    const audit = new NarrativeAgencyAudit(); audit.perspective = perspective; audit.enabled = enabled
    if (!enabled || packet.userId === null || packet.actorId === packet.userId || packet.inputEvidence === null) { return audit }
    const source = NarrativeAgencyTools.extract(packet, packet.inputEvidence.text)
    const output = NarrativeAgencyTools.extract(packet, content)
    for (const action of output) {
      const permission = source.find((item) => item.mode === 'performed' && item.predicate === action.predicate)
      if (permission !== undefined) { action.sourceStart = permission.start; action.sourceEnd = permission.end }
      if (action.mode === 'uncertain' && audit.doubts.length < 16) {
        audit.doubts.push(`用户动作时间从句未能确定已完成或仍待执行：${action.start}-${action.end}`)
      }
    }
    if (output.length > 64) { audit.doubts.push('行动候选超过64条，仅保存前64条；完整正文仍须核对') }
    audit.candidates = output.slice(0, 64)
    return audit
  }

  static unauthorized(packet: NarrativeContextPacket, content: string, audit: NarrativeAgencyAudit): NarrativeActionCandidate[] {
    if (!audit.enabled || packet.userId === null || packet.actorId === packet.userId || packet.inputEvidence === null) { return [] }
    // 核对全部候选，不能因持久化明细上限放行后部错误。
    const source = NarrativeAgencyTools.extract(packet, packet.inputEvidence.text)
    return NarrativeAgencyTools.extract(packet, content).filter((action) => action.mode === 'performed' &&
      !source.some((permission) => permission.mode === 'performed' && permission.predicate === action.predicate))
  }

  private static extract(packet: NarrativeContextPacket, content: string): NarrativeActionCandidate[] {
    const result: NarrativeActionCandidate[] = []; const scope = NarrativeTextScope.read(content)
    // 人称设置是显示方式，不是行动权限；换配置不能让旁白的我/你绕过同一用户ID。
    const names = ['我', '你']
    const user = packet.participants.find((p) => p.objectId === packet.userId)
    if (user !== undefined && packet.participants.filter((p) => p.canonicalName === user.canonicalName).length === 1) {
      names.push(user.canonicalName)
    }
    for (let index = 0; index < scope.clauses.length; index++) {
      const clause = scope.clauses[index]
      if (clause.qualifier !== 'direct' || /[?？]/.test(content.charAt(clause.end)) || /(?:吗|么|吧)$/.test(clause.text)) { continue }
      const prefix = /^(?:随后|接着|于是|随即|然后|这时|此时)?\s*[（(]?/.exec(clause.text)?.[0] ?? ''
      let localStart = prefix.length; let text = clause.text.substring(localStart)
      let temporal = false
      const wrapper = /^(?:等到|等|待|在)/.exec(text)
      if (wrapper !== null) { temporal = true; localStart += wrapper[0].length; text = text.substring(wrapper[0].length) }
      const name = names.find((value: string) => value.length > 0 && text.startsWith(value))
      if (name === undefined || NarrativeAgencyTools.inQuote(scope, clause.start + localStart)) { continue }
      let predicate = text.substring(name.length)
      if (temporal) { predicate = predicate.replace(/(?:之后|以后|后|时|的时候)$/, '') }
      if (!NarrativeAgencyTools.isAction(predicate)) { continue }
      let mode: 'performed' | 'pending' | 'uncertain' = 'performed'
      if (temporal) {
        if (/(?:之前|以前|前)$/.test(predicate)) { continue }
        // 在...必须有后/时，否则可能是地点介词或正在等待。
        if (wrapper?.[0] === '在' && !/(?:之后|以后|后|时|的时候)$/.test(text)) { continue }
        const next = scope.clauses[index + 1]
        const sameSentence = next !== undefined && /^[，,]\s*$/.test(content.substring(clause.end, next.start))
        let continuation = next?.text ?? ''
        if (next !== undefined) {
          for (const span of scope.quotes) {
            if (span.start >= next.start && span.end <= next.end) {
              const left = span.start - next.start; const right = span.end - next.start
              continuation = continuation.substring(0, left) + ' '.repeat(right - left) + continuation.substring(right)
            }
          }
        }
        if (!sameSentence) { mode = 'uncertain' }
        else if (next.qualifier !== 'direct' || /[?？]/.test(content.charAt(next.end))) { mode = 'pending' }
        else { mode = NarrativeAgencyTools.continuationMode(packet, continuation) }
      }
      const candidate = new NarrativeActionCandidate(); candidate.subjectId = packet.userId ?? 0
      candidate.start = clause.start + localStart; candidate.end = candidate.start + name.length + predicate.length
      candidate.quote = content.substring(candidate.start, candidate.end)
      candidate.predicate = predicate.replace(/\s/g, ''); candidate.mode = mode; result.push(candidate)
    }
    return result
  }

  private static inQuote(scope: NarrativeTextScope, position: number): boolean {
    return scope.quotes.some((span) => position >= span.start && position < span.end)
  }

  private static continuationMode(packet: NarrativeContextPacket, text: string): 'performed' | 'pending' | 'uncertain' {
    const subjects = [...packet.participants.map((p) => p.canonicalName), '他', '她', '我', '你']
      .filter((name: string) => name.length > 0).sort((a: string, b: string) => b.length - a.length)
    const subject = subjects.find((name: string) => text.startsWith(name))
    if (subject === undefined) { return 'uncertain' }
    const predicate = text.substring(subject.length).trimStart()
    // 时态词只在谓语位置解释；“机会”等宾语中的会不能把已发生动作误判成未来。
    const future = /^(?:会|将要|可以|可能|准备|打算|再)/
    if (future.test(predicate)) { return 'pending' }
    const marker = /^(?:才|便|随即|已经)/.exec(predicate)
    if (marker === null) { return 'uncertain' }
    const action = predicate.substring(marker[0].length).trimStart()
    if (future.test(action)) { return 'pending' }
    // 将既可能表示将来，也可能是处置介词，工具不擅自裁定。
    if (action.startsWith('将')) { return 'uncertain' }
    return action.length > 0 ? 'performed' : 'uncertain'
  }

  private static isAction(predicate: string): boolean {
    return /^(?:依言|便|就|又|随即|已经|慢慢|轻轻)?(?:摇了摇头|点了点头|摇头|点头|抬起|举起|低头|俯身|转身|跟进|跟着|走近|走进|走出|走到|飞到|伸手|拿起|打开|放下|决定|答应|回答|答了|说了|说是|说不|说着|说道|说：|说:|告诉|报出|指给|应了|应声|知道|意识到|觉得|感到|心想|明白|把)/.test(predicate)
  }
}
