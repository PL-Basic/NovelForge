/** Navigation metadata only. Original text and story time remain unchanged. */
export class NovelChapterHeading {
  start: number = 0
  end: number = 0
  number: number = 0
  unit: string = ''
}

export function novelChapterNumber(text: string): number {
  if (/^\d+$/.test(text)) { return Number(text) }
  const digits = '零一二三四五六七八九'
  let total = 0; let section = 0; let digit = 0
  for (const char of text.replace(/〇/g, '零').replace(/两/g, '二')) {
    const value = digits.indexOf(char)
    if (value >= 0) { digit = value; continue }
    const unit = char === '十' ? 10 : char === '百' ? 100 : char === '千' ? 1000 : char === '万' ? 10000 : 0
    if (unit === 0) { return 0 }
    if (unit === 10000) { total += (section + digit) * unit; section = 0 }
    else { section += (digit || 1) * unit }
    digit = 0
  }
  return total + section + digit
}

/** A repeated/backward heading is not the next event. Never cross an explicit volume boundary. */
export function nextNovelChapter(headings: NovelChapterHeading[], index: number): number {
  const current = headings[index]; const next = headings[index + 1]
  if (next === undefined) { return -1 }
  if (current.unit === '卷' || next.unit !== current.unit || next.number > current.number || current.number <= 0) { return index + 1 }
  for (let candidate = index + 2; candidate < headings.length; candidate++) {
    const item = headings[candidate]
    if (item.unit === '卷') { break }
    if (item.unit === current.unit && item.number === current.number + 1) { return candidate }
  }
  // No known successor: retain the current chapter rather than present a backward duplicate as continuation.
  return -1
}
