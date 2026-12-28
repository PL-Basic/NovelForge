export class ReplyPromptSection {
  label: string
  content: string

  constructor(label: string, content: string) {
    this.label = label
    this.content = content
  }
}

export interface InspectedReplyMessage {
  role: 'system' | 'user' | 'assistant'
  content: string
}

export class AiReplyInspection {
  id: string
  sections: ReplyPromptSection[]
  messages: InspectedReplyMessage[]
  response: string = ''

  constructor(id: string, sections: ReplyPromptSection[], messages: InspectedReplyMessage[]) {
    this.id = id
    this.sections = sections
    this.messages = messages
  }
}

/** A single explicitly enabled conversation per app process. No writes to database or logs. */
let conversation = ''
const recent: AiReplyInspection[] = []

export function replyInspectionEnabled(conversationId: string): boolean {
  return conversationId.length > 0 && conversationId === conversation
}

export function setReplyInspection(conversationId: string, enabled: boolean): void {
  if (enabled && conversationId.length > 0) {
    if (replyInspectionEnabled(conversationId)) { return }
    conversation = conversationId
  } else {
    if (!replyInspectionEnabled(conversationId)) { return }
    conversation = ''
  }
  recent.length = 0
}

export function captureReplyInspection(conversationId: string, id: string, sections: ReplyPromptSection[],
  messages: InspectedReplyMessage[], apiKey: string): void {
  if (!replyInspectionEnabled(conversationId)) { return }
  const snapshot = new AiReplyInspection(id,
    sections.map((section): ReplyPromptSection => new ReplyPromptSection(section.label, redact(section.content, apiKey))),
    messages.map((message): InspectedReplyMessage => ({ role: message.role, content: redact(message.content, apiKey) })))
  recent.unshift(snapshot)
  if (recent.length > 4) { recent.pop() }
}

export function captureReplyInspectionResponse(conversationId: string, id: string, response: string, apiKey: string): void {
  const snapshot = readReplyInspection(conversationId, id)
  if (snapshot !== undefined) { snapshot.response = redact(response, apiKey) }
}

function redact(content: string, apiKey: string): string {
  return apiKey ? content.split(apiKey).join('[API Key 已隐藏]') : content
}

export function readReplyInspection(conversationId: string, id: string): AiReplyInspection | undefined {
  if (!replyInspectionEnabled(conversationId)) { return undefined }
  return recent.find((snapshot) => snapshot.id === id)
}
