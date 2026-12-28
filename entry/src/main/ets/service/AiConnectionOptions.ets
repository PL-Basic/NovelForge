/** 空值表示由服务或应用默认策略决定；各连接独立记忆。 */
export class AiConnectionOptions {
  contextWindowTokens:string=''
  contextModel:string=''
  contextEndpoint:string=''
  contextSource:string=''
  contextCompression:boolean=true
  temperature: string = ''
  topP: string = ''
  topK: string = ''
  frequencyPenalty: string = ''
  presencePenalty: string = ''
  repetitionPenalty: string = ''
  maxTokens: string = ''
  seed: string = ''
  stop: string = ''
  user: string = ''
  responseFormat: string = 'auto'
  stream: boolean = false
  readTimeoutMs: string = ''
}

export interface AiOptionalRequestFields {
  temperature?: number
  top_p?: number
  top_k?: number
  frequency_penalty?: number
  presence_penalty?: number
  repetition_penalty?: number
  max_tokens?: number
  seed?: number
  stop?: string[]
  user?: string
}

function optionalNumber(value: string, label: string, min: number, max: number, integer: boolean = false): number | undefined {
  if (typeof value !== 'string') { throw new Error(`${label}格式错误`) }
  if (!value.trim()) { return undefined }
  const n = Number(value)
  if (!Number.isFinite(n) || n < min || n > max || (integer && !Number.isSafeInteger(n))) {
    throw new Error(`${label}须为${min}～${max}之间的${integer ? '整数' : '数值'}`)
  }
  return n
}

export function aiOptionalRequestFields(options: AiConnectionOptions): AiOptionalRequestFields {
  if (typeof options.stop !== 'string' || typeof options.user !== 'string' || typeof options.stream !== 'boolean' ||
    ['auto', 'text', 'json_object'].indexOf(options.responseFormat) < 0) { throw new Error('高级参数格式错误') }
  const stops = options.stop.split(/\r?\n/).filter((item: string) => item.length > 0)
  if (stops.length > 4) { throw new Error('停止词最多填写 4 行') }
  optionalNumber(options.readTimeoutMs, '等待响应毫秒数', 0, 2147483647, true)
  return {
    temperature: optionalNumber(options.temperature, 'Temperature', 0, 2),
    top_p: optionalNumber(options.topP, 'Top P', 0, 1),
    top_k: optionalNumber(options.topK, 'Top K', 0, 1000000, true),
    frequency_penalty: optionalNumber(options.frequencyPenalty, 'Frequency penalty', -2, 2),
    presence_penalty: optionalNumber(options.presencePenalty, 'Presence penalty', -2, 2),
    repetition_penalty: optionalNumber(options.repetitionPenalty, 'Repetition penalty', 0, 100),
    max_tokens: optionalNumber(options.maxTokens, '最大输出 Token', 1, 1000000, true),
    seed: optionalNumber(options.seed, 'Seed', -2147483648, 2147483647, true),
    stop: stops.length > 0 ? stops : undefined,
    user: options.user.trim() || undefined
  }
}

export function copyAiOptions(source?: AiConnectionOptions): AiConnectionOptions {
  if (source === undefined) { return new AiConnectionOptions() }
  const options = new AiConnectionOptions()
  options.temperature = source.temperature; options.topP = source.topP; options.topK = source.topK
  options.frequencyPenalty = source.frequencyPenalty; options.presencePenalty = source.presencePenalty
  options.repetitionPenalty = source.repetitionPenalty; options.maxTokens = source.maxTokens; options.seed = source.seed
  options.stop = source.stop; options.user = source.user; options.responseFormat = source.responseFormat
  options.stream = source.stream; options.readTimeoutMs = source.readTimeoutMs
  options.contextWindowTokens=source.contextWindowTokens??'';options.contextModel=source.contextModel??''
  options.contextEndpoint=source.contextEndpoint??'';options.contextSource=source.contextSource??''
  options.contextCompression=typeof source.contextCompression==='boolean'?source.contextCompression:true
  return options
}
