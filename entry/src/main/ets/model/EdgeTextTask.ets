/** 只传普通数据；Model、MSTensor 和数据库连接始终留在各自线程。 */
export interface EdgeTextRequest {
  requestId: string
  modelPath: string
  tokenizerPath: string
  system: string
  text: string
  maxNewTokens: number
  timeoutMilliseconds: number
  cancellationSignal?: SharedArrayBuffer
}

export interface EdgeTextResult {
  text: string
  inputTokens: number
  outputTokens: number
  tokenizerMilliseconds: number
  loadMilliseconds: number
  prefillMilliseconds: number
  decodeMilliseconds: number
  totalMilliseconds: number
  cacheCapacity: number
  stopReason: 'eos' | 'token_limit'
}

export interface EdgeTextResponse {
  requestId: string
  result?: EdgeTextResult
  error: string
}
