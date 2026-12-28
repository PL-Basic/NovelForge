export type ImageProtocol = 'images' | 'gemini'

export interface ImageApiConfig {
  apiKey: string
  baseUrl: string
  model: string
  protocol?: string
}

export interface ImageReference { mimeType: string; data: string }
interface ImagePart { text?: string; inlineData?: ImageReference; thought?: boolean }
interface ImageContent { role?: string; parts: ImagePart[] }
interface ImageGenerationConfig { responseModalities: string[] }
interface GeminiImageBody { contents: ImageContent[]; generationConfig: ImageGenerationConfig }
interface ImagesBody { model: string; prompt: string; n: number }
interface ImageError { message?: string; code?: number }
interface ImageData { url?: string; b64_json?: string }
interface ImageCandidate { content?: ImageContent; finishReason?: string }
interface ImagePromptFeedback { blockReason?: string }
interface ImageResponse {
  data?: ImageData[]
  error?: ImageError
  candidates?: ImageCandidate[]
  promptFeedback?: ImagePromptFeedback
}

export interface ImageWireRequest { endpoint: string; body: string; protocol: ImageProtocol }

export function imageProtocol(value: string | undefined): ImageProtocol {
  if (value === undefined || value === '' || value === 'images') { return 'images' }
  if (value === 'gemini') { return 'gemini' }
  throw new Error('生图协议无效，请重新选择接口类型并保存')
}

export function imageProtocolLabel(value: string | undefined): string {
  return imageProtocol(value) === 'gemini' ? 'Gemini 原生生图' : 'OpenAI Images 兼容'
}

/** Root URLs acquire the protocol version; custom prefixes and complete endpoints stay explicit. */
export function imageEndpoint(config: ImageApiConfig): string {
  const base = config.baseUrl.trim().replace(/\/+$/, '')
  if (!/^https:\/\/[^\s/?#@]+(?:\/[^\s?#]*)?$/i.test(base)) {
    throw new Error('生图地址应为 HTTPS 地址，不能含密钥、查询参数或片段')
  }
  const protocol = imageProtocol(config.protocol)
  const originEnd = base.indexOf('/', 8)
  const path = originEnd < 0 ? '' : base.substring(originEnd)
  if (protocol === 'images') {
    if (/\/images\/generations$/.test(path)) { return base }
    if (/:generateContent$|\/chat\/completions$|\/responses$/.test(path)) { throw new Error('地址与 OpenAI Images 协议不匹配，请检查接口类型') }
    return `${base}${path === '' ? '/v1' : ''}/images/generations`
  }
  const model = config.model.trim().replace(/^models\//, '')
  if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,199}$/.test(model)) { throw new Error('Gemini 模型 ID 格式无效，请填写服务提供的模型名') }
  const complete = /\/models\/([^/]+):generateContent$/.exec(path)
  if (complete !== null) {
    if (complete[1] !== model) { throw new Error('完整生图地址里的模型与模型输入框不一致') }
    return base
  }
  if (/\/images\/generations$|\/chat\/completions$|\/responses$|\/models\//.test(path)) { throw new Error('地址与 Gemini 原生协议不匹配，请检查接口类型') }
  const prefix = path === '' ? `${base}/v1beta` : base
  return `${prefix}/models/${model}:generateContent`
}

export function buildImageRequest(config: ImageApiConfig, prompt: string, reference?: ImageReference): ImageWireRequest {
  if (!config.apiKey.trim() || !config.baseUrl.trim() || !config.model.trim()) { throw new Error('生图配置不完整，请填写独立的 Key、地址和模型') }
  const text = prompt.trim()
  if (!text || text.length > 16000) { throw new Error('画面描述需为 1～16000 字，请精简后生成') }
  const protocol = imageProtocol(config.protocol)
  const endpoint = imageEndpoint(config)
  if (protocol === 'images') {
    if (reference !== undefined) { throw new Error('当前 Images 接口只支持文生图；使用参考图请切换支持图片输入的 Gemini 原生服务') }
    const body: ImagesBody = { model: config.model.trim(), prompt: text, n: 1 }
    return { endpoint, protocol, body: JSON.stringify(body) }
  }
  const parts: ImagePart[] = [{ text }]
  if (reference !== undefined) {
    if (!/^image\/(png|jpeg|webp)$/.test(reference.mimeType) || !/^[A-Za-z0-9+/]+={0,2}$/.test(reference.data) || reference.data.length > 6 * 1024 * 1024) {
      throw new Error('参考图格式无效或过大，请使用 4 MB 内的 PNG、JPEG 或 WebP 图片')
    }
    parts.push({ inlineData: reference })
  }
  const body: GeminiImageBody = { contents: [{ role: 'user', parts }], generationConfig: { responseModalities: ['TEXT', 'IMAGE'] } }
  return { endpoint, protocol, body: JSON.stringify(body) }
}

/** Server messages are untrusted: redact the credential, URLs and bearer strings before display. */
export function safeImageMessage(message: string, key: string): string {
  let clean = key.length > 0 ? message.split(key).join('[已隐藏密钥]') : message
  clean = clean.replace(/Bearer\s+[^\s,;]+/gi, 'Bearer [已隐藏]').replace(/https?:\/\/[^\s"<>]+/gi, '[服务地址]')
    .replace(/sk-[a-zA-Z0-9_-]+/g, '[已隐藏密钥]').replace(/[\r\n\t]+/g, ' ')
  return clean.substring(0, 240)
}

export function parseImageResponse(status: number, text: string, config: ImageApiConfig): string {
  let payload: ImageResponse | undefined
  try {
    const value = JSON.parse(text) as ImageResponse
    if (value !== null && typeof value === 'object') { payload = value }
  } catch (_) { /* HTTP status still needs to be reported for HTML and plain-text errors. */ }
  const error = typeof payload?.error?.message === 'string' ? safeImageMessage(payload.error.message, config.apiKey.trim()) : ''
  if (status < 200 || status >= 300) {
    if (error.indexOf('API key group platform is not gemini') >= 0) {
      throw new Error(`当前 Key 的平台分组不接受此 Gemini 通道（HTTP ${status}）；请按服务商文档填写该分组的专用 Base URL 前缀，或使用匹配此通道的 Key。不会自动切换接口重试`)
    }
    if (error.indexOf('Images API is not supported for this platform') >= 0) {
      throw new Error(`当前 Key 的平台分组不支持 OpenAI Images（HTTP ${status}）；请核对服务商提供的生图协议及专用 Base URL 前缀`)
    }
    const label = status === 401 || status === 403 ? '鉴权或权限失败，请核对生图 Key、余额及模型权限' :
      status === 404 ? '接口或模型不存在，请核对协议、地址和模型名' :
      status === 429 ? '服务限流或额度不足，请稍后重试并检查余额' :
      status >= 500 ? '生图服务暂时不可用，请稍后重试' : '生图请求被服务拒绝，请检查配置与描述'
    throw new Error(`${label}（HTTP ${status}）${error ? '：' + error : '；服务未返回可用的错误说明'}`)
  }
  if (payload === undefined) { throw new Error(`服务返回的不是 JSON 图片响应（HTTP ${status}），请检查接口地址和协议`) }
  if (payload.error !== undefined) { throw new Error(`生图服务返回错误：${error || '没有错误说明'}`) }
  if (imageProtocol(config.protocol) === 'images') {
    const first = payload.data?.[0]
    if (typeof first?.b64_json === 'string' && first.b64_json.length > 0) { return `data:image/png;base64,${first.b64_json}` }
    if (typeof first?.url === 'string' && first.url.length > 0) {
      if (!/^https:\/\/[^\s]+$/i.test(first.url)) { throw new Error('服务返回了不安全的图片下载地址，需要 HTTPS') }
      return first.url
    }
  } else {
    const parts = payload.candidates?.[0]?.content?.parts
    if (Array.isArray(parts)) {
      for (const part of parts) {
        const data = part?.inlineData
        if (part?.thought === true) { continue }
        if (typeof data?.data === 'string' && data.data.length > 0 && /^image\/(png|jpeg|webp)$/.test(data.mimeType)) {
          return `data:${data.mimeType};base64,${data.data}`
        }
      }
    }
    if (payload.promptFeedback?.blockReason || payload.candidates?.[0]?.finishReason === 'SAFETY' || payload.candidates?.[0]?.finishReason === 'IMAGE_SAFETY') {
      throw new Error('服务拒绝了这次图片生成，请调整描述；未收到可保存的图片')
    }
  }
  throw new Error('服务响应中没有图片，可能返回了纯文字或模型不支持生图；请核对模型和接口类型')
}
