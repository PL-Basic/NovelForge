/** 原文偏移均为UTF-16。引号内标点不切句；未闭合引号不隐藏后续正文。 */
export class NarrativeTextClause {
  start: number = 0
  end: number = 0
  text: string = ''
  qualifier: 'direct' | 'conditional' | 'historical' = 'direct'
  constructor(start: number, end: number, text: string) { this.start = start; this.end = end; this.text = text }
}

export class NarrativeTextScope {
  clauses: NarrativeTextClause[] = []
  unbalanced: boolean = false
  quotes: NarrativeTextClause[] = []

  static read(text: string): NarrativeTextScope {
    const result = new NarrativeTextScope()
    const spans: NarrativeTextClause[] = []
    const closes: string[] = []; let opened = -1
    const openers = ['“', '「', '『', '"']; const endings = ['”', '」', '』', '"']
    for (let i = 0; i < text.length; i++) {
      const c = text.charAt(i)
      if (c === '"') {
        let slashes = 0; for (let j = i - 1; j >= 0 && text.charAt(j) === '\\'; j--) { slashes++ }
        if (slashes % 2 === 1) { continue }
      }
      if (closes.length > 0 && c === closes[closes.length - 1]) {
        closes.pop()
        if (closes.length === 0) { spans.push(new NarrativeTextClause(opened, i + 1, '')); opened = -1 }
      } else {
        const index = openers.indexOf(c)
        if (index >= 0) { if (closes.length === 0) { opened = i }; closes.push(endings[index]) }
      }
    }
    result.unbalanced = closes.length > 0
    result.quotes = spans
    let start = 0; let spanIndex = 0
    const append = (end: number): void => {
      let left = start; let right = end
      while (left < right && /\s/.test(text.charAt(left))) { left++ }
      while (right > left && /\s/.test(text.charAt(right - 1))) { right-- }
      if (right > left) { result.clauses.push(new NarrativeTextClause(left, right, text.substring(left, right))) }
    }
    for (let i = 0; i < text.length; i++) {
      while (spanIndex < spans.length && i >= spans[spanIndex].end) { spanIndex++ }
      const quoted = spanIndex < spans.length && i >= spans[spanIndex].start && i < spans[spanIndex].end
      if (quoted && i === spans[spanIndex].end - 1 && /[。！？.!?]/.test(text.charAt(i - 1))) {
        append(i + 1); start = i + 1; continue
      }
      if (!quoted && /[，,。！？!?；;\n]/.test(text.charAt(i))) { append(i); start = i + 1 }
    }
    append(text.length)
    let qualifier: 'direct' | 'conditional' | 'historical' = 'direct'
    for (const clause of result.clauses) {
      if (/^(?:如果|假如|假设|要是|倘若|若|也许|或许|可能|我如果|你如果)/.test(clause.text)) { qualifier = 'conditional' }
      else if (/^(?:回忆中|那时|当时|昨天|前天|曾经)/.test(clause.text)) { qualifier = 'historical' }
      clause.qualifier = qualifier
      if (/[。！？!?；;\n]/.test(text.charAt(clause.end)) || /[。！？!?][”」』"]$/.test(clause.text)) { qualifier = 'direct' }
    }
    return result
  }
}
