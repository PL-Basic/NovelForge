import { EdgeTextRequest } from '../model/EdgeTextTask'
import { EdgeTextRunner } from './EdgeTextRunner'
import { QwenTokenizer } from './QwenTokenizer'
import { CharacterEvidence, CharacterEvidenceCall, SourceUnit, StoryEvidenceTools } from './StoryEvidenceTools'

export const CHARACTER_SELECTOR_PROMPT: string =
  '只返回人名，用顿号分隔。'

export interface EvidenceWindow {
  first: number
  last: number
  inputTokens: number
}

/** 选择器只产出人名。原文定位、查库和取状态由工具执行，不让模型猜编号或重复生成档案。 */
export class CharacterEvidenceSelector {
  private readonly runner: EdgeTextRunner

  constructor(runner: EdgeTextRunner) {
    this.runner = runner
  }

  input(tools: StoryEvidenceTools, first: number, last: number): string {
    const units = tools.sourceUnits()
    this.validateWindow(units, first, last)
    return units.slice(first, last + 1).map((unit: SourceUnit) => unit.text).join('')
  }

  /** 所有原文单元都进入窗口；提示词、原文和输出预算一起计数，不静默截断。 */
  plan(tools: StoryEvidenceTools, tokenizer: QwenTokenizer, capacity: number,
    maxNewTokens: number): EvidenceWindow[] {
    if (!Number.isSafeInteger(capacity) || !Number.isSafeInteger(maxNewTokens) ||
      capacity < 1 || maxNewTokens < 1 || maxNewTokens > 512 ||
      tokenizer.encodeChat(CHARACTER_SELECTOR_PROMPT, '').length + maxNewTokens > capacity) {
      throw new Error('工具选择器上下文或输出预算不足')
    }
    const units = tools.sourceUnits()
    const windows: EvidenceWindow[] = []
    let first = 0
    while (first < units.length) {
      let last = first - 1
      let inputTokens = 0
      for (let next = first; next < units.length && next < first + 32; next++) {
        if (units[next].end - units[first].start > 4096) { break }
        const text = units.slice(first, next + 1).map((unit: SourceUnit) => unit.text).join('')
        const count = tokenizer.encodeChat(CHARACTER_SELECTOR_PROMPT, text).length
        if (count + maxNewTokens > capacity) { break }
        last = next
        inputTokens = count
      }
      if (last < first) {
        throw new Error(`原文单元 ${first} 超过模型窗口，需要细分原文；不会跳过此段`)
      }
      windows.push({ first: first, last: last, inputTokens: inputTokens })
      first = last + 1
    }
    return windows
  }

  /** 可单独验证模型输出；不接受输出截断后残缺的 JSON，不执行未知工具/SQL。 */
  apply(tools: StoryEvidenceTools, output: string, first: number, last: number,
    atTime: number | null = null): CharacterEvidence[] {
    this.input(tools, first, last)
    if (output.length > 8192) {
      throw new Error('人物选择结果过长')
    }
    let calls: CharacterEvidenceCall[]
    try {
      calls = JSON.parse(output) as CharacterEvidenceCall[]
    } catch (_) {
      throw new Error('人物选择结果不是完整 JSON，不能入库')
    }
    if (!Array.isArray(calls) || calls.length > 16) {
      throw new Error('人物选择结果格式或数量无效')
    }
    const result: CharacterEvidence[] = []
    for (const call of calls) {
      if (call === null || typeof call !== 'object' || typeof call.name !== 'string' ||
        typeof call.first !== 'number' || typeof call.last !== 'number' ||
        call.first < first || call.last > last) {
        throw new Error('人物选择参数无效或越出本次原文窗口')
      }
      const evidence = tools.prepareCharacterEvidence(call, atTime)
      if (!result.some((item: CharacterEvidence) => item.name === evidence.name &&
        item.start === evidence.start && item.end === evidence.end)) {
        result.push(evidence)
      }
    }
    return result
  }

  /** 最小语义结果：模型只列人名，确定性工具找全部出现位置和邻近上下文。 */
  applyNames(tools: StoryEvidenceTools, output: string, first: number, last: number,
    atTime: number | null = null): CharacterEvidence[] {
    this.input(tools, first, last)
    if (output.length > 8192) { throw new Error('人物选择结果过长') }
    let names: string[]
    try { names = JSON.parse(output) as string[] } catch (_) {
      throw new Error('人物选择结果不是完整 JSON，不能入库')
    }
    if (!Array.isArray(names) || names.length > 16) { throw new Error('人物选择结果格式或数量无效') }
    const result: CharacterEvidence[] = []
    const seen: string[] = []
    for (const name of names) {
      if (typeof name !== 'string') { throw new Error('人物选择结果必须为姓名字符串数组') }
      const normalized = name.trim()
      if (seen.indexOf(normalized) >= 0) { continue }
      seen.push(normalized)
      result.push(...tools.findCharacterEvidence(normalized, first, last, atTime))
    }
    return result
  }

  /** 姓名分隔格式只通过简单样例；复杂小说质量仍待验收，完整姓名必须有原文依据。 */
  applyDelimitedNames(tools: StoryEvidenceTools, output: string, first: number, last: number,
    atTime: number | null = null): CharacterEvidence[] {
    if (output.length > 8192) { throw new Error('人物选择结果过长') }
    const text = output.trim()
    const names = text === '无' || text === '[]' || text.length === 0 ? [] :
      text.split(/[、,，；;\r\n]+/).map((name: string) => name.trim()).filter((name: string) => name.length > 0)
    return this.applyNames(tools, JSON.stringify(names), first, last, atTime)
  }

  async select(tools: StoryEvidenceTools, first: number, last: number, request: EdgeTextRequest,
    atTime: number | null = null): Promise<CharacterEvidence[]> {
    const task: EdgeTextRequest = {
      requestId: request.requestId, modelPath: request.modelPath, tokenizerPath: request.tokenizerPath,
      system: CHARACTER_SELECTOR_PROMPT, text: this.input(tools, first, last),
      maxNewTokens: request.maxNewTokens, timeoutMilliseconds: request.timeoutMilliseconds
    }
    const result = await this.runner.generate(task)
    if (result.stopReason !== 'eos') {
      throw new Error('人物选择输出预算不足，请缩小原文窗口或提高输出预算')
    }
    return this.applyDelimitedNames(tools, result.text, first, last, atTime)
  }

  private validateWindow(units: SourceUnit[], first: number, last: number): void {
    if (!Number.isSafeInteger(first) || !Number.isSafeInteger(last) || first < 0 || last < first ||
      last >= units.length || last - first >= 32 || units[last].end - units[first].start > 4096) {
      throw new Error('人物选择原文窗口无效或过大，请分块处理')
    }
  }
}
