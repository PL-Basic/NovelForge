/** 有限正文格式及长段复述检查。只记录引用并请求有界修订，不裁剪用户正文或靠删字凑验收。 */
export class NarrativeProseFinding {
  code: 'control_marker' | 'revision_commentary' | 'repetition' = 'control_marker'
  start: number = 0
  end: number = 0
  quote: string = ''
  reason: string = ''
}

class ProseParagraph {
  start: number = 0
  end: number = 0
  index: number = 0
  text: string = ''
  grams: Set<string> = new Set<string>()
}

export class NarrativeProseGuard {
  static inspect(content: string): NarrativeProseFinding[] {
    const findings: NarrativeProseFinding[] = []
    const metadata = /(?:^|\n)[ \t]*(?:历史消息资料（消息ID=|历史获知记录：|核验问题：|叙述范围：|本轮用户原文（唯一的当前行动依据）)/g
    const commentary = /(?:^|\n)[ \t]*(?:[“"「『][^\n]{1,160}[”"」』][—－\- ]*(?:这句|这一句)(?:得|要|需要)去掉[。.]?|如果要按眼前的实情重写|(?:下面|以下)(?:是|为)(?:修订|修改|重写)后的(?:完整)?(?:正文|草稿))/g
    for (const pattern of [metadata, commentary]) {
      let match = pattern.exec(content)
      while (match !== null) {
        const leading = match[0].match(/^\s*/)?.[0].length ?? 0
        const start = match.index + leading; const end = match.index + match[0].length
        const f = new NarrativeProseFinding(); f.start = start; f.end = end; f.quote = content.substring(start, end)
        f.code = pattern === metadata ? 'control_marker' : 'revision_commentary'
        f.reason = pattern === metadata ? '内部历史或核验元数据进入正文；资料仅供生成核对，不应作为故事段落输出。'
          : '正文出现草稿编辑说明；修订结果必须是对玩家最新输入的自然回复，不能解释删改过程。'
        findings.push(f); match = pattern.exec(content)
      }
    }
    const repeated = NarrativeProseGuard.repeatedBlock(content)
    if (repeated !== null) { findings.push(repeated) }
    return findings
  }

  private static repeatedBlock(content: string): NarrativeProseFinding | null {
    const paragraphs: ProseParagraph[] = []; const pattern = /[^\r\n]+/g
    let match = pattern.exec(content); let index = 0
    while (match !== null) {
      const text = match[0].replace(/[\s，,。.!！?？；;：:“”"「」『』、—－]/g, '')
      if (text.length >= 80) {
        const p = new ProseParagraph(); p.start = match.index; p.end = match.index + match[0].length; p.index = index; p.text = text
        for (let i = 0; i < text.length - 2; i++) { p.grams.add(text.substring(i, i + 3)) }
        // 单句机械重复与短修辞呼应不由本算法判定；避免低信息段被当成长段复制。
        if (p.grams.size >= 30) { paragraphs.push(p) }
      }
      index++; match = pattern.exec(content)
    }
    for (let b = 0; b < paragraphs.length; b++) {
      for (let a = 0; a < b; a++) {
        const first = paragraphs[b]; const old = paragraphs[a]
        if (!NarrativeProseGuard.similar(old, first)) { continue }
        for (let next = b + 1; next < paragraphs.length && paragraphs[next].index - first.index <= 3; next++) {
          for (let prior = a + 1; prior < b && paragraphs[prior].index - old.index <= 3; prior++) {
            const second = paragraphs[next]
            if (first.text.length + second.text.length < 180 || !NarrativeProseGuard.similar(paragraphs[prior], second)) { continue }
            const f = new NarrativeProseFinding(); f.code = 'repetition'; f.start = first.start; f.end = second.end
            f.quote = content.substring(f.start, f.end)
            f.reason = `长段复述候选：两组相邻长段的字符三元组重合率至少92%，对应前文UTF-16区间${old.start}～${paragraphs[prior].end}。保留证据并重写整稿；这是有限相似度检查，不自动删段，也不证明语义重复。`
            return f
          }
        }
      }
    }
    return null
  }

  private static similar(a: ProseParagraph, b: ProseParagraph): boolean {
    if (Math.min(a.text.length, b.text.length) / Math.max(a.text.length, b.text.length) < 0.9) { return false }
    let shared = 0
    for (const gram of a.grams) { if (b.grams.has(gram)) { shared++ } }
    return shared / Math.max(a.grams.size, b.grams.size) >= 0.92
  }
}
