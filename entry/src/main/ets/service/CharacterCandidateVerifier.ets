import { CharacterEvidence } from './StoryEvidenceTools'

export const CHARACTER_VERIFIER_PROMPT: string =
  '判断候选词在原文中是否为人名（含化名）。只回答是或否。'

/** 实验性单候选语义核验。候选发现、身份归并和剧情时间均不交给此协议。 */
export class CharacterCandidateVerifier {
  input(evidence: CharacterEvidence): string {
    if (evidence.name.trim().length === 0 || evidence.name.length > 40 ||
      evidence.quote.indexOf(evidence.name) < 0) {
      throw new Error('候选词必须有原文依据')
    }
    return `候选词：${evidence.name}\n原文：${evidence.quote}`
  }

  parse(output: string, stopReason: string): boolean {
    if (stopReason !== 'eos') { throw new Error('候选核验输出未正常结束') }
    const answer = output.trim()
    if (answer === '是') { return true }
    if (answer === '否') { return false }
    throw new Error('候选核验输出必须为是或否')
  }
}
