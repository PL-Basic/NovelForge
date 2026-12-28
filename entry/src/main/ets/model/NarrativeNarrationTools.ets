import { NarrativeContextPacket, NarrativeNarrationScope } from './NarrativeScene'
import { NarrativeTextScope } from './NarrativeTextScope'

/** 有限句式的断言候选，不把抽取到的词句自动确认为故事事实。 */
export class NarrativeMentalClaim {
  subjectId: number | null = null
  quote: string = ''
  start: number = 0
  end: number = 0
  mode: 'assertion' | 'appearance' = 'assertion'
  historical: boolean = false
}

export class NarrativeNarrationCandidates {
  claims: NarrativeMentalClaim[] = []
  doubts: string[] = []
}

/** 参数定位交给工具；以后可用独立提取器增加候选，仍由ID/范围合同核对。
 * 只解析规范名句首和同段唯一主语后的他/她，不强行推断性别或同名身份。
 */
export class NarrativeNarrationTools {
  static scope(packet: NarrativeContextPacket): NarrativeNarrationScope {
    const scope = new NarrativeNarrationScope(); scope.sceneId = packet.sceneId
    scope.actorId = packet.actorId; scope.userId = packet.userId
    scope.internalActorIds = packet.actorId === null ?
      packet.participants.filter((p) => p.objectId !== packet.userId).map((p) => p.objectId) :
      packet.actorId === packet.userId ? [] : [packet.actorId]
    return scope
  }

  static forbidden(packet: NarrativeContextPacket, claims: NarrativeMentalClaim[]): NarrativeMentalClaim[] {
    const scope = NarrativeNarrationTools.scope(packet)
    const userClaims = packet.inputEvidence === null ? [] : NarrativeNarrationTools.extract(packet, packet.inputEvidence.text).claims
    return claims.filter((claim) => claim.mode === 'assertion' && claim.subjectId !== null &&
      scope.internalActorIds.indexOf(claim.subjectId) < 0 &&
      !(claim.subjectId === packet.userId && userClaims.some((source) => source.subjectId === claim.subjectId &&
        source.mode === 'assertion' && source.historical === claim.historical && source.quote === claim.quote)))
  }

  static extract(packet: NarrativeContextPacket, content: string): NarrativeNarrationCandidates {
    const result = new NarrativeNarrationCandidates()
    const scope = NarrativeTextScope.read(content)
    let antecedent: number | null = null; let previousEnd = 0; let pronoun = ''; let quoteIndex = 0
    const names = packet.participants.map((p) => p.canonicalName).filter((name: string, index: number, all: string[]) => name.length > 0 && all.indexOf(name) === index)
    for (const clause of scope.clauses) {
      if (content.substring(previousEnd, clause.start).indexOf('\n') >= 0) { antecedent = null; pronoun = '' }
      previousEnd = clause.end
      // 完整对白不能建立旁白主语，也不能把第一人称台词当心理断言。
      let plain = ''; let offsets: number[] = []
      for (let index = clause.start; index < clause.end; index++) {
        while (quoteIndex < scope.quotes.length && index >= scope.quotes[quoteIndex].end) { quoteIndex++ }
        if (quoteIndex < scope.quotes.length && index >= scope.quotes[quoteIndex].start && index < scope.quotes[quoteIndex].end) {
          plain += ' '; offsets.push(index); continue
        }
        plain += content.charAt(index); offsets.push(index)
      }
      plain = plain.replace(/^\s+/, (prefix: string): string => { offsets = offsets.slice(prefix.length); return '' })
      if (plain.trim().length === 0) { continue }
      const mentioned = names.filter((name: string) => plain.indexOf(name) >= 0)
      const leading = names.filter((name: string) => plain.startsWith(name))
      let explicit: number | null = null
      if (leading.length === 1) {
        const bindings = packet.participants.filter((p) => p.canonicalName === leading[0])
        if (bindings.length === 1) { explicit = bindings[0].objectId }
      }
      // 多个可能主语、同名或所有格不建立可复用的代词锚点。
      if (mentioned.length > 1 || (leading.length > 0 && explicit === null) ||
        (leading.length === 1 && plain.startsWith(`${leading[0]}的`))) { antecedent = null; pronoun = '' }
      else if (explicit !== null && !plain.startsWith(`${leading[0]}的`)) { antecedent = explicit; pronoun = '' }
      const subjectText = plain.replace(/^(?:(?:这一点|这件事|对此|其实|所以)\s*)?/, '')
      if (/^[他她]/.test(subjectText)) {
        const current = subjectText.charAt(0)
        if (pronoun.length > 0 && pronoun !== current) { antecedent = null }
        pronoun = current
      }
      let subject: number | null = null; let subjectLength = 0
      const named = names.filter((name: string) => subjectText.startsWith(name))
      if (named.length === 1) {
        const bindings = packet.participants.filter((p) => p.canonicalName === named[0])
        if (bindings.length === 1) { subject = bindings[0].objectId }
        subjectLength = named[0].length
      } else if (named.length > 1) { subjectLength = Math.max(...named.map((name: string) => name.length)) }
      else if (/^[他她]/.test(subjectText)) { subject = antecedent; subjectLength = 1 }
      // 我/你在旁白的含义由人称配置负责；此工具不自行绑定。
      if (/^[我你]/.test(subjectText)) { continue }
      if (subjectLength === 0) { continue }
      const rest = subjectText.substring(subjectLength)
      const mental = /^(?:也|早就|早已|一直|已经|仍然|仍|并不|并未|不|没有|没|很|十分|完全|只|突然|终于|再次|又|心里|心中|内心|的心里|的心中|的内心|像是|似乎|仿佛|看起来|看上去|好像){0,3}(?:知道|清楚|明白|意识到|记得|想起|心想|打算|决定|确信|相信|希望|害怕|担心)/.exec(rest)
      if (mental === null) { continue }
      if (clause.qualifier === 'conditional') { continue }
      const claim = new NarrativeMentalClaim(); claim.subjectId = subject
      claim.start = offsets[0]; claim.end = clause.end; claim.quote = content.substring(claim.start, claim.end)
      claim.historical = clause.qualifier === 'historical'
      claim.mode = /(?:像是|似乎|仿佛|看起来|看上去|好像)/.test(mental[0]) ? 'appearance' : 'assertion'
      result.claims.push(claim)
      if (subject === null && result.doubts.length < 16) { result.doubts.push(`心理/知识候选主体未能唯一定位：${claim.start}-${claim.end}`) }
    }
    return result
  }
}
