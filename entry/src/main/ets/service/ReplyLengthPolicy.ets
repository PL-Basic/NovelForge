/** 追加请求偶尔返回完整旧正文；只移除完全相同的复制前缀，不做语义删改。 */
export function appendReplySupplement(original: string, supplement: string): string {
  const draft = original.trim()
  let addition = supplement.trim()
  if (addition === draft) { return original }
  // 短句可能是正常呼应，不能用几个相同字就判断整段复制。
  if (draft.length >= 80 && addition.startsWith(draft)) { addition = addition.substring(draft.length).trim() }
  return addition.length > 0 ? `${original}\n\n${addition}` : original
}

/** 核验/记忆提示不能盖掉实际字数或服务截断提示。仅组合状态，不改写正文。 */
export function replyCompletionStatus(actualCharacters: number, lengthWarning: string,
  reviewWarning: string = '', memoryWarning: string = ''): string {
  const parts: string[] = []
  if (reviewWarning.length > 0) { parts.push(reviewWarning) }
  parts.push(lengthWarning.length > 0 ? lengthWarning : `已收到回复 · ${actualCharacters} 字`)
  if (memoryWarning.length > 0) { parts.push(memoryWarning) }
  return parts.join(' · ')
}

/** 字数是非空白 Unicode 字符数；token 是服务预算，两者分别处理。 */
export class ReplyLengthRange {
  minChars: number
  maxChars: number

  constructor(minChars: number = 0, maxChars: number = 0) {
    if (!Number.isSafeInteger(minChars) || !Number.isSafeInteger(maxChars) || minChars < 0 || maxChars < 0) {
      throw new Error('回复字数必须是非负整数；0 表示不限制')
    }
    if (maxChars > 0 && minChars > maxChars) { throw new Error('最少字数不能大于最多字数') }
    this.minChars = minChars
    this.maxChars = maxChars
  }

  static parse(minimum: string, maximum: string): ReplyLengthRange {
    const min = minimum.trim() || '0'
    const max = maximum.trim() || '0'
    if (!/^\d+$/.test(min) || !/^\d+$/.test(max)) { throw new Error('回复字数请填写非负整数') }
    return new ReplyLengthRange(Number(min), Number(max))
  }

  count(content: string): number {
    let count = 0
    for (const character of content) { if (!/\s/.test(character)) { count++ } }
    return count
  }

  accepts(content: string): boolean {
    const count = this.count(content)
    return count >= this.minChars && (this.maxChars === 0 || count <= this.maxChars)
  }

  distance(content: string): number {
    const count = this.count(content)
    return Math.max(0, this.minChars - count, this.maxChars > 0 ? count - this.maxChars : 0)
  }

  label(): string {
    if (this.minChars === 0 && this.maxChars === 0) { return '字数不限' }
    if (this.maxChars === 0) { return `至少 ${this.minChars} 字 · 不封顶` }
    if (this.minChars === 0) { return `最多 ${this.maxChars} 字` }
    return `${this.minChars}～${this.maxChars} 字`
  }

  prompt(): string {
    if (this.minChars === 0 && this.maxChars === 0) { return '' }
    const bounds = this.maxChars === 0 ? `至少 ${this.minChars} 字` : this.minChars === 0 ? `最多 ${this.maxChars} 字` : `${this.minChars}～${this.maxChars} 字`
    return `本次最终回复的正文长度要求：${bounds}（不计空格与换行）。`
  }

  tokenBudget(): number {
    // 不把用户范围悄悄截为 8192；超出模型能力由服务明确报告。
    const chars = this.maxChars > 0 ? this.maxChars : Math.max(this.minChars, 1200)
    const budget = Math.ceil(chars * 2) + 512
    if (!Number.isSafeInteger(budget)) { throw new Error('回复字数超出可表示的请求预算') }
    return Math.max(512, budget)
  }
}
