import { CivitaiTransport, HttpCivitaiTransport } from './CivitaiClient'
import { CivitaiWire, civitaiModel } from './CivitaiProtocol'
import { ImageOperation } from './ImageOperation'
import { safeImageMessage } from './ImageProtocol'

interface CivitaiModelInfo { name?: string; type?: string }
interface CivitaiVersionInfo { id?: number; modelId?: number; name?: string; baseModel?: string; air?: string; model?: CivitaiModelInfo }
export interface CivitaiResolvedModel { air: string; label: string }
export function civitaiVersionId(value: string): number {
  const text = value.trim()
  if (/^[1-9][0-9]*$/.test(text) && Number.isSafeInteger(Number(text))) { return Number(text) }
  if (!/^https:\/\/(?:www\.)?civitai\.com\/models\/[1-9][0-9]*(?:\/[^?\s#]*)?\?[^#\s]+(?:#[^\s]*)?$/.test(text)) { throw new Error('请粘贴包含 modelVersionId 的官方模型链接，或直接填写版本 ID') }
  const ids = text.match(/[?&]modelVersionId=[1-9][0-9]*(?=&|#|$)/g)
  if (!ids || ids.length !== 1) { throw new Error('链接需且只能包含一个 modelVersionId，请在网站先选定版本') }
  const id = Number(ids[0].split('=')[1])
  if (!Number.isSafeInteger(id)) { throw new Error('模型版本 ID 无效') }; return id
}
export async function resolveCivitaiModel(value: string, token: string, operation: ImageOperation, transport: CivitaiTransport = new HttpCivitaiTransport()): Promise<CivitaiResolvedModel> {
  const id = civitaiVersionId(value)
  const wire: CivitaiWire = { method: 'GET', endpoint: `https://civitai.com/api/v1/model-versions/${id}`, body: '' }
  const response = await transport.send(wire, token, operation); operation.check()
  if (response.status !== 200) { throw new Error(`模型资料读取失败（HTTP ${response.status}），请检查版本、访问权限或稍后重试`) }
  let info: CivitaiVersionInfo
  try { info = JSON.parse(response.text) as CivitaiVersionInfo } catch (_) { throw new Error('模型资料不是 JSON，可能遇到网站验证页') }
  if (!info || info.id !== id || !Number.isSafeInteger(info.modelId) || info.modelId! <= 0 || info.model?.type !== 'Checkpoint') { throw new Error('请选择有效的大模型版本；LoRA 不能作为底模') }
  if (typeof info.baseModel !== 'string' || !/^(SDXL|Pony$|Illustrious|NoobAI)/i.test(info.baseModel)) { throw new Error('这个版本不是首版支持的 SDXL 系列，请选择适配模型') }
  let air = ''
  if (typeof info.air === 'string' && info.air.trim()) {
    air = civitaiModel(info.air)
    const identity = /^urn:air:[a-z0-9]+:checkpoint:civitai:([1-9][0-9]*)@([1-9][0-9]*)(?:\+|\.|$)/.exec(air)
    if (!identity || Number(identity[1]) !== info.modelId || Number(identity[2]) !== id) { throw new Error('官方模型 AIR 与所选版本不一致') }
  } else {
    if (!/^SDXL(?:\s|$)/i.test(info.baseModel)) { throw new Error('模型资料未提供官方 AIR，请从详情页复制完整 AIR，不能猜测模型家族') }
    air = `urn:air:sdxl:checkpoint:civitai:${info.modelId}@${id}`
  }
  return { air,
    label: safeImageMessage(`${info.model?.name ?? ''} · ${info.name ?? ''} · ${info.baseModel}`, token) }
}
