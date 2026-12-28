import { ChatMessage } from '../model/ChatMessage'
import { ChatCompletionMessage } from './AiClient'
import { RAW_HISTORY_MESSAGES } from './ProseHistoryWindow'

/** 完整记忆在 RDB；请求只带近期原文，长期内容由有来源的 RAG 检索补入。 */
export function buildStoryChatMessages(history: ChatMessage[], recentMessages: number = RAW_HISTORY_MESSAGES): ChatCompletionMessage[] {
  const valid = history.filter((message: ChatMessage) => !message.isError)
  return valid.slice(-recentMessages).map((message: ChatMessage) => new ChatCompletionMessage(message.role, message.content))
}
