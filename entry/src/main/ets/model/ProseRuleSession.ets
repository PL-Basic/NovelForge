import { ProseEditBinding, ProseEditCandidate, ProseEditResult, ProseProtectedSpan,
  applyProseEdits, undoProseEdits } from './ProseEditCore'

export interface ProseRule {
  id: string; version: string; sourceRef: string; reason: string
  kind: 'literal' | 'sentence-tail-space'; before: string; after: string
}
export interface ProseRuleSet { version: string; rules: ProseRule[] }
export interface ProseRuleInput {
  text: string; binding: ProseEditBinding; ruleSet: ProseRuleSet; protectedSpans: ProseProtectedSpan[]
}
export interface ProseRuleProposal {
  candidate: ProseEditCandidate; sourceRef: string
  eligibility: 'available' | 'blocked' | 'unchanged'; reason: string
}
export interface ProseRulePreview { binding: ProseEditBinding; text: string; proposals: ProseRuleProposal[] }

function validText(value: string, limit: number, empty: boolean = false): boolean {
  if (typeof value !== 'string' || value.length > limit || (!empty && !value.trim()) ||
    /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(value)) { return false }
  for (let i = 0; i < value.length; i++) {
    const unit = value.charCodeAt(i)
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      const next = value.charCodeAt(++i)
      if (!(next >= 0xDC00 && next <= 0xDFFF)) { return false }
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) { return false }
  }
  return true
}
function sameBinding(a: ProseEditBinding, b: ProseEditBinding): boolean {
  return a.conversationId === b.conversationId && a.branchVersion === b.branchVersion && a.draftId === b.draftId &&
    a.sourceHash === b.sourceHash && a.contextSnapshotId === b.contextSnapshotId && a.styleVersion === b.styleVersion &&
    a.ruleSetVersion === b.ruleSetVersion && a.editorVersion === b.editorVersion
}

/** Experimental pure core: no network, database, automatic application or global preference learning. */
export class ProseRuleSession {
  private readonly captured: ProseRuleInput
  private readonly candidates: ProseEditCandidate[] = []

  constructor(input: ProseRuleInput) {
    this.captured = JSON.parse(JSON.stringify(input)) as ProseRuleInput
    const job = this.captured
    if (!job || typeof job.text !== 'string' || job.text.length > 200000 || !job.ruleSet || !job.binding ||
      !Array.isArray(job.protectedSpans) || job.protectedSpans.length > 2048 ||
      !Array.isArray(job.ruleSet.rules) || job.ruleSet.rules.length > 64 ||
      !validText(job.ruleSet.version, 256) || job.ruleSet.version !== job.binding.ruleSetVersion) {
      throw new Error('prose_rules_invalid_input')
    }
    const ids: string[] = []
    for (const rule of job.ruleSet.rules) {
      if (!rule || typeof rule.id !== 'string' || !/^[A-Za-z0-9_.-]{1,80}$/.test(rule.id) || ids.indexOf(rule.id) >= 0 ||
        !validText(rule.version, 256) || !validText(rule.sourceRef, 512) || !validText(rule.reason, 512) ||
        !validText(rule.before, 1024, true) || !validText(rule.after, 1024, true) ||
        (rule.kind !== 'literal' && rule.kind !== 'sentence-tail-space') ||
        (rule.kind === 'literal' && rule.before.length === 0) ||
        (rule.kind === 'sentence-tail-space' && (rule.before !== '' || rule.after !== ''))) {
        throw new Error('prose_rules_invalid_rule')
      }
      ids.push(rule.id)
    }
    // All matches refer to the original text. Overlaps are retained for the core to explain.
    for (const rule of job.ruleSet.rules.slice().sort((a, b) => a.id < b.id ? -1 : a.id > b.id ? 1 : 0)) {
      if (rule.kind === 'literal') {
        let start = job.text.indexOf(rule.before)
        while (start >= 0) {
          this.add(rule, start, rule.before, rule.after)
          start = job.text.indexOf(rule.before, start + 1)
        }
      } else {
        const pattern = /[。！？；] (?=\r\n|\n|$)/g
        let match = pattern.exec(job.text)
        while (match !== null) {
          this.add(rule, match.index + 1, ' ', '')
          match = pattern.exec(job.text)
        }
      }
    }
  }

  private add(rule: ProseRule, start: number, before: string, after: string): void {
    if (this.candidates.length >= 512) { throw new Error('prose_rules_too_many_candidates') }
    this.candidates.push({ id: `${rule.id}:${start}`, ruleId: rule.id, ruleVersion: rule.version,
      start, end: start + before.length, before, after, reason: rule.reason, mode: 'automatic' })
  }

  async preview(): Promise<ProseRulePreview> {
    // Core application is a simulation only: no accepted/final body is returned by preview.
    const result = await applyProseEdits({ binding: this.captured.binding, text: this.captured.text,
      candidates: this.candidates, protectedSpans: this.captured.protectedSpans })
    const proposals = result.decisions.map((decision): ProseRuleProposal => {
      const candidate = JSON.parse(JSON.stringify(decision.candidate)) as ProseEditCandidate
      candidate.mode = 'suggestion'
      return { candidate,
        sourceRef: this.captured.ruleSet.rules.find((rule) => rule.id === decision.candidate.ruleId)!.sourceRef,
        eligibility: decision.status === 'applied' ? 'available' : decision.status === 'kept' ? 'unchanged' : 'blocked',
        reason: decision.reason }
    })
    return { binding: result.binding, text: result.originalText, proposals }
  }

  async accept(ids: string[], currentBinding: ProseEditBinding): Promise<ProseEditResult> {
    // Capture selection and version before the first await. Never consume preview objects supplied by a caller.
    const selected = ids.slice()
    const current = JSON.parse(JSON.stringify(currentBinding)) as ProseEditBinding
    if (!current || !sameBinding(this.captured.binding, current)) { throw new Error('prose_rules_stale_binding') }
    if (selected.length > 512 || selected.some((id, index) => typeof id !== 'string' || selected.indexOf(id) !== index ||
      !this.candidates.some((candidate) => candidate.id === id))) { throw new Error('prose_rules_invalid_selection') }
    return applyProseEdits({ binding: this.captured.binding, text: this.captured.text,
      candidates: this.candidates.filter((candidate) => selected.indexOf(candidate.id) >= 0), protectedSpans: this.captured.protectedSpans })
  }

  async undo(ids: string[], currentText: string, currentBinding: ProseEditBinding): Promise<string> {
    const current = JSON.parse(JSON.stringify(currentBinding)) as ProseEditBinding
    const result = await this.accept(ids, current)
    return undoProseEdits(result, currentText, current)
  }
}
