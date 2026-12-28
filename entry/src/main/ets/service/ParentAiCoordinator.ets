import { ConversationAiAgent } from '../model/ConversationAiAgent'
import { ChatMessage } from '../model/ChatMessage'
import { AiClient, AiCompletionResult, AiConfig, ChatCompletionMessage, DEFAULT_SYSTEM_PROMPT } from './AiClient'

/** 一个角色线程只保存自己的历史；其他角色的原始回复不会写入这里。 */
export class RoleThreadState {
  slotIndex: number
  roleName: string
  history: ChatCompletionMessage[] = []

  constructor(agent: ConversationAiAgent) {
    this.slotIndex = agent.slotIndex
    this.roleName = agent.roleName.trim().length > 0 ? agent.roleName.trim() : `AI ${agent.slotIndex + 1}`
  }
}

export class ParentAiTurnResult {
  directorBrief: string
  childReplies: ChatMessage[]
  finalReply: ChatMessage

  constructor(directorBrief: string, childReplies: ChatMessage[], finalReply: ChatMessage) {
    this.directorBrief = directorBrief
    this.childReplies = childReplies
    this.finalReply = finalReply
  }
}

export interface ParentAiProvider {
  complete(config: AiConfig, messages: ChatCompletionMessage[]): Promise<AiCompletionResult>
}

export class NetworkParentAiProvider implements ParentAiProvider {
  async complete(config: AiConfig, messages: ChatCompletionMessage[]): Promise<AiCompletionResult> {
    return await new AiClient(config).complete(messages)
  }
}

/**
 * 父 AI / 子 AI 原型：用户只面对父 AI 的最终回复，子 AI 各自维护角色线程。
 * 父 AI 先给出本轮导演简报，子 AI 再独立演绎，最后由父 AI 汇总成一条叙事回复。
 */
export class ParentAiCoordinator {
  private readonly provider: ParentAiProvider

  constructor(provider: ParentAiProvider = new NetworkParentAiProvider()) {
    this.provider = provider
  }

  async run(agents: ConversationAiAgent[], threads: RoleThreadState[], userMessage: string,
    context: string, config: AiConfig): Promise<ParentAiTurnResult> {
    const enabled = agents.filter((agent: ConversationAiAgent): boolean => agent.enabled)
    if (enabled.length < 2 || enabled.length > 3) {
      throw new Error('父 AI 模式需要启用 2～3 个角色 AI')
    }
    if (userMessage.trim().length === 0) {
      throw new Error('父 AI 模式不能处理空消息')
    }

    const basePrompt = config.systemPrompt ?? DEFAULT_SYSTEM_PROMPT
    const directorConfig: AiConfig = {
      apiKey: config.apiKey,
      baseUrl: config.baseUrl, connectionOptions: config.connectionOptions,
      model: config.model,
      maxTokens: Math.min(config.maxTokens ?? 2400, 1200),
      systemPrompt: `${basePrompt}\n\n你是本轮叙事导演。只输出给角色 AI 使用的简短场景简报：当前目标、场景变化、必须遵守的已确认事实，以及每个角色应该关注的冲突。不要替任何角色完成最终回复。`
    }
    const directorMessages: ChatCompletionMessage[] = []
    if (context.trim().length > 0) {
      directorMessages.push(new ChatCompletionMessage('system', `仅供导演参考的故事记忆：\n${context}`))
    }
    directorMessages.push(new ChatCompletionMessage('user', userMessage))
    const director = await this.provider.complete(directorConfig, directorMessages)

    const childReplies: ChatMessage[] = []
    for (let index = 0; index < enabled.length; index++) {
      const agent = enabled[index]
      const thread = this.getOrCreateThread(threads, agent)
      const roleName = thread.roleName
      const childConfig: AiConfig = {
        apiKey: config.apiKey,
        baseUrl: config.baseUrl, connectionOptions: config.connectionOptions,
        model: agent.model.trim().length > 0 ? agent.model.trim() : config.model,
        maxTokens: config.maxTokens,
        systemPrompt: `${basePrompt}\n\n你是角色“${roleName}”的专属子 AI。只从这个角色的立场生成一次回应。你看不到其他角色的私有思考，也不能替用户角色决定行动。导演简报只是本轮任务，不是角色记忆。`
      }
      const childMessages: ChatCompletionMessage[] = []
      for (let historyIndex = 0; historyIndex < thread.history.length; historyIndex++) {
        const historyItem = thread.history[historyIndex]
        childMessages.push(new ChatCompletionMessage(historyItem.role, historyItem.content))
      }
      childMessages.push(new ChatCompletionMessage('system', `本轮导演简报：\n${director.content}`))
      childMessages.push(new ChatCompletionMessage('user', userMessage))
      const child = await this.provider.complete(childConfig, childMessages)
      thread.history.push(new ChatCompletionMessage('user', userMessage))
      thread.history.push(new ChatCompletionMessage('assistant', child.content))
      const reply = new ChatMessage(child.content, 'assistant', Date.now(), undefined, false, child.reasoning)
      reply.agentSlot = agent.slotIndex
      reply.agentName = roleName
      reply.agentAvatar = agent.avatarUri
      reply.agentColor = agent.bubbleColor
      reply.agentModel = childConfig.model
      childReplies.push(reply)
    }

    const synthesisConfig: AiConfig = {
      apiKey: config.apiKey,
      baseUrl: config.baseUrl, connectionOptions: config.connectionOptions,
      model: config.model,
      maxTokens: config.maxTokens,
      systemPrompt: `${basePrompt}\n\n你是最终叙事父 AI。综合子角色的公开回应，输出一条连贯的小说回复。`
    }
    const synthesisMessages: ChatCompletionMessage[] = [new ChatCompletionMessage('user', userMessage)]
    for (let index = 0; index < childReplies.length; index++) {
      const reply = childReplies[index]
      synthesisMessages.push(new ChatCompletionMessage('user', `角色 ${reply.agentName} 的公开回应：\n${reply.content}`))
    }
    const final = await this.provider.complete(synthesisConfig, synthesisMessages)
    const finalReply = new ChatMessage(final.content, 'assistant', Date.now(), undefined, false, final.reasoning)
    finalReply.agentSlot = -1
    finalReply.agentName = '叙事导演'
    finalReply.agentColor = '#315EDB'
    finalReply.agentModel = synthesisConfig.model
    return new ParentAiTurnResult(director.content, childReplies, finalReply)
  }

  private getOrCreateThread(threads: RoleThreadState[], agent: ConversationAiAgent): RoleThreadState {
    for (let index = 0; index < threads.length; index++) {
      if (threads[index].slotIndex === agent.slotIndex) {
        return threads[index]
      }
    }
    const created = new RoleThreadState(agent)
    threads.push(created)
    return created
  }
}
