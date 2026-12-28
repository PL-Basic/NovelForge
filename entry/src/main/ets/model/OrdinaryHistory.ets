import { ChatMessage } from './ChatMessage'

/** 近期正文的版本身份与长期记忆资格；资格不改变正文。 */
export interface OrdinaryHistoryVersion {
  messageId: number
  revision: number
  memoryEligible: boolean
}

export class OrdinaryHistorySnapshot {
  messages: ChatMessage[] = []
  versions: OrdinaryHistoryVersion[] = []
}

/** 独立控制资料，不作为AI台词、玩家授权或已确认故事事实。 */
export function ordinaryHistoryNotice(versions: OrdinaryHistoryVersion[]): string {
  const pending = versions.filter((v) => !v.memoryEligible)
    .map((v): string => `${v.messageId}@${v.revision}`)
  return pending.length === 0 ? '' : `BEGIN_RECENT_REPLY_STATUS\n未核验AI回复版本=${pending.join(',')}。近期正文保留原样供衔接，不因此成为已确认事实或玩家行动授权；当前设定和有来源的状态优先。\nEND_RECENT_REPLY_STATUS`
}
