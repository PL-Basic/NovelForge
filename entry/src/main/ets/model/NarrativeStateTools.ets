import { NarrativeFact } from './NarrativeFact'
import { NarrativeContextPacket, NarrativeFrameFact, NarrativeStateFrame, NarrativeInputEvidence, NarrativeParticipantBinding } from './NarrativeScene'

/** 只投影已通过时间、来源和角色权限检索的事实；不解析模型正文来确认状态。 */
export class NarrativeStateTools {
  static create(packet: NarrativeContextPacket): NarrativeStateFrame {
    const frame = new NarrativeStateFrame()
    frame.conversationId = packet.token.conversationId; frame.branchVersion = packet.token.version
    frame.sceneId = packet.sceneId; frame.storyTime = packet.token.storyTime
    frame.actorId = packet.actorId; frame.userId = packet.userId; frame.locationName = packet.locationName
    frame.participants = packet.participants.map((p) => new NarrativeParticipantBinding(p.objectId, p.canonicalName))
    if (packet.inputEvidence !== null) {
      const e = packet.inputEvidence; frame.inputEvidence = new NarrativeInputEvidence(e.messageId, e.revision, e.text)
    }
    return frame
  }

  static add(frame: NarrativeStateFrame, fact: NarrativeFact, access: 'truth' | 'witnessed' | 'told' | 'inferred' | 'belief'): void {
    if (!fact.confirmed || fact.status !== 'active' || frame.storyTime === null || fact.validFrom === null ||
      fact.validFrom > frame.storyTime || (fact.validTo !== null && frame.storyTime >= fact.validTo)) {
      throw new Error('当前状态投影拒绝未确认、未知或过期事实')
    }
    if ((fact.kind === 'belief') !== (access === 'belief')) { throw new Error('事实与信念不能互换') }
    if (frame.facts.some((f) => f.factId === fact.id && f.access === access)) { return }
    if (frame.facts.length >= 64) { frame.truncated = true; return }
    const row = new NarrativeFrameFact()
    row.factId = fact.id; row.subjectId = fact.subjectId; row.predicate = fact.predicate; row.value = fact.value
    row.objectId = fact.objectId; row.layer = fact.kind; row.validFrom = fact.validFrom; row.validTo = fact.validTo
    row.access = access; frame.facts.push(row)
  }

  static copy(frame: NarrativeStateFrame): NarrativeStateFrame {
    return JSON.parse(JSON.stringify(frame)) as NarrativeStateFrame
  }

  static validate(packet: NarrativeContextPacket, frame: NarrativeStateFrame): void {
    const base = NarrativeStateTools.create(packet)
    base.facts = frame.facts; base.truncated = frame.truncated
    if (frame.version !== 'state-frame-v1' || JSON.stringify(frame) !== JSON.stringify(base)) {
      throw new Error('当前状态投影与本轮身份、时间或用户消息不一致')
    }
    if (frame.facts.length > 64 || typeof frame.truncated !== 'boolean') { throw new Error('状态投影预算无效') }
    for (const fact of frame.facts) {
      const sources = fact.access === 'belief' ? packet.beliefIds : packet.factIds
      if (sources.indexOf(fact.factId) < 0 || frame.storyTime === null || fact.validFrom === null ||
        !Number.isSafeInteger(fact.factId) || !Number.isSafeInteger(fact.subjectId) ||
        fact.validFrom > frame.storyTime || (fact.validTo !== null && frame.storyTime >= fact.validTo) ||
        ['truth', 'witnessed', 'told', 'inferred', 'belief'].indexOf(fact.access) < 0 ||
        (fact.layer === 'belief') !== (fact.access === 'belief')) { throw new Error('状态投影事实来源或时间无效') }
    }
  }

  static prompt(packet: NarrativeContextPacket): string {
    const frame = packet.currentState
    if (frame === null) { return '' }
    NarrativeStateTools.validate(packet, frame)
    return `BEGIN_CURRENT_STATE_FRAME\n${JSON.stringify(frame)}\nEND_CURRENT_STATE_FRAME\n上述是本轮已确认场景快照，不是剧情正文。${packet.automaticStates.length > 0 ? "有出处的游玩线变化见CURRENT_TIMELINE_CONTEXT，已被替代的旧属性已从facts排除。" : ""}participants列出已确认的在场人物。事实按subjectId归属，以storyTime和validFrom/validTo判断当前状态，旧对白不能覆盖当前事实。belief/inferred是信念或推测，told是听闻。用ID区分同名人物，未知的历史事实不补写。${frame.truncated ? '快照超过预算，不能将未列出的事实视为不存在，仍须核对完整资料。' : ''}`
  }
}
