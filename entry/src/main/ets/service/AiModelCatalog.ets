import { http } from '@kit.NetworkKit'

import { isGrokEndpoint } from './GrokApi'

interface AiModelEntry { id: string;context_length?:number;context_window?:number }
interface AiModelList { data?: AiModelEntry[]; models?: AiModelEntry[] }
export class AiModelCatalogEntry {id:string='';contextWindowTokens:number=0}
export function parseAiModelCatalog(raw:string, baseUrl:string = ''):AiModelCatalogEntry[]{
  const payload=JSON.parse(raw) as AiModelList
  const entries = isGrokEndpoint(baseUrl) ? payload?.models : payload?.data
  if(!Array.isArray(entries)){throw new Error('服务未返回兼容的模型列表，可手动填写模型 ID')}
  const models:AiModelCatalogEntry[]=[]
  for(const item of entries){
    if(item===null||typeof item.id!=='string'||!item.id.trim()||item.id.length>200||models.some((m)=>m.id===item.id.trim())){continue}
    const next=new AiModelCatalogEntry();next.id=item.id.trim();const window=item.context_length??item.context_window
    if(typeof window==='number'&&Number.isSafeInteger(window)&&window>0){next.contextWindowTokens=window}
    models.push(next);if(models.length>=300){break}
  }
  if(!models.length){throw new Error('此账号没有返回可选模型，可手动填写模型 ID')};return models
}

export function aiModelsUrl(baseUrl: string): string {
  const root = baseUrl.trim().replace(/\/+$/, '').replace(/\/chat\/completions$/, '')
  if (!/^https:\/\/[a-zA-Z0-9.-]+(?::\d{1,5})?(?:\/[^\s?#]*)?$/.test(root)) { throw new Error('请先填写有效的 HTTPS API 地址') }
  return isGrokEndpoint(root) ? `${root}/language-models` : `${root}/models`
}

/** 只读取账号可见模型，不发起文本生成；不回显服务返回的认证错误正文。 */
export async function fetchAiModelCatalog(baseUrl: string, apiKey: string): Promise<AiModelCatalogEntry[]> {
  const endpoint = aiModelsUrl(baseUrl)
  if (!apiKey.trim()) { throw new Error('请先输入此连接的 API Key') }
  const request = http.createHttp()
  try {
    const response = await request.request(endpoint, { method: http.RequestMethod.GET,
      header: { 'Authorization': `Bearer ${apiKey.trim()}` }, expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000, readTimeout: 30000, maxLimit: 512000 })
    if (response.responseCode < 200 || response.responseCode >= 300) { throw new Error(`模型列表读取失败（HTTP ${response.responseCode}）；可手动填写模型 ID`) }
    const raw = String(response.result)
    if (raw.length > 512000) { throw new Error('模型列表过大，请手动填写模型 ID') }
    return parseAiModelCatalog(raw, baseUrl)
  } catch (error) {
    // 不透出网络层可能夹带认证信息的错误。
    if (error instanceof Error && /^(模型列表|服务未|此账号)/.test(error.message)) { throw error }
    throw new Error('模型列表读取失败，请检查网络、Key 和 URL；也可手动填写模型 ID')
  } finally { request.destroy() }
}
export async function fetchAiModels(baseUrl:string,apiKey:string):Promise<string[]>{return (await fetchAiModelCatalog(baseUrl,apiKey)).map((item)=>item.id)}
