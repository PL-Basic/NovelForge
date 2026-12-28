import { ConversationAiAgent } from '../model/ConversationAiAgent'
import { ConversationAiControl } from '../model/ConversationAiControl'
import { ChatMessage } from '../model/ChatMessage'
import { ReplyDraft } from '../model/ReplyDraft'
import { PlotCheckpoint } from '../model/PlotPacing'
import { AiClient, AiCompletionResult, AiConfig, ChatCompletionMessage, DEFAULT_SYSTEM_PROMPT } from './AiClient'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { proseHistoryWindow,RAW_HISTORY_MESSAGES } from './ProseHistoryWindow'

export class CollaborationTurn {
  config: AiConfig
  messages: ChatCompletionMessage[]
  token: NarrativeBranchToken
  constructor(config: AiConfig, messages: ChatCompletionMessage[], token: NarrativeBranchToken) {
    this.config = config; this.messages = messages; this.token = token
  }
}

export interface CollaborationCompletionProvider {
  complete(config: AiConfig, messages: ChatCompletionMessage[]): Promise<AiCompletionResult>
  cancel(): void
}

export class NetworkCollaborationProvider implements CollaborationCompletionProvider {
  private client: AiClient | undefined

  async complete(config: AiConfig, messages: ChatCompletionMessage[]): Promise<AiCompletionResult> {
    this.client = new AiClient(config)
    try { return await this.client.complete(messages) }
    finally { this.client = undefined }
  }

  cancel(): void { this.client?.cancel() }
}

/** 串行调度器：页面只处理用户交互，数据库提交由装配点注入。 */
export class MultiAiCoordinator {
  private provider: CollaborationCompletionProvider
  private stopped: boolean = false
  private running: boolean = false
  private rejectPending: (() => void) | undefined

  constructor(provider: CollaborationCompletionProvider = new NetworkCollaborationProvider()) {
    this.provider = provider
  }

  stop(): void {
    this.stopped = true
    this.rejectPending?.()
    this.provider.cancel()
  }

  async run(agents: ConversationAiAgent[], control: ConversationAiControl, history: ChatMessage[], config: AiConfig,
    saveReply: (message: ChatMessage, progress: ConversationAiControl, token?: NarrativeBranchToken,drafts?:ReplyDraft[], plot?: PlotCheckpoint) => Promise<void>,
    prepareTurn?: (agent: ConversationAiAgent) => Promise<CollaborationTurn>): Promise<string> {
    if (this.running) { throw new Error('协作正在进行，请等待或停止当前任务') }
    const enabled = agents.filter((agent: ConversationAiAgent): boolean => agent.enabled)
    if (enabled.length < 2 || enabled.length > 3) { throw new Error('多 AI 协作需要启用 2～3 个 AI') }
    if (control.currentRound >= control.maxRounds) { return '本次协作已达到轮数上限；发送新消息可开始新一轮协作' }
    this.running = true
    this.stopped = false
    control.stopped = false
    const messages: ChatCompletionMessage[] = []
    const responseKeys: string[] = []
    const revisionNotes:string[]=[]
    for (const message of history) {
      if (!message.isError && message.collaborationId === control.runId && message.role === 'assistant') {
        responseKeys.push(this.responseKey(message.content))
      }
    }
    for (const message of proseHistoryWindow(history)) {
      if (message.isError) { continue }
      messages.push(new ChatCompletionMessage(message.role, message.agentName.length > 0 ? `${message.agentName}：${message.content}` : message.content))
    }
    const repliesPerRound = Math.min(control.maxRepliesPerRound, enabled.length)
    const targetRound = control.manualContinue ? Math.min(control.currentRound + 1, control.maxRounds) : control.maxRounds
    try {
      while (control.currentRound < targetRound) {
        if (this.stopped) { break }
        // 回复数量少于参与人数时轮换发言人，避免 AI 2/3 永远没有机会。
        const ordinal = control.currentRound * repliesPerRound + control.nextReply
        const agent = enabled[ordinal % enabled.length]
        const roleName = agent.roleName.trim() || `AI ${agent.slotIndex + 1}`
        let prepared: CollaborationTurn | undefined
        if (prepareTurn !== undefined) {
          const cancelledPreparation = new Promise<CollaborationTurn>((_resolve, reject) => {
            this.rejectPending = () => reject(new Error('协作已停止'))
          })
          try { prepared = await Promise.race([prepareTurn(agent), cancelledPreparation]) }
          finally { this.rejectPending = undefined }
        }
        if (this.stopped) { break }
        const agentConfig: AiConfig = prepared?.config ?? {
          requestScope:'conversation-reply',audit:config.audit,
          apiKey: config.apiKey, baseUrl: config.baseUrl, model: agent.model.trim() || config.model, connectionOptions: config.connectionOptions,
          systemPrompt: `${config.systemPrompt ?? DEFAULT_SYSTEM_PROMPT}\n\n本次发言身份：${roleName}。`,
          maxTokens: config.maxTokens,
          writingStyle: config.writingStyle,
          dialogueRewrite:config.dialogueRewrite,
          modelContexts:config.modelContexts,onContextWindow:config.onContextWindow,
          systemPanel: config.systemPanel,
          replyRange: config.replyRange
        }
        const cancelled = new Promise<AiCompletionResult>((_resolve, reject) => { this.rejectPending = () => reject(new Error('协作已停止')) })
        let completion: AiCompletionResult
        const recent=messages.slice(-RAW_HISTORY_MESSAGES)
        const activeInput=messages.slice().reverse().find((message)=>message.role==='user')
        if(activeInput!==undefined&&!recent.includes(activeInput)){recent.splice(0,1,activeInput)}
        try { completion = await Promise.race([this.provider.complete(agentConfig, prepared?.messages ?? recent), cancelled]) }
        catch (error) {
          if (this.stopped) { break }
          control.stopped = true
          if (error instanceof Error) { throw error }
          throw new Error(String(error))
        }
        finally { this.rejectPending = undefined }
        if (this.stopped) { break } // 取消后到达的结果不显示、不入库。
        const key = this.responseKey(completion.content)
        if (responseKeys.indexOf(key) >= 0) { control.stopped = true; return '检测到重复回复，协作已停止；可发送新消息调整方向' }
        const reply = new ChatMessage(completion.content, 'assistant', Date.now(), undefined, false, completion.reasoning)
        reply.agentSlot = agent.slotIndex
        reply.agentName = roleName
        reply.agentAvatar = agent.avatarUri
        reply.agentColor = agent.bubbleColor
        reply.agentModel = agentConfig.model
        reply.collaborationId = control.runId
        reply.collaborationRound = control.currentRound + 1
        const previousRound = control.currentRound
        const previousReply = control.nextReply
        control.nextReply += 1
        if (control.nextReply >= repliesPerRound) { control.currentRound += 1; control.nextReply = 0 }
        try { await saveReply(reply, control, prepared?.token,completion.replyDrafts,completion.plotCheckpoint) }
        catch (error) {
          control.currentRound = previousRound
          control.nextReply = previousReply
          control.stopped = true
          if (error instanceof Error) { throw error }
          throw new Error(String(error))
        }
        responseKeys.push(key)
        if(completion.dialogueNote){revisionNotes.push(`${roleName}：${completion.dialogueNote}`)}
        if(completion.contextNote){revisionNotes.push(`${roleName}：${completion.contextNote}`)}
        messages.push(new ChatCompletionMessage('assistant', `${roleName}：${reply.content}`))
      }
      if (this.stopped) { control.stopped = true; return '协作已停止，已保存的回复保留' }
      const status=control.currentRound >= control.maxRounds ? `本次协作完成，共 ${control.currentRound} 轮` : `第 ${control.currentRound} 轮完成，点击继续协作或发送新消息`
      return [status,...revisionNotes].join(' · ')
    } catch (error) {
      control.stopped = true
      if (this.stopped) { return '协作已停止，已保存的回复保留' }
      throw new Error(error instanceof Error ? error.message : String(error))
    } finally {
      this.rejectPending = undefined
      this.running = false
    }
  }

  private responseKey(content: string): string { return content.replace(/\s+/g, '').toLowerCase() }
}
