import { CharacterState } from '../model/CharacterState'
import { StoryEntity, StoryEntityType } from '../model/StoryEntity'

/** 只读 RDB 接缝。模型不持有连接，也不产生 SQL 或直接写库。 */
export interface StoryEvidenceRepository {
  listEntities(storyId: string, type: StoryEntityType): Promise<StoryEntity[]>
  listCharacterStates(storyId: string, includeDrafts: boolean): Promise<CharacterState[]>
}

export interface SourceUnit {
  id: number
  start: number
  end: number
  text: string
}

/** 工具内部使用稳定原文单元编号，不重写整份人物档案。 */
export interface CharacterEvidenceCall {
  name: string
  first: number
  last: number
}

export interface StoryTimeHint {
  text: string
  start: number
  end: number
}

export interface CharacterEvidence {
  sourceId: string
  sourceSequence: number
  start: number
  end: number
  quote: string
  name: string
  characterIds: number[]
  resolution: 'matched' | 'ambiguous' | 'new'
  atTime: number | null
  timeHints: StoryTimeHint[]
  stateIds: number[]
  needsTimeReview: boolean
  hasStateConflict: boolean
}

/** 姓名字面命中仍是候选；重叠名字和同名身份必须保留给确认流程。 */
export interface KnownCharacterMatch {
  nameStart: number
  nameEnd: number
  hasOverlappingName: boolean
  evidence: CharacterEvidence
}

/** 本地确定性工具：切原文、查身份、查状态、校验依据；只返回待确认材料。 */
export class StoryEvidenceTools {
  private readonly sourceId: string
  private readonly sourceSequence: number
  private readonly text: string
  private readonly characters: StoryEntity[]
  private readonly states: CharacterState[]
  private readonly units: SourceUnit[]
  private readonly characterIdsByName: Map<string, number[]> = new Map<string, number[]>()

  constructor(storyId: string, sourceId: string, sourceSequence: number, text: string,
    characters: StoryEntity[], states: CharacterState[]) {
    if (storyId.trim().length === 0 || sourceId.trim().length === 0 ||
      !Number.isSafeInteger(sourceSequence) || sourceSequence < 0) {
      throw new Error('原文来源信息无效')
    }
    this.sourceId = sourceId
    this.sourceSequence = sourceSequence
    this.text = text
    // 复制最小快照，避免调用方更改数组/对象后使一次任务的身份发生漂移。
    this.characters = characters.filter((item: StoryEntity) => item.storyId === storyId && item.type === 'character')
      .map((item: StoryEntity) => new StoryEntity(item.id, item.storyId, item.type, item.name, '', item.updatedAt))
    this.states = states.filter((item: CharacterState) => item.storyId === storyId && item.isConfirmed)
      .map((item: CharacterState) => new CharacterState(item.id, item.storyId, item.characterId, item.alias,
        item.stateName, item.description, item.validFrom, item.validTo, item.sourceSequence,
        item.isConfirmed, item.createdAt, item.updatedAt))
    this.units = this.splitSource(text)
    const aliasesByCharacter = new Map<number, string[]>()
    for (const state of this.states) {
      const aliases = aliasesByCharacter.get(state.characterId) ?? []
      aliases.push(state.alias)
      aliasesByCharacter.set(state.characterId, aliases)
    }
    for (const character of this.characters) {
      this.indexCharacterName(character.name, character.id)
      for (const alias of aliasesByCharacter.get(character.id) ?? []) {
        this.indexCharacterName(alias, character.id)
      }
    }
  }

  static async load(repository: StoryEvidenceRepository, storyId: string, sourceId: string,
    sourceSequence: number, text: string): Promise<StoryEvidenceTools> {
    const characters = await repository.listEntities(storyId, 'character')
    const states = await repository.listCharacterStates(storyId, false)
    return new StoryEvidenceTools(storyId, sourceId, sourceSequence, text, characters, states)
  }

  /** start/end 是当前来源片段的 UTF-16 偏移，不冒充 TXT 字节偏移或故事时间。 */
  sourceUnits(): SourceUnit[] {
    return this.units.map((unit: SourceUnit): SourceUnit => {
      return { id: unit.id, start: unit.start, end: unit.end, text: unit.text }
    })
  }

  readSource(first: number, last: number): string {
    this.validateRange(first, last)
    return this.text.substring(this.units[first].start, this.units[last].end)
  }

  /** 只抓取有原文依据的时间线索，不把“次日”等相对时间擅自换算成日期。 */
  timeHints(first: number, last: number): StoryTimeHint[] {
    const quote = this.readSource(first, last)
    const offset = this.units[first].start
    const pattern = /[零〇一二三四五六七八九十百千万两\d]+[年月日天时分](?:之前|之后|以前|以后|前|后)|次日|翌日|昨日|今日|明日|当天|当晚|清晨|中午|傍晚|黄昏|深夜|第?[零〇一二三四五六七八九十百千万两\d]+[年月日天时分]/g
    const hints: StoryTimeHint[] = []
    let match = pattern.exec(quote)
    while (match !== null) {
      hints.push({ text: match[0], start: offset + match.index, end: offset + match.index + match[0].length })
      match = pattern.exec(quote)
    }
    return hints
  }

  /** 曾用名回指稳定 ID；同名/别名冲突返回多个候选，禁止模糊匹配或自动合并。 */
  resolveCharacter(name: string): number[] {
    const normalized = name.trim()
    if (normalized.length === 0 || normalized.length > 40) {
      throw new Error('人物名称无效')
    }
    return (this.characterIdsByName.get(normalized) ?? []).slice()
  }

  /** 全片段扫描独立于模型窗口，保留尾部和跨 256 字单元的人名，不需要模型重报旧名。 */
  findKnownCharacterMatches(atTime: number | null = null): KnownCharacterMatch[] {
    this.validateTime(atTime)
    const matches: KnownCharacterMatch[] = []
    for (const name of this.characterIdsByName.keys()) {
      let position = this.text.indexOf(name)
      while (position >= 0) {
        const end = position + name.length
        const first = this.units.findIndex((unit: SourceUnit) => unit.end > position)
        const last = this.units.findIndex((unit: SourceUnit) => unit.end >= end)
        const evidence = this.evidenceAroundName(name, first, last, 0, this.units.length - 1, atTime)
        matches.push({ nameStart: position, nameEnd: end, hasOverlappingName: false, evidence: evidence })
        position = this.text.indexOf(name, position + 1)
      }
    }
    matches.sort((a: KnownCharacterMatch, b: KnownCharacterMatch): number =>
      a.nameStart - b.nameStart || b.nameEnd - a.nameEnd)
    for (let index = 0; index < matches.length; index++) {
      for (let next = index + 1; next < matches.length && matches[next].nameStart < matches[index].nameEnd; next++) {
        matches[index].hasOverlappingName = true
        matches[next].hasOverlappingName = true
      }
    }
    return matches
  }

  private indexCharacterName(name: string, characterId: number): void {
    if (name.length === 0 || name.length > 40) { return }
    const ids = this.characterIdsByName.get(name) ?? []
    if (ids.indexOf(characterId) < 0) { ids.push(characterId) }
    this.characterIdsByName.set(name, ids)
  }

  private evidenceAroundName(name: string, first: number, last: number, windowFirst: number,
    windowLast: number, atTime: number | null): CharacterEvidence {
    let quoteFirst = Math.max(windowFirst, first - 1)
    let quoteLast = Math.min(windowLast, last + 1)
    // 代理对可使单元略超 256 个 UTF-16 字符；不让邻句把有效姓名证据挤出读取预算。
    if (this.units[quoteLast].end - this.units[quoteFirst].start > 1024) {
      quoteFirst = first
      quoteLast = last
    }
    return this.prepareCharacterEvidence({ name: name, first: quoteFirst, last: quoteLast }, atTime)
  }

  /** 姓名出现位置由工具精确定位，连同邻近原文一起返回，模型无需猜编号。 */
  findCharacterEvidence(name: string, first: number, last: number,
    atTime: number | null = null): CharacterEvidence[] {
    this.validateRange(first, last, 32, 4096)
    const normalized = name.trim()
    this.resolveCharacter(normalized)
    this.validateTime(atTime)
    const end = this.units[last].end
    const result: CharacterEvidence[] = []
    let position = this.text.indexOf(normalized, this.units[first].start)
    while (position >= 0 && position + normalized.length <= end) {
      const foundFirst = this.units.findIndex((unit: SourceUnit) => unit.end > position)
      const foundLast = this.units.findIndex((unit: SourceUnit) => unit.end >= position + normalized.length)
      const evidence = this.evidenceAroundName(normalized, foundFirst, foundLast, first, last, atTime)
      if (!result.some((item: CharacterEvidence) => item.start === evidence.start && item.end === evidence.end)) {
        result.push(evidence)
      }
      position = this.text.indexOf(normalized, position + normalized.length)
    }
    if (result.length === 0) {
      throw new Error('人物名未出现在本次原文窗口中')
    }
    return result
  }

  /** 时间由宿主确认。缺失时返回所有版本，不把片段序号或现实时间当作剧情时间。 */
  stateIdsAt(characterId: number, atTime: number | null): number[] {
    this.validateTime(atTime)
    if (!this.characters.some((character: StoryEntity) => character.id === characterId)) {
      throw new Error('人物不属于当前故事')
    }
    return this.states.filter((state: CharacterState) => state.characterId === characterId &&
      (atTime === null || (state.validFrom <= atTime && (state.validTo === 0 || state.validTo >= atTime))))
      .map((state: CharacterState) => state.id)
  }

  /** 模型产物经过来源校验才成为候选；此方法从不写入或确认人物状态。 */
  prepareCharacterEvidence(call: CharacterEvidenceCall, atTime: number | null = null): CharacterEvidence {
    const quote = this.readSource(call.first, call.last)
    const name = call.name.trim()
    const characterIds = this.resolveCharacter(name)
    if (quote.indexOf(name) < 0) {
      throw new Error('人物名未出现在所选原文中，请重新选择依据')
    }
    this.validateTime(atTime)
    const stateIds: number[] = []
    let conflict = false
    for (const id of characterIds) {
      const versions = this.stateIdsAt(id, atTime)
      stateIds.push(...versions)
      if (atTime !== null && versions.length > 1) {
        conflict = true
      }
    }
    return {
      sourceId: this.sourceId, sourceSequence: this.sourceSequence,
      start: this.units[call.first].start, end: this.units[call.last].end, quote: quote, name: name,
      characterIds: characterIds, resolution: characterIds.length === 0 ? 'new' :
        (characterIds.length === 1 ? 'matched' : 'ambiguous'),
      atTime: atTime, timeHints: this.timeHints(call.first, call.last), stateIds: stateIds,
      needsTimeReview: atTime === null, hasStateConflict: conflict
    }
  }

  private validateTime(atTime: number | null): void {
    if (atTime !== null && (!Number.isSafeInteger(atTime) || atTime < 0)) {
      throw new Error('剧情时间无效')
    }
  }

  private validateRange(first: number, last: number, maximumUnits: number = 4, maximumCharacters: number = 1024): void {
    if (!Number.isSafeInteger(first) || !Number.isSafeInteger(last) || first < 0 || last < first ||
      last >= this.units.length || last - first >= maximumUnits ||
      this.units[last].end - this.units[first].start > maximumCharacters) {
      throw new Error('原文范围无效或过大，请分次读取')
    }
  }

  private splitSource(text: string): SourceUnit[] {
    const units: SourceUnit[] = []
    let start = 0
    let end = 0
    while (end < text.length) {
      // 以 Unicode 码点前进，长句强制分段时也不切断表情/扩展汉字的代理对。
      const point = text.codePointAt(end)
      end += point !== undefined && point > 0xffff ? 2 : 1
      const previous = text.substring(end - 1, end)
      if ('。！？!?\n'.indexOf(previous) >= 0 || end - start >= 256 || end === text.length) {
        units.push({ id: units.length, start: start, end: end, text: text.substring(start, end) })
        start = end
      }
    }
    return units
  }
}
