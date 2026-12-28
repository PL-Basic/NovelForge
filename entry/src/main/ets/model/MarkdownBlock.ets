export type MarkdownBlockKind = 'heading' | 'bullet' | 'quote' | 'code' | 'paragraph'

export class MarkdownBlock {
  id: string
  kind: MarkdownBlockKind
  text: string

  constructor(id: string, kind: MarkdownBlockKind, text: string) {
    this.id = id
    this.kind = kind
    this.text = text
  }
}

/** 轻量 Markdown：面向聊天气泡，只做安全的文字排版，不执行 HTML。 */
export function parseMarkdown(content: string): MarkdownBlock[] {
  const result: MarkdownBlock[] = []
  const lines = content.replace(/\r/g, '').split('\n')
  let codeMode = false
  let id = 0
  for (let index = 0; index < lines.length; index++) {
    const raw = lines[index]
    const trimmed = raw.trim()
    if (trimmed.startsWith('```')) {
      codeMode = !codeMode
      continue
    }
    if (trimmed.length === 0) {
      continue
    }
    let kind: MarkdownBlockKind = 'paragraph'
    let text = trimmed
    if (codeMode) {
      kind = 'code'
    } else if (/^#{1,6}\s+/.test(trimmed)) {
      kind = 'heading'
      text = trimmed.replace(/^#{1,6}\s+/, '')
    } else if (/^([-*+]\s+|\d+\.\s+)/.test(trimmed)) {
      kind = 'bullet'
      text = trimmed.replace(/^([-*+]\s+|\d+\.\s+)/, '')
    } else if (/^>\s?/.test(trimmed)) {
      kind = 'quote'
      text = trimmed.replace(/^>\s?/, '')
    }
    result.push(new MarkdownBlock(`${id++}`, kind, cleanInlineMarkdown(text)))
  }
  if (result.length === 0) {
    result.push(new MarkdownBlock('empty', 'paragraph', ''))
  }
  return result
}

function cleanInlineMarkdown(value: string): string {
  return value
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/\*\*([^*]+)\*\*/g, '$1')
    .replace(/__([^_]+)__/g, '$1')
    .replace(/~~([^~]+)~~/g, '$1')
    .replace(/`([^`]+)`/g, '$1')
}
