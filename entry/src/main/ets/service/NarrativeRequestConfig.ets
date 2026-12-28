import { NarrativeContextPacket } from '../model/NarrativeScene'
import { worldbookControlledNames } from '../model/WorldbookAgency'
import { AiConfig } from './AiClient'
import { narrativeTaskPrompt, WRITER_EXPRESSION } from './NarrativeTaskSkills'
import { ReplyPromptSection } from '../model/AiReplyInspection'

/** A saved preference applies to narration when the current turn does not establish a viewpoint. */
export function narrativePerspectiveInstruction(perspective: 'first' | 'second' | 'third'): string {
  const person = perspective === 'first' ? '第一人称' : perspective === 'second' ? '第二人称' : '第三人称'
  return `\n\n代词按说话者理解。本轮明确指定的人称优先；玩家用第一人称叙述动作时接着用第一人称，其余沿用场景，未确定时用${person}。`
}

/** Shared by the visible ordinary-chat entry and its wire-level trial. User settings and evidence remain intact. */
export function buildOrdinarySystemPrompt(storyContext: string, perspective: 'first' | 'second' | 'third', vocabularyContext: string,
  personaType: 'character' | 'custom' | 'god', personaName: string, setup: string): string {
  return ordinaryPromptSections(storyContext, perspective, vocabularyContext, personaType, personaName, setup)
    .map((section) => section.content).join('')
}

export function writerPresentationSections(perspective: 'first' | 'second' | 'third'): ReplyPromptSection[] {
  return [new ReplyPromptSection('叙述视角', narrativePerspectiveInstruction(perspective)),
    new ReplyPromptSection('正文表达', `\n\n${WRITER_EXPRESSION}`)]
}

export function ordinaryPromptSections(storyContext: string, perspective: 'first' | 'second' | 'third', vocabularyContext: string,
  personaType: 'character' | 'custom' | 'god', personaName: string, setup: string): ReplyPromptSection[] {
  const controlled = worldbookControlledNames(setup, '')
  const sections = [new ReplyPromptSection('正文任务', narrativeTaskPrompt('writer', controlled.length > 0)),
    ...writerPresentationSections(perspective)]
  if (vocabularyContext.trim().length > 0) {
    sections.push(new ReplyPromptSection('词库', `\n\n可用词库（仅作表达参考）：${vocabularyContext.substring(0, 2400)}`))
  }
  if (setup.trim().length > 0) {
    sections.push(new ReplyPromptSection('会话设定', `\n\n本次会话设定：\n${setup.trim()}`))
  }
  if (storyContext.length > 0) { sections.push(new ReplyPromptSection('故事资料', `\n\n${storyContext}`)) }
  return sections
}

export function managedPromptSections(context: string, perspective: 'first' | 'second' | 'third', userControlled: boolean): ReplyPromptSection[] {
  return [new ReplyPromptSection('正文任务', narrativeTaskPrompt('writer', userControlled)),
    ...writerPresentationSections(perspective),
    new ReplyPromptSection('角色场景与资料', `\n\n${context}`)]
}

/** 复用网络、长度及独立表达参考；旧共享 systemPrompt/人物背景不进入严格角色请求。 */
export function buildNarrativeRequestConfig(packet: NarrativeContextPacket, base: AiConfig,
  model: string = '', perspective: 'first' | 'second' | 'third' = 'third'): AiConfig {
  const sections = managedPromptSections(packet.context, perspective, packet.userId !== null)
  return { apiKey: base.apiKey, baseUrl: base.baseUrl, model: model.trim() || base.model, connectionOptions: base.connectionOptions,
    requestScope: 'conversation-reply',audit:base.audit,
    systemPrompt: sections.map((section) => section.content).join(''), systemPromptSections: sections, recurringExpressionNote: true,
    maxTokens: base.maxTokens, replyRange: base.replyRange, writingStyle: base.writingStyle,dialogueRewrite:base.dialogueRewrite,systemPanel:base.systemPanel,modelContexts:base.modelContexts,onContextWindow:base.onContextWindow }
}
