/** 表达诊断与故事事实分开：文风风险不等于事实错误，也不参与记忆隔离。 */
export interface ExpressionSpan { id: number; start: number; end: number; text: string }
export interface ExpressionCandidate {
  kind: 'wording' | 'repetition' | 'characterization'
  spanId: number
  otherSpanId: number | null
  reason: string
  editQuote?: string
  replacement?: string
}
export interface ExpressionEnvelope {
  version: string
  incomplete: boolean
  coveredSpanIds: number[]
  candidates: ExpressionCandidate[]
}
export class ExpressionFinding {
  kind: string = ''
  start: number = 0
  end: number = 0
  quote: string = ''
  otherStart: number | null = null
  otherEnd: number | null = null
  otherQuote: string = ''
  reason: string = ''
  edit?: ExpressionTextEdit
}
export class ExpressionReview {
  complete: boolean = false
  findings: ExpressionFinding[] = []
  diagnostic: string = ''
}

/** 只校验覆盖、类型和原文锚点；模型给出的表达意见仍需实际审读，不能当作文笔认证。 */
export function parseExpressionQuality(spans: ExpressionSpan[], data?: ExpressionEnvelope, allowEdits: boolean = false): ExpressionReview {
  const result = new ExpressionReview()
  try {
    const required = spans.filter((s) => s.text.trim().length > 0)
    if (required.length > 192 || data === undefined || data === null || Array.isArray(data) ||
      data.version !== 'expression-checks-v1' || typeof data.incomplete !== 'boolean' ||
      !Array.isArray(data.candidates) || data.candidates.length > 4) { throw new Error('表达诊断缺失或超过预算') }
    const seen: string[] = []
    for (const item of data.candidates) {
      const span = required.find((s) => s.id === item?.spanId)
      const other = required.find((s) => s.id === item?.otherSpanId)
      if (item === null || ['wording', 'repetition', 'characterization'].indexOf(item.kind) < 0 ||
        !Number.isSafeInteger(item.spanId) || span === undefined ||
        (item.otherSpanId !== null && (!Number.isSafeInteger(item.otherSpanId) || other === undefined || item.otherSpanId === item.spanId)) ||
        (item.kind !== 'wording' && other === undefined) ||
        typeof item.reason !== 'string' || !item.reason.trim() || item.reason.length > 240) { throw new Error('表达候选缺少实际正文锚点') }
      const key = `${item.kind}:${item.spanId}:${item.otherSpanId}`
      if (seen.indexOf(key) >= 0) { throw new Error('表达候选重复') }
      seen.push(key)
      const finding = new ExpressionFinding(); finding.kind = item.kind
      finding.start = span.start; finding.end = span.end; finding.quote = span.text; finding.reason = item.reason
      if (other !== undefined) { finding.otherStart = other.start; finding.otherEnd = other.end; finding.otherQuote = other.text }
      if (allowEdits) { finding.edit = readExpressionEdit(span, item) }
      result.findings.push(finding)
    }
    if (!Array.isArray(data.coveredSpanIds) || data.coveredSpanIds.length !== required.length ||
      !data.coveredSpanIds.every((id, index, ids) => Number.isSafeInteger(id) && ids.indexOf(id) === index && required.some((s) => s.id === id))) {
      throw new Error('表达核对遗漏正文或编号无效')
    }
    result.complete = !data.incomplete
    if (data.incomplete) { result.diagnostic = '表达核对声明未完成，已保留有定位的候选' }
  } catch (error) { result.diagnostic = error instanceof Error ? error.message : '表达诊断合同无效' }
  return result
}

export interface ExpressionTextEdit { start: number; end: number; before: string; after: string }
export interface ExpressionLengthBounds { minChars: number; maxChars: number }
export interface ExpressionPatchProof { fromAttempt: number; edits: ExpressionTextEdit[] }
export interface ExpressionPatchResult { content: string; edits: ExpressionTextEdit[] }

function validUnicode(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i)
    if (code >= 0xD800 && code <= 0xDBFF) {
      const next = text.charCodeAt(++i)
      if (!(next >= 0xDC00 && next <= 0xDFFF)) { return false }
    } else if (code >= 0xDC00 && code <= 0xDFFF) { return false }
  }
  return true
}

function safeExpressionReplacement(before: string, after: string): boolean {
  return typeof before === 'string' && typeof after === 'string' && before.trim() === before && after.trim() === after &&
    before.length > 0 && before.length <= 48 && after.length > 0 && after.length <= 64 && before !== after &&
    Math.abs(before.length - after.length) <= 12 && !/[\r\n。！？；.!?;“”「」『』"{}\[\]]/.test(before + after) && validUnicode(before) && validUnicode(after)
}

/** 可选建议必须唯一落在该句，跨句、整段及引号边界编辑均不接纳。 */
function readExpressionEdit(span: ExpressionSpan, item: ExpressionCandidate): ExpressionTextEdit | undefined {
  if (item.kind !== 'wording' || !safeExpressionReplacement(item.editQuote!, item.replacement!)) { return undefined }
  const offset = span.text.indexOf(item.editQuote!)
  if (offset < 0 || span.text.indexOf(item.editQuote!, offset + 1) >= 0) { return undefined }
  return { start: span.start + offset, end: span.start + offset + item.editQuote!.length, before: item.editQuote!, after: item.replacement! }
}

export function validExpressionBounds(bounds?: ExpressionLengthBounds): boolean {
  return bounds === undefined || (bounds !== null && !Array.isArray(bounds) && Number.isSafeInteger(bounds.minChars) &&
    Number.isSafeInteger(bounds.maxChars) && bounds.minChars >= 0 && bounds.maxChars >= 0 && (bounds.maxChars === 0 || bounds.minChars <= bounds.maxChars))
}

function expressionLengthDistance(text: string, bounds: ExpressionLengthBounds): number {
  let count = 0
  for (const character of text) { if (!/\s/.test(character)) { count++ } }
  return Math.max(0, bounds.minChars - count, bounds.maxChars > 0 ? count - bounds.maxChars : 0)
}

/** 模型仅提出替换，工具按实际UTF16原文执行；结果仍必须重新做事实/权限/表达核验。 */
export function buildExpressionPatch(content: string, findings: ExpressionFinding[], bounds?: ExpressionLengthBounds): ExpressionPatchResult | undefined {
  if (!validExpressionBounds(bounds)) { return undefined }
  const edits: ExpressionTextEdit[] = []
  for (const finding of findings) {
    if (finding.kind !== 'wording' || finding.edit === undefined) { continue }
    const e = finding.edit
    if (e === null || !Number.isSafeInteger(finding.start) || !Number.isSafeInteger(finding.end) || finding.start < 0 || finding.end > content.length ||
      content.substring(finding.start, finding.end) !== finding.quote || !Number.isSafeInteger(e.start) || !Number.isSafeInteger(e.end) || e.start < 0 ||
      e.end > content.length || e.start < finding.start || e.end > finding.end ||
      e.end <= e.start || !safeExpressionReplacement(e.before, e.after) || e.end - e.start !== e.before.length ||
      content.substring(e.start, e.end) !== e.before) { return undefined }
    edits.push({ start: e.start, end: e.end, before: e.before, after: e.after })
  }
  if (edits.length === 0 || edits.length > 4 || edits.reduce((sum, e) => sum + e.before.length, 0) > 96) { return undefined }
  edits.sort((a, b) => a.start - b.start)
  for (let i = 1; i < edits.length; i++) { if (edits[i].start < edits[i - 1].end) { return undefined } }
  let result = content
  for (let i = edits.length - 1; i >= 0; i--) {
    const e = edits[i]; result = result.substring(0, e.start) + e.after + result.substring(e.end)
  }
  if (bounds !== undefined && expressionLengthDistance(result, bounds) > expressionLengthDistance(content, bounds)) { return undefined }
  return { content: result, edits: edits }
}
