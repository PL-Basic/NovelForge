import { ChatMessage } from '../model/ChatMessage'
import { AiClient, AiCompletionTransport, AiConfig } from './AiClient'
import { callContext } from './AiCallContext'
import { ConversationStore } from './ConversationStore'
import { DEFAULT_REPLY_OUTPUT_TOKENS, replyOutputConnectionOptions } from './ReplyOutputBudget'

export class DirectThread {
  id: string
  messages: ChatMessage[]
  constructor(id: string = '', messages: ChatMessage[] = []) {
    this.id = id
    this.messages = messages
  }
}

async function requireDirect(store: ConversationStore, id: string): Promise<void> {
  const chat = await store.getConversation(id)
  if (!chat || chat.deletedAt || !chat.directChat) { throw new Error('直聊不存在或已删除') }
}

// Opening history is strictly read-only, including conversations stopped before the first answer.
export async function readDirectThread(store: ConversationStore, id: string): Promise<DirectThread> {
  if (!id) { return new DirectThread() }
  await requireDirect(store, id)
  return new DirectThread(id, await store.getMessages(id))
}

export type DirectOperation = 'send' | 'retry' | 'edit'

/** One explicit send, one user write, at most one AI request. No page-navigation handoff. */
export class DirectChatTurn {
  private client: AiClient | undefined
  private used: boolean = false
  stopped: boolean = false
  savedId: string = ''

  stop(): void {
    this.stopped = true
    this.client?.cancel()
  }

  private check(): void { if (this.stopped) { throw new Error('已停止') } }

  async run(store: ConversationStore, thread: DirectThread, connection: AiConfig, budget: string,
    text: string, publish: (state: DirectThread) => void, operation: DirectOperation = 'send',
    original?: ChatMessage, transport?: AiCompletionTransport): Promise<string> {
    if (this.used) { throw new Error('本轮已提交') }
    this.used = true
    let id = thread.id
    const content = text.trim()
    if (!content) { throw new Error('请输入消息') }
    const options = replyOutputConnectionOptions(connection.connectionOptions, budget)
    const head = thread.messages[thread.messages.length - 1]
    this.check()
    if (!id) {
      if (operation !== 'send') { throw new Error('没有可重试的消息') }
      id = (await store.startDirectChat(content)).id
    } else {
      await requireDirect(store, id)
      this.check()
      if (operation === 'edit') {
        if (!original || original.role !== 'user' || !head) { throw new Error('找不到原消息') }
        await store.editMessageAndWithdraw(id, original.id, content, original.content, head.id)
      } else if (operation === 'send') {
        await store.appendMessage(id, new ChatMessage(content, 'user', Date.now()), false)
      }
    }
    this.savedId = id
    const messages = await store.getMessages(id)
    const last = messages[messages.length - 1]
    publish(new DirectThread(id, messages))
    this.check()
    if (!last || last.role !== 'user' || last.content !== content ||
      (operation === 'retry' && last.id !== head?.id) || (operation === 'edit' && last.id !== original?.id)) {
      throw new Error('会话已更新，请检查最后一条消息')
    }
    const token = await (await store.getNarrativeMemory()).capture(id)
    if (token.headMessageId !== last.id) { throw new Error('会话已更新，请重新打开') }
    const config: AiConfig = {
      apiKey: connection.apiKey, baseUrl: connection.baseUrl, model: connection.model,
      connectionOptions: options, maxTokens: DEFAULT_REPLY_OUTPUT_TOKENS, requestScope: 'conversation-reply',
      audit: (await store.getAiCalls()).bind(callContext(token))
    }
    this.check()
    this.client = new AiClient(config, undefined, transport)
    const completion = await this.client.completeDirect(messages)
    this.check()
    const reply = new ChatMessage(completion.content, 'assistant', Date.now(), undefined, false, completion.reasoning)
    await store.appendMessageIfCurrent(token, reply, 0, completion.replyDrafts)
    publish(new DirectThread(id, [...messages, reply]))
    const note = completion.partial ? '连接中断，已保存部分回复' : completion.finishReason === 'length' ? '回复达到模型输出上限' : ''
    return [note, completion.auditWarning].filter((item) => !!item).join(' · ')
  }
}
