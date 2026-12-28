// Per-chat unsent input stays in process memory only; it never queues an AI call.
const drafts = new Map<string, string>()

export function saveDirectDraft(id: string, text: string): void {
  if (!id) { return }
  if (text) { drafts.set(id, text) } else { drafts.delete(id) }
}

export function directDraft(id: string): string { return drafts.get(id) ?? '' }

export function directHistoryGroup(timestamp: number, now: number): string {
  const today = new Date(now)
  today.setHours(0, 0, 0, 0)
  if (timestamp >= today.getTime()) { return '今天' }
  today.setDate(today.getDate() - 1)
  if (timestamp >= today.getTime()) { return '昨天' }
  today.setDate(today.getDate() - 5)
  if (timestamp >= today.getTime()) { return '近七天' }
  const date = new Date(timestamp)
  return `${date.getFullYear()}年${date.getMonth() + 1}月`
}
