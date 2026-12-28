/** 时间轴身份不从章节号、原文偏移或消息日期推断。 */
export class TimelineAxis {
  id: number = 0
  label: string = ''
}

export class TimelineEvidence {
  kind: 'novel' | 'user' = 'novel'
  sourceId: string = ''
  chunkId: number = 0
  messageId: number = 0
  revision: number = 0
  start: number = 0
  end: number = 0
  quote: string = ''
}

export class TimelineEventDraft {
  requestKey: string = ''
  axisId: number = 0
  title: string = ''
  evidence: TimelineEvidence = new TimelineEvidence()
}

export class TimelineEvent extends TimelineEventDraft {
  id: number = 0
  status: string = 'active'
}

export class TimelineEdge {
  id: number = 0
  beforeId: number = 0
  afterId: number = 0
  evidence: TimelineEvidence = new TimelineEvidence()
}

export class TimelineFrame {
  version: string = 'event-anchor-v1'
  axis: TimelineAxis = new TimelineAxis()
  current: TimelineEvent = new TimelineEvent()
  // 只包含关系图可证明的前置事件；数组同层顺序只为稳定展示。
  predecessors: TimelineEvent[] = []
  edges: TimelineEdge[] = []
  context: string = ''
}

/** Kahn分层拓扑排序；同层事件没有已确认的相对顺序。拒绝环和缺失端点。 */
export function timelineLayers(ids: number[], edges: TimelineEdge[]): number[][] {
  if (ids.length > 512 || edges.length > 2048 || new Set(ids).size !== ids.length) { throw new Error('事件图超出预算或身份重复') }
  const degrees = new Map<number, number>()
  const next = new Map<number, number[]>()
  for (const id of ids) { degrees.set(id, 0); next.set(id, []) }
  const pairs = new Set<string>()
  for (const edge of edges) {
    const key = `${edge.beforeId}:${edge.afterId}`
    if (edge.beforeId === edge.afterId || !degrees.has(edge.beforeId) || !degrees.has(edge.afterId) || pairs.has(key)) { throw new Error('事件关系端点无效或重复') }
    pairs.add(key)
    degrees.set(edge.afterId, (degrees.get(edge.afterId) ?? 0) + 1)
    next.get(edge.beforeId)?.push(edge.afterId)
  }
  let ready = ids.filter((id: number) => degrees.get(id) === 0).sort((a: number, b: number) => a - b)
  const result: number[][] = []
  let visited = 0
  while (ready.length > 0) {
    result.push(ready); visited += ready.length
    const following: number[] = []
    for (const id of ready) {
      for (const target of next.get(id) ?? []) {
        const degree = (degrees.get(target) ?? 0) - 1
        degrees.set(target, degree)
        if (degree === 0) { following.push(target) }
      }
    }
    ready = following.sort((a: number, b: number) => a - b)
  }
  if (visited !== ids.length) { throw new Error('事件先后关系构成循环，请修正关系') }
  return result
}
