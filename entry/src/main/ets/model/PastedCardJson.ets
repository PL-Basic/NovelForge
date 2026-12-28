/** Accept plain JSON or one complete Markdown code block. */
export function pastedCardJson(raw: string): string {
  const text = raw.trim()
  if (!text) { throw new Error('请先粘贴 JSON 文本') }
  const fenced = /^`{3}(?:json)?[ \t]*\r?\n([\s\S]*?)\r?\n`{3}[ \t]*$/i.exec(text)
  return fenced ? fenced[1].trim() : text
}
