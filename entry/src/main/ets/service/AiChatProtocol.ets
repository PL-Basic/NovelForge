import { AiTokenUsage,cleanAiTokenUsage,mergeAiTokenUsage } from '../model/AiTokenUsage'
export interface AiChatMessagePayload { content?: string; reasoning_content?: string; refusal?: string | null }
export interface AiChatChoicePayload {
  index?: number
  message?: AiChatMessagePayload
  delta?: AiChatMessagePayload
  text?: string
  reasoning_content?: string
  finish_reason?: string | null
}
export interface AiChatErrorPayload { message?: string; code?: string; type?: string }
export interface AiChatPayload {
  usage?:AiTokenUsage
  choices?: AiChatChoicePayload[]
  error?: AiChatErrorPayload
  complete?: boolean
  partial?: boolean
  streamError?: string
  responseEnd?: string
}

/** Preserve standard multiline SSE; also accept gateways emitting one complete JSON per data line. */
function eventPayloads(event: string): string[] {
  const lines = event.split('\n').filter((line: string) => line.startsWith('data:'))
    .map((line: string) => line.slice(5).replace(/^ /, ''))
  if (lines.length <= 1) { return lines }
  const joined = lines.join('\n')
  try { JSON.parse(joined); return [joined] } catch (_) { /* Test independent complete frames next. */ }
  // A damaged final line must not discard earlier complete JSON frames.
  const first = lines.find((line: string) => line.trim().length > 0) ?? ''
  if (first.trim() === '[DONE]') { return lines }
  try { JSON.parse(first); return lines } catch (_) { return [joined] }
}

/** Successful reception; responseEnd retains whether the provider or HTTP supplied the end signal. */
export function aiChatReplyComplete(payload: AiChatPayload): boolean {
  return payload.complete === true && payload.partial !== true
}

/** Provider flags only; error prose is neither a classifier nor data for another model. */
export function aiChatPayloadRefused(payload: AiChatPayload): boolean {
  const choice = payload?.choices?.[0]
  return choice?.finish_reason === 'content_filter' ||
    (typeof choice?.message?.refusal === 'string' && choice.message.refusal.trim().length > 0) ||
    ['content_filter', 'content_policy_violation', 'safety_violation'].indexOf(payload?.error?.code ?? '') >= 0 ||
    ['content_filter', 'content_policy_violation', 'safety_violation'].indexOf(payload?.error?.type ?? '') >= 0
}

/** httpEnded requires a successful HTTP response AND dataEnd, without a transport error. */
export function parseAiChatPayload(text: string, streaming: boolean, httpEnded: boolean = false): AiChatPayload {
  text = text.replace(/^\uFEFF/, '')
  if (!streaming || !/^\s*(data:|event:|:)/.test(text)) {
    const payload = JSON.parse(text) as AiChatPayload
    payload.usage=cleanAiTokenUsage(payload.usage)
    payload.complete = true
    payload.partial = false
    payload.responseEnd = 'json'
    return payload
  }

  let content = ''
  let reasoning = ''
  let finish = ''
  let done = false
  let frames = 0
  let streamError = ''
  let damaged = false
  let usage:AiTokenUsage|undefined
  const events = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n\n')
  for (const event of events) {
    for (const data of eventPayloads(event)) {
    if (!data.trim()) { continue }
    if (done) { streamError = 'SSE 结束标记后仍收到数据'; continue }
    if (data.trim() === '[DONE]') { done = true; continue }

    let payload: AiChatPayload
    try {
      payload = JSON.parse(data) as AiChatPayload
    } catch (_) {
      if (content.length > 0 || reasoning.length > 0) { damaged = true; streamError = '服务返回的数据中有无法解析的片段，正文可能缺失'; continue }
      throw new Error('SSE 数据格式异常')
    }
    if (payload === null || typeof payload !== 'object') {
      if (content.length > 0 || reasoning.length > 0) { damaged = true; streamError = '服务返回的数据中有无法解析的片段，正文可能缺失'; continue }
      throw new Error('SSE 数据格式异常')
    }
    if (payload.error !== undefined) {
      if (content.length > 0 || reasoning.length > 0) { damaged = true; streamError = '服务在返回部分正文后报告错误'; continue }
      throw new Error('流式服务返回错误，请检查模型、额度和接口配置')
    }

    frames++
    usage=mergeAiTokenUsage(usage,payload.usage)
    const choice = payload.choices?.find((item: AiChatChoicePayload) => item.index === undefined || item.index === 0)
    if (choice === undefined) { continue }
    const delta = choice.delta ?? choice.message
    const piece = delta?.content ?? choice.text ?? ''
    const thought = delta?.reasoning_content ?? choice.reasoning_content ?? ''
    if (typeof piece !== 'string' || typeof thought !== 'string') {
      if (content.length > 0 || reasoning.length > 0) { damaged = true; streamError = '服务返回的正文片段格式异常，正文可能缺失'; continue }
      throw new Error('SSE 正文格式异常')
    }
    content += piece
    reasoning += thought
    if (choice.finish_reason) { finish = choice.finish_reason }
    }
  }

  if (frames === 0 || (content.length === 0 && reasoning.length === 0)) {
    throw new Error('SSE 未返回可用正文')
  }
  // Some compatible gateways finish a valid HTTP body without an application marker.
  // Accept that reception only when the caller verified the transport ended normally.
  // Do not manufacture finish_reason=stop or infer completion from prose punctuation.
  const complete = !damaged && (done || finish.length > 0 || httpEnded)
  if (!complete && !streamError) { streamError = '连接未确认正常收完，且服务未返回结束标记或结束原因' }
  return {
    usage:usage,
    choices: [{ message: { content: content, reasoning_content: reasoning }, finish_reason: finish }],
    complete: complete,
    partial: !complete,
    streamError: streamError,
    responseEnd: !complete ? '' : done ? 'done' : finish.length > 0 ? 'finish_reason' : 'http_end'
  }
}
