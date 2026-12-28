import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { util } from '@kit.ArkTS'
import { NarrativeTextScope } from './NarrativeTextScope'

export const PROSE_EDITOR_VERSION: string = 'prose-editor-v1'
export interface ProseEditBinding {
  conversationId: string; branchVersion: number; draftId: string; sourceHash: string
  contextSnapshotId: string; styleVersion: string; ruleSetVersion: string; editorVersion: string
}
export interface ProseProtectedSpan { start: number; end: number; reason: string }
export interface ProseEditCandidate {
  id: string; ruleId: string; ruleVersion: string; start: number; end: number
  before: string; after: string; reason: string; mode: 'automatic' | 'suggestion'
}
export interface ProseEditInput {
  binding: ProseEditBinding; text: string; candidates: ProseEditCandidate[]; protectedSpans: ProseProtectedSpan[]
}
export interface ProseEditDecision { candidate: ProseEditCandidate; status: 'applied' | 'suggested' | 'kept'; reason: string }
export interface ProseAppliedEdit { candidate: ProseEditCandidate; outputStart: number; outputEnd: number }
export interface ProseEditResult {
  binding: ProseEditBinding; originalText: string; finalText: string; finalHash: string
  decisions: ProseEditDecision[]; applied: ProseAppliedEdit[]
}

export async function proseTextHash(text: string): Promise<string> {
  // This device's native Md.update rejects a zero-length DataBlob.
  // Preserve the standard SHA-256 identity for the empty byte sequence.
  if (text.length === 0) { return 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855' }
  const md = cryptoFramework.createMd('SHA256')
  await md.update({ data: new util.TextEncoder().encodeInto(text) })
  let value = ''
  for (const byte of (await md.digest()).data) { value += byte.toString(16).padStart(2, '0') }
  return value
}

function boundary(text: string, offset: number): boolean {
  if (!Number.isSafeInteger(offset) || offset < 0 || offset > text.length) { return false }
  if (offset === 0 || offset === text.length) { return true }
  const left = text.charCodeAt(offset - 1); const right = text.charCodeAt(offset)
  return !(left >= 0xD800 && left <= 0xDBFF && right >= 0xDC00 && right <= 0xDFFF) &&
    !(left === 13 && right === 10)
}
function wellFormed(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i)
    if (c >= 0xD800 && c <= 0xDBFF) {
      const next = text.charCodeAt(++i)
      if (!(next >= 0xDC00 && next <= 0xDFFF)) { return false }
    } else if (c >= 0xDC00 && c <= 0xDFFF) { return false }
  }
  return true
}
/** Complex clusters are conservatively protected rather than implementing partial grapheme segmentation. */
function simpleCharacter(text: string): boolean {
  const c = text.codePointAt(0) ?? -1
  // These combining tone marks live inside the otherwise ordinary CJK
  // punctuation block; preserve their base and neighbouring cluster too.
  if (c >= 0x302A && c <= 0x302F) { return false }
  return c === 9 || c === 10 || c === 13 || (c >= 0x20 && c <= 0x7E) ||
    (c >= 0x3400 && c <= 0x9FFF) || (c >= 0x3000 && c <= 0x303F) ||
    (c >= 0xFF01 && c <= 0xFF60) || '“”‘’—…'.includes(text)
}
function validateBinding(binding: ProseEditBinding): void {
  if (binding === undefined || binding === null || !Number.isSafeInteger(binding.branchVersion) || binding.branchVersion < 0 ||
    binding.editorVersion !== PROSE_EDITOR_VERSION || !/^[0-9a-f]{64}$/.test(binding.sourceHash)) { throw new Error('prose_edit_invalid_binding') }
  for (const value of [binding.conversationId, binding.draftId, binding.contextSnapshotId, binding.styleVersion, binding.ruleSetVersion]) {
    if (typeof value !== 'string' || !value.trim() || value.length > 256) { throw new Error('prose_edit_invalid_binding') }
  }
}
function compareCandidates(a: ProseEditCandidate, b: ProseEditCandidate): number {
  return a.start - b.start || a.end - b.end || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
}
function conflict(a: ProseEditCandidate, b: ProseEditCandidate): boolean {
  if (a.start === a.end) { return a.start >= b.start && a.start <= b.end }
  if (b.start === b.end) { return b.start >= a.start && b.start <= a.end }
  return a.start < b.end && b.start < a.end
}
function touches(candidate: ProseEditCandidate, span: ProseProtectedSpan): boolean {
  return candidate.start === candidate.end ? candidate.start >= span.start && candidate.start <= span.end :
    candidate.start < span.end && span.start < candidate.end
}

export function proseProtectionSpans(text: string, supplied: ProseProtectedSpan[]): ProseProtectedSpan[] {
  const spans: ProseProtectedSpan[] = supplied.map((s): ProseProtectedSpan => ({ start: s.start, end: s.end, reason: s.reason }))
  for (const span of spans) {
    if (!boundary(text, span.start) || !boundary(text, span.end) || span.start >= span.end || typeof span.reason !== 'string' || !span.reason) {
      throw new Error('prose_edit_invalid_protection')
    }
  }
  // Curly single quotation marks use the same-width double-quote scanner, retaining exact offsets.
  const quoted = NarrativeTextScope.read(text.replace(/‘/g, '“').replace(/’/g, '”'))
  if (quoted.unbalanced && text.length > 0) { spans.push({ start: 0, end: text.length, reason: 'unbalanced_quotes' }) }
  else { for (const q of quoted.quotes) { spans.push({ start: q.start, end: q.end, reason: 'quoted_text' }) } }
  let position = 0; let previousStart = 0
  const points: string[] = []
  for (const c of text) { points.push(c) }
  for (let index = 0; index < points.length; index++) {
    const c = points[index]
    if (!simpleCharacter(c)) {
      spans.push({ start: previousStart, end: Math.min(text.length, position + c.length + (points[index + 1]?.length ?? 0)), reason: 'complex_unicode' })
    }
    previousStart = position; position += c.length
  }
  // Preserve Markdown lines conservatively. Unclosed fenced code protects all following lines.
  let lineStart = 0; let fence = ''; let fenceWidth = 0
  while (lineStart < text.length) {
    let lineEnd = text.indexOf('\n', lineStart)
    if (lineEnd < 0) { lineEnd = text.length } else { lineEnd++ }
    const line = text.substring(lineStart, lineEnd)
    const marker = /^ {0,3}(`{3,}|~{3,})/.exec(line)
    if (fence) {
      spans.push({ start: lineStart, end: lineEnd, reason: 'markdown_code' })
      if (marker !== null && marker[1].charAt(0) === fence && marker[1].length >= fenceWidth &&
        line.substring(marker[0].length).trim().length === 0) { fence = ''; fenceWidth = 0 }
    } else if (marker !== null) {
      fence = marker[1].charAt(0); fenceWidth = marker[1].length
      spans.push({ start: lineStart, end: lineEnd, reason: 'markdown_code' })
    } else if (/[`'\[\]<>#*_{}|~]/.test(line) || /^(?: {4}|\t)/.test(line) ||
      /^\s*(?:[-+]\s|\d+[.)]\s)/.test(line) || /^ {0,3}(?:[-=]\s*){3,}$/.test(line.trimEnd())) {
      spans.push({ start: lineStart, end: lineEnd, reason: 'markdown_structure' })
    }
    lineStart = lineEnd
  }
  const urls = /https?:\/\/[^\s<>"“”]+/g
  let match = urls.exec(text)
  while (match !== null) {
    spans.push({ start: match.index, end: match.index + match[0].length, reason: 'url' }); match = urls.exec(text)
  }
  return spans.sort((a, b) => a.start - b.start || a.end - b.end || (a.reason < b.reason ? -1 : a.reason > b.reason ? 1 : 0))
}

/** Experimental engine only. The caller must supply trusted, versioned rule candidates; no rules are inferred here. */
export async function applyProseEdits(input: ProseEditInput): Promise<ProseEditResult> {
  // Capture before first await; asynchronous hashing must not let a later mutation change the job.
  const captured = JSON.parse(JSON.stringify(input)) as ProseEditInput
  validateBinding(captured.binding)
  const text = captured.text
  if (typeof text !== 'string' || text.length > 200000 || !wellFormed(text) || !Array.isArray(captured.candidates) ||
    captured.candidates.length > 512 || !Array.isArray(captured.protectedSpans) || captured.protectedSpans.length > 2048) {
    throw new Error('prose_edit_invalid_input')
  }
  if (await proseTextHash(text) !== captured.binding.sourceHash) { throw new Error('prose_edit_source_changed') }
  const protections = proseProtectionSpans(text, captured.protectedSpans)
  const candidates = captured.candidates.sort(compareCandidates)
  const ids: string[] = []
  for (const c of candidates) {
    if (typeof c.id !== 'string' || !c.id || ids.indexOf(c.id) >= 0 ||
      typeof c.ruleId !== 'string' || !c.ruleId || typeof c.ruleVersion !== 'string' || !c.ruleVersion ||
      typeof c.reason !== 'string' || !c.reason || (c.mode !== 'automatic' && c.mode !== 'suggestion') ||
      typeof c.before !== 'string' || typeof c.after !== 'string' || !wellFormed(c.after) ||
      !boundary(text, c.start) || !boundary(text, c.end) || c.end < c.start || c.after.length > 1024 ||
      text.substring(c.start, c.end) !== c.before || /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(c.after)) {
      throw new Error('prose_edit_invalid_candidate')
    }
    ids.push(c.id)
  }
  const decisions: ProseEditDecision[] = []
  for (const c of candidates) {
    let reason = ''; let status: 'applied' | 'suggested' | 'kept' = 'applied'
    if (c.before === c.after) { reason = 'unchanged'; status = 'kept' }
    else if (c.mode === 'suggestion') { reason = 'suggestion_only'; status = 'suggested' }
    else {
      const protectedSpan = protections.find((s) => touches(c, s))
      if (protectedSpan !== undefined) { reason = protectedSpan.reason; status = 'suggested' }
      else if (/[`'"\[\]<>#*_{}|~+=“”‘’「」『』-]/.test(c.after)) { reason = 'structure_replacement'; status = 'suggested' }
      else {
        for (const character of c.after) {
          if (!simpleCharacter(character)) { reason = 'complex_replacement'; status = 'suggested'; break }
        }
      }
    }
    decisions.push({ candidate: c, status, reason })
  }
  // Evaluate conflict groups against a fixed eligible set, so traversal order cannot select a winner.
  const eligible = decisions.filter((d) => d.status === 'applied')
  for (const decision of eligible) {
    if (eligible.some((other) => other !== decision && conflict(decision.candidate, other.candidate))) {
      decision.status = 'suggested'; decision.reason = 'overlap'
    }
  }
  const applied: ProseAppliedEdit[] = []; let delta = 0; let finalText = text
  for (const decision of decisions.filter((d) => d.status === 'applied')) {
    const c = decision.candidate; const start = c.start + delta
    applied.push({ candidate: c, outputStart: start, outputEnd: start + c.after.length })
    delta += c.after.length - (c.end - c.start)
  }
  for (let i = applied.length - 1; i >= 0; i--) {
    const c = applied[i].candidate; finalText = finalText.substring(0, c.start) + c.after + finalText.substring(c.end)
  }
  // A harmless-looking replacement can create syntax by joining its neighbours
  // (e.g. "1甲正文" -> "1. 正文", or deleting the escape before a quote).
  // Check the composed output once. Keep the whole automatic batch as suggestions
  // if its output touches protected syntax; do not iterate or choose a partial draft.
  if (applied.length > 0) {
    const outputProtections = proseProtectionSpans(finalText, [])
    if (applied.some((edit) => outputProtections.some((span) =>
      edit.outputStart === edit.outputEnd ? edit.outputStart >= span.start && edit.outputStart <= span.end :
        edit.outputStart < span.end && span.start < edit.outputEnd))) {
      for (const decision of decisions) {
        if (decision.status === 'applied') { decision.status = 'suggested'; decision.reason = 'output_structure' }
      }
      applied.splice(0, applied.length); finalText = text
    }
  }
  return { binding: captured.binding, originalText: text, finalText, finalHash: await proseTextHash(finalText), decisions, applied }
}

/** Expected binding comes from the caller's saved batch; the store must also check its current message revision. */
export async function undoProseEdits(result: ProseEditResult, currentText: string, expected: ProseEditBinding): Promise<string> {
  const saved = JSON.parse(JSON.stringify(result)) as ProseEditResult
  const expectedBinding = JSON.parse(JSON.stringify(expected)) as ProseEditBinding
  validateBinding(saved.binding); validateBinding(expectedBinding)
  for (const pair of [[saved.binding.conversationId, expectedBinding.conversationId], [saved.binding.draftId, expectedBinding.draftId],
    [saved.binding.sourceHash, expectedBinding.sourceHash], [saved.binding.contextSnapshotId, expectedBinding.contextSnapshotId],
    [saved.binding.styleVersion, expectedBinding.styleVersion], [saved.binding.ruleSetVersion, expectedBinding.ruleSetVersion],
    [saved.binding.editorVersion, expectedBinding.editorVersion]]) {
    if (pair[0] !== pair[1]) { throw new Error('prose_edit_batch_changed') }
  }
  if (saved.binding.branchVersion !== expectedBinding.branchVersion || currentText !== saved.finalText ||
    await proseTextHash(currentText) !== saved.finalHash || await proseTextHash(saved.originalText) !== saved.binding.sourceHash) {
    throw new Error('prose_edit_output_changed')
  }
  // Rebuild from the original positions, also validating a persisted batch before inverse application.
  const replay = await applyProseEdits({ binding: saved.binding, text: saved.originalText,
    candidates: saved.applied.map((e) => e.candidate), protectedSpans: [] })
  if (replay.finalText !== saved.finalText || JSON.stringify(replay.applied) !== JSON.stringify(saved.applied)) {
    throw new Error('prose_edit_batch_changed')
  }
  let restored = currentText
  for (let i = saved.applied.length - 1; i >= 0; i--) {
    const edit = saved.applied[i]
    if (restored.substring(edit.outputStart, edit.outputEnd) !== edit.candidate.after) { throw new Error('prose_edit_output_changed') }
    restored = restored.substring(0, edit.outputStart) + edit.candidate.before + restored.substring(edit.outputEnd)
  }
  if (restored !== saved.originalText) { throw new Error('prose_edit_batch_changed') }
  return restored
}
