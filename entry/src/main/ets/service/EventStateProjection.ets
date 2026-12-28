import { TimelineEdge, timelineLayers } from '../model/NarrativeTimeline'

export type EventRelation = 'same' | 'before' | 'after' | 'unknown'

/** 只承认关系路径；ID、数组次序与拓扑展示位置均不产生额外时间关系。 */
export class NarrativeEventOrder {
  readonly axisId: number
  private readonly ancestors: Map<number, Set<number>> = new Map()
  private readonly levels: number[][]

  constructor(axisId: number, ids: number[], edges: TimelineEdge[]) {
    if (!Number.isSafeInteger(axisId) || axisId <= 0 || ids.some((id: number) => !Number.isSafeInteger(id) || id <= 0)) { throw new Error('时间轴或事件身份无效') }
    this.axisId = axisId
    this.levels = timelineLayers(ids, edges)
    const following = new Map<number, number[]>()
    for (const id of ids) { this.ancestors.set(id, new Set()); following.set(id, []) }
    for (const edge of edges) { following.get(edge.beforeId)!.push(edge.afterId) }
    for (const layer of this.levels) {
      for (const id of layer) {
        for (const target of following.get(id)!) {
          const ancestors = this.ancestors.get(target)!
          ancestors.add(id)
          for (const ancestor of this.ancestors.get(id)!) { ancestors.add(ancestor) }
        }
      }
    }
  }

  has(id: number): boolean { return this.ancestors.has(id) }
  layers(): number[][] { return this.levels.map((layer: number[]) => layer.slice()) }
  relation(left: number, right: number): EventRelation {
    if (!this.has(left) || !this.has(right)) { throw new Error('比较的事件不在此时间轴中') }
    if (left === right) { return 'same' }
    if (this.ancestors.get(right)!.has(left)) { return 'before' }
    if (this.ancestors.get(left)!.has(right)) { return 'after' }
    return 'unknown'
  }
}

/** 输入应由仓库先按故事/分支/证据版本/授权过滤；本工具不承担确认或权限授予。 */
export class EventBoundState {
  id: number = 0
  axisId: number = 0
  objectId: number = 0
  attribute: string = ''
  value: string = ''
  startEventId: number = 0
  endEventId: number | null = null
  confirmed: boolean = false
}

export class ProjectedEventState {
  objectId: number = 0
  attribute: string = ''
  value: string = ''
  stateIds: number[] = []
  startEventIds: number[] = []
}

export class EventStateIssue {
  objectId: number = 0
  attribute: string = ''
  stateIds: number[] = []
  reason: string = ''
}

export class EventStateFrame {
  version: string = 'event-state-projection-v1'
  axisId: number = 0
  currentEventId: number = 0
  current: ProjectedEventState[] = []
  historicalIds: number[] = []
  unresolved: EventStateIssue[] = []
  conflicts: EventStateIssue[] = []
  // 不返回未来状态的文本或身份，防止调用方误注入背景块。
  futureExcludedCount: number = 0
}

function stateKey(state: EventBoundState): string { return JSON.stringify([state.objectId, state.attribute]) }
function issue(state: EventBoundState, reason: string): EventStateIssue {
  const result = new EventStateIssue(); result.objectId = state.objectId; result.attribute = state.attribute; result.reason = reason; return result
}

/** 确定性半开区间投影。不可比较的已确认候选会阻止同一属性猜测选最新。 */
export function projectEventStates(order: NarrativeEventOrder, currentId: number, states: EventBoundState[]): EventStateFrame {
  if (!order.has(currentId) || states.length > 512) { throw new Error('当前事件无效或状态超出预算') }
  const frame = new EventStateFrame(); frame.axisId = order.axisId; frame.currentEventId = currentId
  const groups = new Map<string, EventBoundState[]>()
  const begun = new Map<string, EventBoundState[]>()
  const unknown = new Map<string, EventStateIssue>()
  const seen = new Set<number>()
  for (const state of states) {
    if (!Number.isSafeInteger(state.id) || state.id <= 0 || seen.has(state.id)) { throw new Error('状态身份无效或重复') }; seen.add(state.id)
    if (state.axisId !== order.axisId || !state.confirmed) { continue }
    if (!Number.isSafeInteger(state.objectId) || state.objectId <= 0 || !state.attribute.trim() || state.attribute !== state.attribute.trim() || state.attribute.length > 80 || !state.value.trim() || state.value.length > 4000 || !Number.isSafeInteger(state.startEventId) || state.startEventId <= 0 || (state.endEventId !== null && (!Number.isSafeInteger(state.endEventId) || state.endEventId <= 0))) { throw new Error('状态参数无效') }
    const key = stateKey(state)
    let uncertain = ''
    if (!order.has(state.startEventId)) { uncertain = '起始事件失效或不在可核对图中' }
    else {
      const start = order.relation(state.startEventId, currentId)
      let interval: EventRelation = 'unknown'
      if (state.endEventId !== null && order.has(state.endEventId)) {
        interval = order.relation(state.startEventId, state.endEventId)
        if (interval === 'same' || interval === 'after') { throw new Error('状态结束事件必须明确晚于起始事件') }
      }
      if (start === 'after') { frame.futureExcludedCount++; continue }
      if (start === 'unknown') { uncertain = '起始事件与当前事件不可比较' }
      if (state.endEventId !== null) {
        if (!order.has(state.endEventId)) { uncertain = '结束事件失效或不在可核对图中' }
        else {
          if (interval === 'unknown') { uncertain = '状态起止事件的先后未确认' }
          const end = order.relation(state.endEventId, currentId)
          if (!uncertain && (end === 'same' || end === 'before')) {
            const started = begun.get(key) ?? []; started.push(state); begun.set(key, started)
            frame.historicalIds.push(state.id); continue
          }
          if (end === 'unknown') { uncertain = '结束事件与当前事件不可比较' }
        }
      }
    }
    if (uncertain) {
      const warning = unknown.get(key) ?? issue(state, '事件顺序或有效范围待核对')
      warning.stateIds.push(state.id); unknown.set(key, warning); continue
    }
    const group = groups.get(key) ?? []; group.push(state); groups.set(key, group)
    const started = begun.get(key) ?? []; started.push(state); begun.set(key, started)
  }
  for (const key of groups.keys()) {
    const candidates = groups.get(key)!
    const warning = unknown.get(key)
    if (warning !== undefined) {
      warning.stateIds.push(...candidates.map((state: EventBoundState) => state.id)); continue
    }
    // 仅以已证明的后继覆盖；同层或同一事件不能按记录ID选一个。
    const started = begun.get(key) ?? []
    const frontier = started.filter((state: EventBoundState) => !started.some((other: EventBoundState) => order.relation(state.startEventId, other.startEventId) === 'before'))
    const maximal = candidates.filter((state: EventBoundState) => frontier.some((other: EventBoundState) => other.id === state.id))
    for (const state of candidates) { if (!maximal.some((other: EventBoundState) => other.id === state.id)) { frame.historicalIds.push(state.id) } }
    if (maximal.length === 0) { continue }
    // 结束不创造新的先后关系：并行/同事件的结束状态仍可能曾覆盖有效状态。
    // 若可能的最后写入已结束，不能擅自保留另一个值，即使两个值的文本相同。
    if (frontier.length !== maximal.length) {
      const warning = issue(maximal[0], '已结束与仍有效状态的覆盖顺序未确认')
      warning.stateIds = frontier.map((state: EventBoundState) => state.id)
      unknown.set(key, warning); continue
    }
    const values = new Set(maximal.map((state: EventBoundState) => state.value))
    if (values.size > 1) {
      const conflict = issue(maximal[0], '不可比较或同事件的最大状态互相冲突'); conflict.stateIds = maximal.map((state: EventBoundState) => state.id).sort((a: number, b: number) => a - b)
      frame.conflicts.push(conflict); continue
    }
    const projected = new ProjectedEventState(); projected.objectId = maximal[0].objectId; projected.attribute = maximal[0].attribute; projected.value = maximal[0].value
    projected.stateIds = maximal.map((state: EventBoundState) => state.id).sort((a: number, b: number) => a - b)
    const starts = new Set(maximal.map((state: EventBoundState) => state.startEventId))
    for (const start of starts) { projected.startEventIds.push(start) }
    projected.startEventIds.sort((a: number, b: number) => a - b)
    frame.current.push(projected)
  }
  for (const warning of unknown.values()) { warning.stateIds.sort((a: number, b: number) => a - b); frame.unresolved.push(warning) }
  frame.historicalIds.sort((a: number, b: number) => a - b)
  frame.current.sort((a: ProjectedEventState, b: ProjectedEventState) => a.objectId - b.objectId || (a.attribute < b.attribute ? -1 : a.attribute > b.attribute ? 1 : 0))
  frame.unresolved.sort((a: EventStateIssue, b: EventStateIssue) => a.objectId - b.objectId || (a.attribute < b.attribute ? -1 : a.attribute > b.attribute ? 1 : 0))
  frame.conflicts.sort((a: EventStateIssue, b: EventStateIssue) => a.objectId - b.objectId || (a.attribute < b.attribute ? -1 : a.attribute > b.attribute ? 1 : 0))
  return frame
}
