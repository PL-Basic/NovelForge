import { NarrativeContextPacket, NarrativeHistoryStamp } from '../model/NarrativeScene'
import { ChatCompletionMessage } from './AiClient'
import { buildStoryChatMessages } from './StoryChatMessages'
import { NarrativeStateTools } from '../model/NarrativeStateTools'

/** 本轮输入为公开发言；不把未授权的既往历史重新塞入角色请求。 */
export function buildNarrativeRequestMessages(packet: NarrativeContextPacket, content: string): ChatCompletionMessage[] {
  const messages = buildStoryChatMessages(packet.messages)
  const visibleIds = packet.messages.filter((message) => !message.isError).slice(-12)
    .filter((message) => message.id !== packet.token.headMessageId || message.role !== 'user' || message.content !== content)
    .map((message) => message.id)
  const stamps = packet.historyStamps.filter((stamp: NarrativeHistoryStamp) => visibleIds.indexOf(stamp.messageId) >= 0)
  if (stamps.length > 0) {
    // 控制元数据只作为系统资料，assistant历史保持原始正文，避免被模型模仿输出。
    messages.unshift(new ChatCompletionMessage('system', `历史获知记录仅供核对。获知时间不是事件发生时间。\nBEGIN_HISTORY_STAMPS\n${JSON.stringify(stamps)}\nEND_HISTORY_STAMPS`))
  }
  const current = NarrativeStateTools.prompt(packet)
  // AiClient将system集中；当前快照在历史/修订资料之后，最新user仍保持自然原文。
  if (current.length > 0) { messages.splice(stamps.length > 0 ? 1 : 0, 0, new ChatCompletionMessage('system', current)) }
  const last = packet.messages.length > 0 ? packet.messages[packet.messages.length - 1] : undefined
  if (last === undefined || last.id !== packet.token.headMessageId || last.role !== 'user' || last.content !== content) {
    messages.push(new ChatCompletionMessage('user', content))
  }
  return messages
}
