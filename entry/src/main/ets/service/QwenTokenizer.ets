import { util } from '@kit.ArkTS'

export interface QwenSpecialToken {
  id: number
  content: string
}

/** 由官方 tokenizer.json 转出的词表；词条下标就是 token ID，合并顺序保持不变。 */
export interface QwenTokenizerData {
  tokens: string[]
  merges: string[]
  specialTokens: QwenSpecialToken[]
}

/** Qwen2.5 的 NFC + Unicode 预切分 + GPT-2 byte-level BPE。只在端侧任务中使用。 */
export class QwenTokenizer {
  private readonly vocabulary: Map<string, number> = new Map<string, number>()
  private readonly ranks: Map<string, number> = new Map<string, number>()
  private readonly byteCharacters: string[] = []
  private readonly characterBytes: Map<string, number> = new Map<string, number>()
  private readonly specialIds: Set<number> = new Set<number>()
  private readonly tokens: string[]

  constructor(data: QwenTokenizerData) {
    this.tokens = data.tokens
    for (let id = 0; id < data.tokens.length; id++) {
      if (data.tokens[id].length > 0) {
        this.vocabulary.set(data.tokens[id], id)
      }
    }
    for (let rank = 0; rank < data.merges.length; rank++) {
      this.ranks.set(data.merges[rank], rank)
    }
    for (const token of data.specialTokens) {
      this.specialIds.add(token.id)
    }
    let extra = 0
    for (let byte = 0; byte < 256; byte++) {
      const printable = (byte >= 33 && byte <= 126) || (byte >= 161 && byte <= 172) || byte >= 174
      const character = String.fromCharCode(printable ? byte : 256 + extra++)
      this.byteCharacters.push(character)
      this.characterBytes.set(character, byte)
    }
  }

  encode(text: string): number[] {
    // 不把小说/用户文本中的角色分隔符解释为控制 token，模板由 encodeChat 单独组装。
    const normalized = text.normalize('NFC')
    const pieces = normalized.match(/'[sS]|'[tT]|'[rR][eE]|'[vV][eE]|'[mM]|'[lL][lL]|'[dD]|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+/gu) ?? []
    const ids: number[] = []
    const encoder = new util.TextEncoder()
    for (const piece of pieces) {
      const bytes = encoder.encodeInto(piece)
      let parts: string[] = []
      for (const byte of bytes) {
        parts.push(this.byteCharacters[byte])
      }
      while (parts.length > 1) {
        let selected = ''
        let bestRank = Number.MAX_SAFE_INTEGER
        for (let index = 0; index < parts.length - 1; index++) {
          const pair = `${parts[index]} ${parts[index + 1]}`
          const rank = this.ranks.get(pair)
          if (rank !== undefined && rank < bestRank) {
            bestRank = rank
            selected = pair
          }
        }
        if (selected.length === 0) {
          break
        }
        const merged: string[] = []
        for (let index = 0; index < parts.length; index++) {
          if (index + 1 < parts.length && `${parts[index]} ${parts[index + 1]}` === selected) {
            merged.push(parts[index] + parts[index + 1])
            index++
          } else {
            merged.push(parts[index])
          }
        }
        parts = merged
      }
      for (const part of parts) {
        const id = this.vocabulary.get(part)
        if (id === undefined) {
          throw new Error('端侧分词词表不完整')
        }
        ids.push(id)
      }
    }
    return ids
  }

  encodeChat(system: string, user: string): number[] {
    for (const id of [151644, 151645]) {
      if (!this.specialIds.has(id)) {
        throw new Error('端侧词表缺少 Qwen 对话控制 token')
      }
    }
    return [151644].concat(this.encode(`system\n${system}`), [151645], this.encode('\n'),
      [151644], this.encode(`user\n${user}`), [151645], this.encode('\n'),
      [151644], this.encode('assistant\n'))
  }

  decode(ids: number[]): string {
    const bytes: number[] = []
    for (const id of ids) {
      if (this.specialIds.has(id)) {
        continue
      }
      const token = this.tokens[id]
      if (token === undefined || token.length === 0) {
        throw new Error(`端侧返回未知 token：${id}`)
      }
      for (let index = 0; index < token.length; index++) {
        const byte = this.characterBytes.get(token.charAt(index))
        if (byte === undefined) {
          throw new Error('端侧词表包含未知字节编码')
        }
        bytes.push(byte)
      }
    }
    // 合并全部 token 后解码，避免一个汉字跨 token 时出现替换字符。
    return new util.TextDecoder('utf-8', { fatal: false, ignoreBOM: false }).decodeToString(new Uint8Array(bytes))
  }
}
