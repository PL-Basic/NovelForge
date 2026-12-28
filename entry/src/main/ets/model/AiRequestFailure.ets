/** 仅保存固定分类与数值，不记录URL、响应原文、Key或思考原文。 */
export class AiFailureDiagnostic {
  kind: 'configuration' | 'network' | 'cancelled' | 'http' | 'context_length' | 'invalid_json' | 'empty_content' | 'refusal' | 'unknown' = 'unknown'
  httpStatus: number | null = null
  networkCode: number | null = null
  finishReason: string = ''
  responseIncomplete: boolean = false
  reasoningCharacters: number = 0
  contextLimitTokens:number|null=null
}

export class AiRequestFailure extends Error {
  readonly diagnostic: AiFailureDiagnostic
  // Local recovery only; never included in diagnostics, traces or error.message.
  readonly responseText: string
  constructor(message: string, diagnostic: AiFailureDiagnostic, responseText: string = '') {
    super(message); this.diagnostic = diagnostic; this.responseText = responseText
  }
}
