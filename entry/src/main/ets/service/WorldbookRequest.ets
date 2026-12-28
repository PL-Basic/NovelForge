import { OrdinaryContextPacket } from '../model/NovelProgress'
import { AiConfig, ChatCompletionMessage } from './AiClient'
import { ChatMessage } from '../model/ChatMessage'
import { ReplyLengthRange } from './ReplyLengthPolicy'
import { DEFAULT_REPLY_OUTPUT_TOKENS } from './ReplyOutputBudget'
import { writerPresentationSections } from './NarrativeRequestConfig'
import { proseHistoryWindow } from './ProseHistoryWindow'
import { worldbookControlledNames } from '../model/WorldbookAgency'
import { PLAYER_DIALOGUE_GUIDANCE } from './NarrativeTaskSkills'
import { ReplyPromptSection } from '../model/AiReplyInspection'

/** Keep actual branch messages; the selector never supplies generated scene state. */
export function worldbookMessages(packet: OrdinaryContextPacket): ChatCompletionMessage[] {
  return worldbookHistory(packet).map((message)=>new ChatCompletionMessage(message.role,message.content))
}

/** Same ID-bearing snapshot used for wire history and reference deduplication. */
export function worldbookHistory(packet: OrdinaryContextPacket): ChatMessage[] {
  if(packet.worldTurn===null){return proseHistoryWindow(packet.history,packet.automatic?.organizedMessageIds??[])}
  const current=packet.history.find((m)=>m.id===packet.inputMessageId && m.role==='user')
  if(current===undefined){throw new Error('本轮用户消息已不存在')}
  if(packet.worldTurn.task==='answer'){return [current]}
  const valid=packet.history.filter((message)=>!message.isError && message.id<=Math.max(current.id,packet.token.headMessageId) &&
    (message.id===current.id || !packet.worldTasks.some((task)=>task.messageId===message.id && (task.task==='answer' || task.task==='hypothesis'))))
  const recent=proseHistoryWindow(valid,packet.automatic?.organizedMessageIds??[])
  if(!recent.some((message)=>message.id===current.id)) { recent.push(current) }
  return recent
}

/** A factual author answer has its own task prompt and natural length, independent of story style. */
export function worldbookConfig(packet: OrdinaryContextPacket, config: AiConfig, role: string = '', vocabulary: string = ''): AiConfig {
  // A standalone card keeps its own world setup and the shared writer task.
  // It must not be replaced by the imported-novel-only writer instructions.
  if(packet.worldTurn===null || packet.progress===undefined){return config}
  if(packet.worldTurn.task==='story' || packet.worldTurn.task==='auto'){
    const persona = packet.personaType === 'god' ? '' : packet.personaName
    const controlled = worldbookControlledNames(packet.setup, persona)
    const sections = writerPresentationSections(packet.perspective)
    if (controlled.length > 0) { sections.push(new ReplyPromptSection('玩家角色如何参与', `\n\n${PLAYER_DIALOGUE_GUIDANCE}`)) }
    if (role) { sections.push(new ReplyPromptSection('发言身份', `\n本次发言身份：${role}。`)) }
    if (vocabulary.trim()) {
      sections.push(new ReplyPromptSection('词库', `\n可用词库（仅作表达参考）：${vocabulary.substring(0,2400)}`))
    }
    sections.push(new ReplyPromptSection('世界书任务与本轮资料', `\n\n${packet.context}`))
    return {apiKey:config.apiKey,baseUrl:config.baseUrl,model:config.model,connectionOptions:config.connectionOptions,requestScope:'conversation-reply',audit:config.audit,
      systemPrompt: sections.map((section) => section.content).join(''), systemPromptSections: sections, recurringExpressionNote: true,
      writingStyle:config.writingStyle,dialogueExamples:config.dialogueExamples,dialogueRewrite:config.dialogueRewrite,systemPanel:config.systemPanel,modelContexts:config.modelContexts,onContextWindow:config.onContextWindow,maxTokens:config.maxTokens ?? DEFAULT_REPLY_OUTPUT_TOKENS,
      replyRange:config.replyRange===undefined ? new ReplyLengthRange() : new ReplyLengthRange(0,config.replyRange.maxChars),
      temperature:config.temperature,thinking:config.thinking,readTimeoutMs:config.readTimeoutMs}
  }
  return {apiKey:config.apiKey,baseUrl:config.baseUrl,model:config.model,connectionOptions:config.connectionOptions,requestScope:'conversation-reply',audit:config.audit,
    systemPrompt:packet.context,systemPanel:config.systemPanel,modelContexts:config.modelContexts,onContextWindow:config.onContextWindow,maxTokens:config.maxTokens ?? DEFAULT_REPLY_OUTPUT_TOKENS,replyRange:new ReplyLengthRange()}
}
