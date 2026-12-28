import { ChatMessage } from './ChatMessage'
import { PLOT_PATTERNS, PLOT_ARCS, PlotPattern } from './PlotTemplates'

export class PlotPacingSettings {
  enabled: boolean = false
  seed: number = 0
  afterMessageId: number = 0
}

export type PlotProgress = '待确认' | '续写' | '起因' | '进展' | '收束' | '搁置'

export class PlotMainline {
  id: number
  template: number
  stage: number
  anchor: string
  previousResult: string

  constructor(id: number, template: number, stage: number, anchor: string = '', previousResult: string = '') {
    this.id = id
    this.template = template
    this.stage = stage
    this.anchor = anchor
    this.previousResult = previousResult
  }
}

export class PlotCheckpoint {
  inputId: number = 0
  replyId: number = 0
  eventId: number = 0
  pattern: number = 0
  progress: PlotProgress = '起因'
  origin: string = ''
  evidence: string = ''
  mainline?: PlotMainline
}

export class PlotBeat {
  readonly inputId: number
  readonly eventId: number
  readonly pattern: number
  readonly instruction: string
  readonly active?: PlotCheckpoint
  readonly mainline?: PlotMainline

  constructor(inputId: number, eventId: number, pattern: number, instruction: string, active?: PlotCheckpoint, mainline?: PlotMainline) {
    this.inputId = inputId
    this.eventId = eventId
    this.pattern = pattern
    this.instruction = instruction
    this.active = active
    this.mainline = mainline
  }
}

export class PlotProse {
  readonly content: string
  readonly checkpoint?: PlotCheckpoint

  constructor(content: string, checkpoint?: PlotCheckpoint) {
    this.content = content
    this.checkpoint = checkpoint
  }
}

function mix(value: number): number {
  value = Math.imul(value ^ (value >>> 16), 0x21f0aaad)
  value = Math.imul(value ^ (value >>> 15), 0x735a2d97)
  return (value ^ (value >>> 15)) >>> 0
}

function eventRoll(seed: number, conversationId: string, inputId: number): number {
  let state = seed >>> 0
  for (let index = 0; index < conversationId.length; index++) {
    state = mix(state ^ conversationId.charCodeAt(index))
  }
  return mix(state ^ inputId)
}

function isAdvanceCue(value: string): boolean {
  return /^(?:[（(]\s*(?:推进剧情|继续剧情|继续故事)\s*[）)]|(?:请\s*)?(?:继续(?:剧情|故事|写)?|推进剧情|接着写|接着来|往下写|续写)(?:[，,。！!：:\s]|$))/u.test(value)
}

export function isPlotReferenceTurn(text: string): boolean {
  const value = text.trim()
  if (/^(?:推进剧情|继续剧情|继续故事)[，,：:]?\s*$/u.test(value)) { return false }
  if (/[问说喊道答]\s*[:：][「“]?/u.test(value)) { return false }
  return /^(?:[（(]\s*)?(?:如果|假如|假设|先别|暂停|回忆|回顾|查(?:阅|看)|复盘|介绍一下|请问|(?:在|按|按照)?(?:原作|原著|原文|小说)(?:里|中|是|怎么|哪|发生|讲|写))/u.test(value) ||
    /^[^。！!\n]*[？?]\s*$/u.test(value)
}

function settled(checkpoint: PlotCheckpoint): boolean {
  return checkpoint.progress === '收束' || checkpoint.progress === '搁置'
}

function recentStoryTurns(history: ChatMessage[], afterId: number, beforeId: number, referenceIds: Set<number>): number {
  // Count only earlier turns with saved prose. Several collaborators still count as one turn.
  let awaiting = false
  let count = 0
  for (const message of history) {
    if (message.id <= afterId || message.id >= beforeId || message.isError || message.pendingWorldbook || message.legacyGenerated) { continue }
    if (message.role === 'user') {
      awaiting = !referenceIds.has(message.id) && !isPlotReferenceTurn(message.content)
    } else if (awaiting) {
      count++
      awaiting = false
    }
  }
  return count
}

function choosePattern(roll: number, checkpoints: PlotCheckpoint[], explicit: boolean): number {
  const last = checkpoints[0]
  const previousKind = last !== undefined ? patternFor(last.pattern, last.mainline).kind : undefined
  const recentPatterns = new Set<number>(checkpoints.filter((entry: PlotCheckpoint): boolean => entry.mainline === undefined)
    .map((entry: PlotCheckpoint): number => entry.pattern))
  const options: number[] = []
  for (let index = 0; index < PLOT_PATTERNS.length; index++) {
    const kind = PLOT_PATTERNS[index].kind
    if (kind === previousKind) { continue }
    let weight = explicit && kind === '目标' ? 3 : 2
    if (!explicit && (kind === '日常' || kind === '目标')) { weight = 3 }
    if (previousKind === '危机' && kind === '日常') { weight++ }
    if (previousKind === '日常' && kind === '机缘') { weight++ }
    if (recentPatterns.has(index)) { weight = 1 }
    for (let unit = 0; unit < weight; unit++) { options.push(index) }
  }
  return options[roll % options.length]
}

function patternFor(pattern: number, mainline?: PlotMainline): PlotPattern {
  return mainline === undefined ? PLOT_PATTERNS[pattern] : PLOT_ARCS[mainline.template].stages[mainline.stage]
}

function chooseMainline(settings: PlotPacingSettings, conversationId: string, inputId: number, main?: PlotCheckpoint, shiftFocus: boolean = false): PlotMainline {
  const saved = main?.mainline
  if (saved !== undefined && main !== undefined && main.progress !== '搁置') {
    const nextStage = saved.stage + (main.progress === '收束' || shiftFocus ? 1 : 0)
    if (nextStage < PLOT_ARCS[saved.template].stages.length) {
      return nextStage === saved.stage ? saved : new PlotMainline(saved.id, saved.template, nextStage, saved.anchor, main.evidence)
    }
  }
  const roll = eventRoll(settings.seed, conversationId, main?.replyId ?? 0)
  const template = saved === undefined ? roll % PLOT_ARCS.length :
    (saved.template + 1 + roll % (PLOT_ARCS.length - 1)) % PLOT_ARCS.length
  return new PlotMainline(inputId, template, 0, '', main !== undefined && settled(main) ? main.evidence : '')
}

/** A draw offers a story direction. Only a saved checkpoint can create or move an event. */
export function nextPlotBeat(settings: PlotPacingSettings, conversationId: string, history: ChatMessage[],
  checkpoints: PlotCheckpoint[], task: string = 'story', referenceIds: Set<number> = new Set<number>()): PlotBeat | undefined {
  if (!settings.enabled || !conversationId || task === 'answer' || task === 'hypothesis') { return undefined }
  let current: ChatMessage | undefined
  for (let index = history.length - 1; index >= 0; index--) {
    const message = history[index]
    if (message.isError || message.pendingWorldbook || message.legacyGenerated) { continue }
    if (message.role === 'assistant') { return undefined } // This turn already has a writer reply.
    current = message
    break
  }
  if (current === undefined || isPlotReferenceTurn(current.content)) { return undefined }
  const previous = checkpoints[0]
  let active = previous !== undefined && !settled(previous) ? previous : undefined
  const explicit = isAdvanceCue(current.content.trim())
  const roll = eventRoll(settings.seed, conversationId, current.id)
  const floor = previous?.replyId ?? settings.afterMessageId
  if (active?.progress === '待确认' && active.mainline === undefined && recentStoryTurns(history, floor, current.id, referenceIds) >= 2) {
    active = undefined
  }
  if (active === undefined && !explicit) {
    const completed = recentStoryTurns(history, floor, current.id, referenceIds)
    if (completed < 2 || (completed < 5 && roll % 100 >= 35)) { return undefined }
  }
  const latestMainline = checkpoints.find((point: PlotCheckpoint): boolean => point.mainline !== undefined)
  const arc = active?.mainline
  let shiftFocus = false
  if (arc !== undefined && arc.stage + 1 < PLOT_ARCS[arc.template].stages.length && active?.progress === '续写') {
    // When the model omits the note, only new saved prose can move the focus of the arc.
    // This is not a settled outcome, and the final stage never auto-closes.
    shiftFocus = checkpoints.filter((point: PlotCheckpoint): boolean => point.eventId === active?.eventId && point.progress === '续写').length >= 2
    if (shiftFocus) { active = undefined }
  }
  let mainline = active?.mainline
  if (active === undefined) {
    // Let the branch breathe between chapters. One diversion at most before resuming a saved mainline.
    const diversionChance = explicit ? 25 : 40
    const insertDiversion = previous !== undefined && previous === latestMainline && previous.progress === '收束' &&
      roll % 100 < diversionChance
    if (!insertDiversion) { mainline = chooseMainline(settings, conversationId, current.id, latestMainline, shiftFocus) }
  }
  const patternIndex = active?.pattern ?? (mainline === undefined ? choosePattern(mix(roll), checkpoints, explicit) : 0)
  const pattern = patternFor(patternIndex, mainline)
  let direction = `${pattern.kind}候选：${pattern.opening}。写得通才铺起因。`
  if (active?.progress === '待确认') {
    direction = `继续核对这一件${pattern.kind}候选。上一轮正文「${active.evidence}」。若这里确有能接续的事，承接已有行动；无关就略过。`
  } else if (active?.progress === '续写') {
    direction = `继续同一件事。最近正文「${active.evidence}」。${pattern.development}。`
  } else if (active !== undefined) {
    direction = `沿同一件${pattern.kind}往下写。起因「${active.origin}」${active.evidence !== active.origin ? `，最近「${active.evidence}」` : ''}。承接现场行动，${pattern.development}。有具体结果才收束，已明确离开才搁置。`
  } else if (previous !== undefined && settled(previous)) {
    direction += `若适合，让它接上上一件事留下的影响「${previous.evidence}」。`
  }
  if (mainline !== undefined) {
    const origin = mainline.anchor ? `主线起点「${mainline.anchor}」。` : ''
    const link = mainline.previousResult && active === undefined ? `承接此前结果「${mainline.previousResult}」，按当前局面接续。` : ''
    const keepOpen = shiftFocus ? '前事仍可能未解决，从目前局面发展。' : ''
    direction = `${origin}${link}${keepOpen}主线当前阶段。${direction} 写出实际后果。若这条路已被玩家行动改变，按实际结果收束或搁置。`
  } else if (latestMainline?.mainline?.anchor) {
    direction += `主线起点「${latestMainline.mainline.anchor}」。支线适合时留下会影响主线的后果。`
  }
  const marker = active === undefined ? '起因' : (active.progress === '待确认' || active.progress === '续写') ? '起因、进展、收束或搁置' : '进展、收束或搁置'
  const instruction = `\n\n本地剧情节奏：${direction} 当前游玩事实和用户行动优先，顺着人物性格、知情和原作背景写。最后另起一行留给程序：〔剧情:状态｜正文里的原句〕。状态用${marker}；问答、回忆或没有新变化时写〔剧情:无〕。`

  return new PlotBeat(current.id, active?.eventId ?? current.id, patternIndex, instruction, active, mainline)
}

/** The optional footer belongs to the app. It is never story text or a reason to discard a reply. */
export function readPlotProse(raw: string, beat: PlotBeat, fullReply: boolean): PlotProse {
  const footer = /(?:^|\n)[ \t]*(?:[〔【]\s*剧情\s*[:：]|〔剧情(?=\s*(?:$|\n)))/gu
  const first = footer.exec(raw)
  if (first === null) {
    // Models may leave a useful hook and omit the note. Carry the actual prose as
    // a candidate, without declaring that an event happened or setting its outcome.
    if (!fullReply || (beat.active !== undefined && beat.mainline === undefined)) { return new PlotProse(raw) }
    const prose = raw.split(/\n\s*(?:#{1,6}\s*)?(?:系统面板|选项)\s*[:：]?\s*(?:\n|$)/u)[0].trim()
    const lastParagraph = prose.split(/\n+/u).pop()?.trim() ?? ''
    if (prose.length < 60 || lastParagraph.length < 12) { return new PlotProse(raw) }
    const checkpoint = new PlotCheckpoint()
    checkpoint.inputId = beat.inputId
    checkpoint.eventId = beat.eventId
    checkpoint.pattern = beat.pattern
    const excerpt = lastParagraph.substring(0, 150)
    const before = beat.active
    if (before?.evidence === excerpt || before?.origin === excerpt) { return new PlotProse(raw) }
    checkpoint.progress = before === undefined ? '待确认' : '续写'
    checkpoint.evidence = excerpt
    const main = beat.mainline
    if (main !== undefined) {
      checkpoint.origin = before?.origin || excerpt
      checkpoint.mainline = new PlotMainline(main.id, main.template, main.stage, main.anchor || checkpoint.origin, main.previousResult)
    }
    return new PlotProse(raw, checkpoint)
  }
  const metadataStart = first.index + first[0].length
  const lineEnd = raw.indexOf('\n', metadataStart)
  const remainder = lineEnd < 0 ? '' : raw.substring(lineEnd + 1)
  const prose = (raw.substring(0, first.index).trimEnd() + (remainder.length ? '\n' + remainder : '')).trim()
  const meta = raw.substring(metadataStart, lineEnd < 0 ? raw.length : lineEnd).trim()
  const fields = /^(起因|进展|收束|搁置)\s*[｜|]\s*(.*?)\s*[〕】]\s*$/u.exec(meta)
  if (!fullReply || fields === null || remainder.trim().length > 0) { return new PlotProse(prose) }
  const progress = fields[1] as PlotProgress
  const excerpt = fields[2].trim()
  const evidence = prose.includes(excerpt) ? excerpt : excerpt.replace(/^(?:「(.*)」|“(.*)”)$/u, '$1$2').trim()
  if (evidence.length < 4 || evidence.length > 150 || !prose.includes(evidence)) { return new PlotProse(prose) }
  if (beat.active === undefined && progress !== '起因') { return new PlotProse(prose) }
  if (beat.active !== undefined && beat.active.progress !== '待确认' && beat.active.progress !== '续写' &&
    (progress === '起因' || evidence === beat.active.evidence || evidence === beat.active.origin)) { return new PlotProse(prose) }
  const checkpoint = new PlotCheckpoint()
  checkpoint.inputId = beat.inputId
  checkpoint.eventId = beat.eventId
  checkpoint.pattern = beat.pattern
  checkpoint.progress = progress
  checkpoint.origin = beat.active?.origin || (progress === '起因' ? evidence : beat.active?.evidence ?? evidence)
  checkpoint.evidence = evidence
  const mainline = beat.mainline
  if (mainline !== undefined) {
    checkpoint.mainline = new PlotMainline(mainline.id, mainline.template, mainline.stage,
      mainline.anchor || checkpoint.origin, mainline.previousResult)
  }
  return new PlotProse(prose, checkpoint)
}
