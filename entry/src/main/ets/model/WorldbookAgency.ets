interface CastIdentity { name: string; aliases?: string }

const CONTROLLED_LABEL = '\u7528\u6237\u63a7\u5236\u4eba\u7269'
export function worldbookCastNames(cast: string): string[] {
  const start = cast.indexOf('\n['); const end = cast.indexOf('\ncard id', start)
  if (start < 0 || end < 0) { return [] }
  try {
    const cards = JSON.parse(cast.substring(start + 1, end)) as CastIdentity[]
    return cards.flatMap((card: CastIdentity): string[] => [card.name, ...(card.aliases ?? '').split(/[、，,|]/)])
      .map((name: string): string => name.trim()).filter((name: string): boolean => name.length > 0)
  } catch (_) { return [] }
}

/** Names are read from local conversation setup; model text cannot grant control. */
export function worldbookControlledNames(setup: string, personaName: string): string[] {
  const labelIndex = setup.indexOf(CONTROLLED_LABEL)
  if (labelIndex >= 0) {
    let value = setup.substring(labelIndex + CONTROLLED_LABEL.length)
    const lineEnd = value.indexOf('\n')
    if (lineEnd >= 0) { value = value.substring(0, lineEnd) }
    value = value.replace(/^[\s\uFF1A:]+/, '').trim()
    const names = value.split(/[\u3001\uFF0C,]/).map((name: string): string => name.trim()).filter((name: string): boolean => name.length > 0 && name.length <= 80)
    return names.filter((name: string, index: number): boolean => names.indexOf(name) === index).slice(0, 24)
  }
  const name = personaName.trim()
  return name.length > 0 ? [name] : []
}

/** Compatibility entry point for old callers; content never gates delivery. */
export function assertWorldbookAgency(_names:string[],_current:string,_content:string,_otherNames:string[]=[]):void {}
