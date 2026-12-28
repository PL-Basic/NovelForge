import { safeImageMessage } from './ImageProtocol'

export const CIVITAI_WORKFLOWS: string = 'https://orchestration.civitai.com/v2/consumer/workflows'
export const CIVITAI_SAMPLERS: string[] = ['euler_a', 'euler', 'heun', 'dpm++2m', 'dpm++2s_a', 'dpm++2mv2', 'lcm']
export const CIVITAI_SCHEDULES: string[] = ['discrete', 'karras', 'simple', 'exponential', 'ays']

export class CivitaiPreset {
  id: string = 'illustration'
  title: string = '漫画插画'
  model: string = ''
  prefix: string = 'illustration, expressive characters, clean linework'
  negative: string = 'low quality, blurry, watermark'
  width: number = 832
  height: number = 1216
  steps: number = 28
  cfg: number = 5
  sampler: string = 'euler_a'
  schedule: string = 'discrete'
  seed: number = -1
  currency: string = 'auto'
  loras: CivitaiLora[] = []
}
export interface CivitaiLora { model: string; strength: number }
export interface CivitaiInput {
  engine: string; ecosystem: string; operation: string; checkpointModel: string
  prompt: string; negativePrompt: string; width: number; height: number; steps: number
  cfgScale: number; sampleMethod: string; schedule: string; quantity: number
  seed?: number; loras: Record<string, number>
}
export interface CivitaiStepInput { $type: string; input: CivitaiInput }
export interface CivitaiBody { steps: CivitaiStepInput[]; currencies: string[]; upgradeMode: string; externalId?: string }
export interface CivitaiWire { method: string; endpoint: string; body: string }
interface CivitaiCost { total?: number }
interface CivitaiTransaction { accountType?: string; amount?: number; type?: string }
interface CivitaiTransactions { insufficientBuzz?: boolean; list?: CivitaiTransaction[] }
interface CivitaiBlob { type?: string; available?: boolean; url?: string; id?: string; blockedReason?: string }
interface CivitaiOutput { images?: CivitaiBlob[]; errors?: string[] }
interface CivitaiStep { $type?: string; status?: string; output?: CivitaiOutput }
interface CivitaiPayload {
  id?: string; status?: string; steps?: CivitaiStep[]; cost?: CivitaiCost; transactions?: CivitaiTransactions
  title?: string; detail?: string
}
export interface CivitaiResult { id: string; status: string; cost: number; insufficient: boolean; breakdown: string; imageUrl: string }
export interface CivitaiQuote { body: string; scope: string; at: number; cost: number; insufficient: boolean; breakdown: string }

function integer(value: number, min: number, max: number, label: string): void {
  if (!Number.isSafeInteger(value) || value < min || value > max) { throw new Error(`${label}需为 ${min}～${max} 的整数`) }
}
export function civitaiModel(value: string, kind: string = 'checkpoint'): string {
  const text = value.trim()
  const match = /^urn:air:(sdxl|pony|illustrious|noobai):(checkpoint|lora):civitai:([1-9][0-9]*)@([1-9][0-9]*)(?:\+[1-9][0-9]*)?(?:\.(?:safetensor|safetensors|ckpt))?$/.exec(text)
  if (!match || match[2] !== kind) { throw new Error(`请填写 SDXL 系列${kind === 'lora' ? 'LoRA' : '模型'}完整 AIR（含模型与版本 ID）`) }
  return text
}
export function validateCivitaiPreset(p: CivitaiPreset, allowEmptyModel: boolean = false): void {
  if (p.id !== 'illustration' && p.id !== 'realistic') { throw new Error('画风预设无效') }
  if (!p.title.trim() || p.title.length > 60) { throw new Error('预设名称需为 1～60 字') }
  if (p.model || !allowEmptyModel) { civitaiModel(p.model) }
  if (p.prefix.length > 3000 || p.negative.length > 10000) { throw new Error('画风描述或反向提示过长') }
  integer(p.width, 64, 2048, '宽度'); integer(p.height, 64, 2048, '高度')
  if (p.width % 16 !== 0 || p.height % 16 !== 0) { throw new Error('宽度和高度需为 16 的倍数') }
  integer(p.steps, 1, 150, '步数'); integer(p.seed, -1, 2147483647, '种子（-1 随机）')
  if (!Number.isFinite(p.cfg) || p.cfg < 0 || p.cfg > 30) { throw new Error('CFG 需为 0～30') }
  if (CIVITAI_SAMPLERS.indexOf(p.sampler) < 0 || CIVITAI_SCHEDULES.indexOf(p.schedule) < 0) { throw new Error('采样器或调度器无效') }
  if (['auto', 'yellow', 'bluegreen'].indexOf(p.currency) < 0) { throw new Error('Buzz 币种选择无效') }
  if (!Array.isArray(p.loras) || p.loras.length > 4) { throw new Error('本版每个预设最多 4 个 LoRA') }
  const seen = new Set<string>()
  for (const lora of p.loras) {
    const model = civitaiModel(lora.model, 'lora')
    if (seen.has(model) || !Number.isFinite(lora.strength) || lora.strength < 0 || lora.strength > 4) { throw new Error('LoRA 重复或强度无效（0～4）') }
    seen.add(model)
  }
}
export function buildCivitaiBody(preset: CivitaiPreset, prompt: string, externalId?: string): string {
  validateCivitaiPreset(preset)
  if (!prompt.trim()) { throw new Error('请先输入画面描述') }
  const full = [preset.prefix.trim(), prompt.trim()].filter((part: string) => part.length > 0).join(', ')
  if (full.length > 10000) { throw new Error('画风与画面描述合计不能超过 10000 字') }
  const loras: Record<string, number> = {}
  for (const lora of preset.loras) { loras[civitaiModel(lora.model, 'lora')] = lora.strength }
  const input: CivitaiInput = { engine: 'sdcpp', ecosystem: 'sdxl', operation: 'createImage',
    checkpointModel: civitaiModel(preset.model), prompt: full, negativePrompt: preset.negative,
    width: preset.width, height: preset.height, steps: preset.steps, cfgScale: preset.cfg,
    sampleMethod: preset.sampler, schedule: preset.schedule, quantity: 1, loras }
  if (preset.seed >= 0) { input.seed = preset.seed }
  const body: CivitaiBody = { steps: [{ $type: 'imageGen', input }], currencies: preset.currency === 'yellow' ? ['yellow'] : preset.currency === 'bluegreen' ? ['blue', 'green'] : [], upgradeMode: 'manual' }
  if (externalId !== undefined) {
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(externalId)) { throw new Error('任务幂等标识无效') }
    body.externalId = externalId
  }
  return JSON.stringify(body)
}
export function civitaiQuery(id: string): CivitaiWire {
  if (!/^[A-Za-z0-9_-]{1,160}$/.test(id)) { throw new Error('Civitai 任务编号无效') }
  return { method: 'GET', endpoint: `${CIVITAI_WORKFLOWS}/${id}?wait=0`, body: '' }
}
/** Rebuild persisted input before a recoverable paid POST; unknown fields are rejected. */
export function validateCivitaiSubmission(request: string, id: string, prompt: string, model: string): void {
  if (!request || request.length > 50000) { throw new Error('本地任务请求无效') }
  try {
    const body = JSON.parse(request) as CivitaiBody
    if (body.externalId !== id || body.steps.length !== 1 || body.steps[0].$type !== 'imageGen') { throw new Error('任务身份无效') }
    const input = body.steps[0].input
    if (typeof input.prompt !== 'string' || typeof input.negativePrompt !== 'string') { throw new Error('任务描述无效') }
    if (input.engine !== 'sdcpp' || input.ecosystem !== 'sdxl' || input.operation !== 'createImage' || input.quantity !== 1 || input.checkpointModel !== model ||
      !prompt.trim() || (input.prompt !== prompt.trim() && !input.prompt.endsWith(', ' + prompt.trim()))) { throw new Error('任务参数不一致') }
    const p = new CivitaiPreset(); p.model = input.checkpointModel; p.prefix = ''; p.negative = input.negativePrompt
    p.width = input.width; p.height = input.height; p.steps = input.steps; p.cfg = input.cfgScale; p.sampler = input.sampleMethod
    p.schedule = input.schedule; p.seed = input.seed ?? -1
    p.currency = JSON.stringify(body.currencies) === '["yellow"]' ? 'yellow' : JSON.stringify(body.currencies) === '["blue","green"]' ? 'bluegreen' : 'auto'
    p.loras = Object.keys(input.loras).map((air: string): CivitaiLora => { return { model: air, strength: input.loras[air] } })
    if (buildCivitaiBody(p, input.prompt, id) !== request) { throw new Error('任务内容已改变') }
  } catch (_) { throw new Error('本地任务请求或幂等标识不一致，已停止提交') }
}
export function civitaiStatus(status: string): string {
  if (status === 'draft') { return '准备提交' }; if (status === 'submitting') { return '提交结果待确认' }
  if (status === 'unassigned' || status === 'scheduled') { return '排队中' }
  if (status === 'preparing') { return '加载模型中' }; if (status === 'processing') { return '正在生成' }
  if (status === 'succeeded') { return '生成完成，待保存' }; if (status === 'saved') { return '已保存到图片库' }
  if (status === 'failed') { return '生成失败' }; if (status === 'expired') { return '远端任务已过期' }
  if (status === 'canceled') { return '远端任务已取消' }; return '状态待确认'
}
export function civitaiTerminal(status: string): boolean { return ['succeeded', 'failed', 'expired', 'canceled', 'saved'].indexOf(status) >= 0 }
export function parseCivitaiResult(status: number, text: string, token: string, preview: boolean = false): CivitaiResult {
  let payload: CivitaiPayload | undefined
  try { const parsed = JSON.parse(text) as CivitaiPayload; if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) { payload = parsed } } catch (_) { }
  if (status !== 200 && status !== 202) {
    const label = status === 401 ? 'Token 无效或已过期' : status === 403 ? '账号或模型权限不足' : status === 402 ? 'Buzz 余额不足' :
      status === 404 ? '接口或任务不存在' : status === 429 ? '服务限流，请稍后查询；不会自动重复提交' :
      status >= 500 ? 'Civitai 服务暂时不可用' : 'Civitai 拒绝了请求，请检查模型与参数'
    const detail = typeof payload?.detail === 'string' ? payload.detail : typeof payload?.title === 'string' ? payload.title : ''
    throw new Error(`${label}（HTTP ${status}）${detail ? '：' + safeImageMessage(detail, token) : ''}`)
  }
  if (!payload) { throw new Error('Civitai 未返回有效 JSON，可能遇到网络验证页') }
  const cost = payload.cost?.total
  if (preview && (!Number.isSafeInteger(cost) || (cost ?? -1) < 0)) { throw new Error('Civitai 未返回可核对的费用，未允许提交生成') }
  const id = typeof payload.id === 'string' ? payload.id : ''
  const state = typeof payload.status === 'string' ? payload.status : ''
  if (!preview && (!/^[A-Za-z0-9_-]{1,160}$/.test(id) || ['unassigned', 'preparing', 'scheduled', 'processing', 'succeeded', 'failed', 'expired', 'canceled'].indexOf(state) < 0)) {
    throw new Error('Civitai 任务编号或状态无效，保留本地任务供后续确认')
  }
  let url = ''; let breakdown = ''
  if (Array.isArray(payload.transactions?.list)) {
    const parts: string[] = []
    for (const tx of payload.transactions!.list!) {
      if (tx.type === 'debit' && ['blue', 'green', 'yellow'].indexOf(tx.accountType ?? '') >= 0 && Number.isSafeInteger(tx.amount) && tx.amount! >= 0) {
        parts.push(`${tx.accountType === 'blue' ? '蓝色' : tx.accountType === 'green' ? '绿色' : '黄色'} ${tx.amount}`)
      }
    }; breakdown = parts.join('，')
  }
  if (state === 'succeeded' && Array.isArray(payload.steps)) {
    for (const step of payload.steps) {
      if (step.$type !== 'imageGen' || !Array.isArray(step.output?.images)) { continue }
      for (const blob of step.output!.images!) {
        if (blob.available === true && blob.type === 'image' && typeof blob.url === 'string' && /^https:\/\/[^\s/@?#]+(?:\/[^\s]*)?$/i.test(blob.url)) { url = blob.url; break }
      }
      if (url) { break }
    }
  }
  return { id, status: state, cost: Number.isSafeInteger(cost) && cost! >= 0 ? cost! : -1,
    insufficient: payload.transactions?.insufficientBuzz === true, breakdown, imageUrl: url }
}
export function requireCivitaiQuote(quote: CivitaiQuote, body: string, scope: string, now: number): void {
  if (quote.body !== body || quote.scope !== scope || quote.insufficient || !Number.isSafeInteger(quote.cost) || quote.cost < 0 ||
    !Number.isFinite(quote.at) || now < quote.at || now - quote.at > 300000) { throw new Error('费用预览已失效或余额不足，请重新预估') }
}
