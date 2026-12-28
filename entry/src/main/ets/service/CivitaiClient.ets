import { http } from '@kit.NetworkKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { util } from '@kit.ArkTS'
import { ImageOperation } from './ImageOperation'
import { CIVITAI_WORKFLOWS, CivitaiWire, CivitaiResult, parseCivitaiResult, civitaiQuery } from './CivitaiProtocol'

export interface CivitaiHttpResponse { status: number; text: string }
export interface CivitaiTransport { send(wire: CivitaiWire, token: string, operation: ImageOperation): Promise<CivitaiHttpResponse> }
export class HttpCivitaiTransport implements CivitaiTransport {
  async send(wire: CivitaiWire, token: string, operation: ImageOperation): Promise<CivitaiHttpResponse> {
    const workflow = /^https:\/\/orchestration\.civitai\.com\/v2\/consumer\/workflows(?:\?|\/|$)/.test(wire.endpoint)
    const catalog = wire.method === 'GET' && /^https:\/\/civitai\.com\/api\/v1\/model-versions\/[1-9][0-9]*$/.test(wire.endpoint)
    if ((!workflow && !catalog) || ['GET', 'POST'].indexOf(wire.method) < 0) { throw new Error('拒绝向非官方任务地址发送 Token') }
    operation.check()
    const request = http.createHttp()
    try {
      const headers: Record<string, string> = { 'Content-Type': 'application/json' }
      if (token.trim()) { headers['Authorization'] = `Bearer ${token.trim()}` }
      const options: http.HttpRequestOptions = { method: wire.method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.STRING, usingCache: false, connectTimeout: 15000, readTimeout: 30000, maxLimit: 4 * 1024 * 1024 }
      if (wire.method === 'POST') { options.extraData = wire.body }
      const result = await operation.wait(request.request(wire.endpoint, options))
      return { status: result.responseCode, text: String(result.result) }
    } catch (_) { operation.check(); throw new Error('Civitai 网络连接失败；提交结果可能尚未确认，请从任务记录恢复，勿重复新建') }
    finally { request.destroy() }
  }
}
export async function civitaiTokenScope(token: string): Promise<string> {
  if (!token.trim() || token.length > 4096) { throw new Error('请先在 Civitai 设置中保存有效 Token') }
  const md = cryptoFramework.createMd('SHA256')
  await md.update({ data: new util.TextEncoder().encodeInto(token.trim()) })
  return new util.Base64Helper().encodeToStringSync((await md.digest()).data)
}
export class CivitaiClient {
  private readonly token: string
  private readonly transport: CivitaiTransport
  constructor(token: string, transport: CivitaiTransport = new HttpCivitaiTransport()) {
    if (!token.trim()) { throw new Error('请先配置 Civitai Token') }
    this.token = token.trim(); this.transport = transport
  }
  async preview(body: string, operation: ImageOperation): Promise<CivitaiResult> {
    const wire: CivitaiWire = { method: 'POST', endpoint: `${CIVITAI_WORKFLOWS}?whatif=true&wait=0`, body }
    const result = await this.transport.send(wire, this.token, operation); operation.check()
    return parseCivitaiResult(result.status, result.text, this.token, true)
  }
  async submit(body: string, operation: ImageOperation): Promise<CivitaiResult> {
    const wire: CivitaiWire = { method: 'POST', endpoint: `${CIVITAI_WORKFLOWS}?whatif=false&wait=0`, body }
    const result = await this.transport.send(wire, this.token, operation); operation.check()
    return parseCivitaiResult(result.status, result.text, this.token)
  }
  async query(id: string, operation: ImageOperation): Promise<CivitaiResult> {
    const result = await this.transport.send(civitaiQuery(id), this.token, operation); operation.check()
    const parsed = parseCivitaiResult(result.status, result.text, this.token)
    if (parsed.id !== id) { throw new Error('Civitai 返回了不匹配的任务编号') }; return parsed
  }
}
