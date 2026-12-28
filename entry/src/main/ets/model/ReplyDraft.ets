/** Exact model-returned body; separate from review text, message revisions and hidden reasoning. */
export class ReplyDraft {
  requestId: number
  completionId: number
  model: string
  content: string
  finishReason: string
  startedAt: number
  milliseconds: number
  maxTokens: number
  /** Absent on older archives; http_end records normal receipt without claiming a model stop. */
  responseEnd?: string
  constructor(requestId: number, completionId: number, model: string, content: string, finishReason: string,
    startedAt: number, milliseconds: number, maxTokens: number) {
    this.requestId = requestId; this.completionId = completionId; this.model = model; this.content = content
    this.finishReason = finishReason; this.startedAt = startedAt; this.milliseconds = milliseconds; this.maxTokens = maxTokens
  }
}

/** Copy only the declared fields: transport/config extensions must never become archive metadata. */
export function copyReplyDrafts(drafts: ReplyDraft[]): ReplyDraft[] {
  if (!Array.isArray(drafts) || drafts.length > 2) { throw new Error('生成原稿数量无效') }
  let previousRequest = 0; let previousCompletion = 0
  return drafts.map((draft: ReplyDraft): ReplyDraft => {
    if (draft === undefined || draft === null || !Number.isSafeInteger(draft.requestId) || draft.requestId <= previousRequest ||
      !Number.isSafeInteger(draft.completionId) || draft.completionId <= previousCompletion ||
      typeof draft.model !== 'string' || !draft.model.trim() || draft.model.length > 256 ||
      typeof draft.content !== 'string' || !draft.content.length || typeof draft.finishReason !== 'string' || draft.finishReason.length > 128 ||
      !Number.isSafeInteger(draft.startedAt) || draft.startedAt < 0 || !Number.isSafeInteger(draft.milliseconds) || draft.milliseconds < 0 ||
      !Number.isSafeInteger(draft.maxTokens) || draft.maxTokens <= 0) { throw new Error('生成原稿元数据无效') }
    previousRequest = draft.requestId; previousCompletion = draft.completionId
    const copy = new ReplyDraft(draft.requestId, draft.completionId, draft.model, draft.content, draft.finishReason,
      draft.startedAt, draft.milliseconds, draft.maxTokens)
    if (['json', 'done', 'finish_reason', 'http_end'].indexOf(draft.responseEnd ?? '') >= 0) { copy.responseEnd = draft.responseEnd }
    return copy
  })
}

export interface ReplyDraftArchive {
  conversationId: string; messageId: number; generatedRevision: number; currentRevision: number
  generatedText: string; currentText: string; drafts: ReplyDraft[]
}
