import { GROK_BASE_URL, GROK_DEFAULT_MODEL } from './GrokApi'
import { AiConnectionOptions, aiOptionalRequestFields, copyAiOptions } from './AiConnectionOptions'
import { normalizedModelContext,parseModelContextWindow,aiContextEndpoint,AiModelContextPolicy,modelContextPolicy,applyModelContext } from './AiModelContext'

export class AiConnectionProfile {
  id: string
  name: string
  provider: string
  baseUrl: string
  model: string
  apiKey: string
  credentialId: string = ''
  options: AiConnectionOptions = new AiConnectionOptions()

  constructor(id: string = '', name: string = '', provider: string = 'custom', baseUrl: string = '', model: string = '', apiKey: string = '') {
    this.id = id; this.name = name; this.provider = provider
    this.baseUrl = baseUrl; this.model = model; this.apiKey = apiKey
  }
}

export class AiConnectionDocument {
  version: number = 1
  activeId: string = ''
  profiles: AiConnectionProfile[] = []
  credentials: AiCredential[] = []
  modelContexts:AiModelContextPolicy[]=[]
}

export class AiCredential {
  id: string = ''
  name: string = ''
  provider: string = 'custom'
  baseUrl: string = ''
  apiKey: string = ''
  models: string[] = []
}

export function aiAccountRoot(url: string): string {
  return url.trim().replace(/\/+$/, '').replace(/\/chat\/completions$/, '')
}

export function aiModelsForAccount(account: AiCredential, profiles: AiConnectionProfile[]): string[] {
  const models = [...account.models]
  for (const profile of profiles) {
    if (profile.credentialId === account.id && profile.model.length <= 200 && models.indexOf(profile.model) < 0) { models.push(profile.model) }
  }
  return models.slice(0, 300)
}

function hydrateAiCredentials(doc: AiConnectionDocument): AiConnectionDocument {
  for (const profile of doc.profiles) {
    const account = doc.credentials.find((item: AiCredential) => item.id === profile.credentialId)
    if (account === undefined) { throw new Error('此模型的 Key 已不存在，请重新选择账号') }
    profile.apiKey = account.apiKey; profile.baseUrl = account.baseUrl; profile.provider = account.provider
    const policy=doc.modelContexts.find((item)=>item.credentialId===profile.credentialId&&item.endpoint===aiContextEndpoint(profile.baseUrl)&&item.model===profile.model)
    profile.options=policy===undefined?normalizedModelContext(profile.options,profile.baseUrl,profile.model):applyModelContext(profile.options,policy,profile.baseUrl,profile.model)
  }
  return doc
}

function migrateAiCredentials(doc: AiConnectionDocument): void {
  doc.credentials = []
  for (const profile of doc.profiles) {
    let account = doc.credentials.find((item: AiCredential) => item.apiKey === profile.apiKey &&
      aiAccountRoot(item.baseUrl) === aiAccountRoot(profile.baseUrl) && item.provider === profile.provider)
    if (account === undefined) {
      account = new AiCredential(); account.id = `key-${profile.id}`; account.name = profile.name
      account.apiKey = profile.apiKey; account.baseUrl = profile.baseUrl; account.provider = profile.provider
      doc.credentials.push(account)
    }
    profile.credentialId = account.id
    if (profile.model && profile.model.length <= 200 && account.models.indexOf(profile.model) < 0 && account.models.length < 300) { account.models.push(profile.model) }
  }
}

// 密钥只存一份；返回给调用者的兼容 apiKey 字段不写进模型配置。
function serializeAiConnections(doc: AiConnectionDocument): string {
  const stored = new AiConnectionDocument(); stored.activeId = doc.activeId; stored.credentials = doc.credentials;stored.modelContexts=doc.modelContexts
  stored.profiles = doc.profiles.map((profile: AiConnectionProfile) => {
    const next = copyAiConnection(profile); next.apiKey = ''; return next
  })
  return JSON.stringify(stored)
}

export class AiProviderPreset {
  id: string
  name: string
  baseUrl: string
  model: string
  constructor(id: string, name: string, baseUrl: string, model: string) {
    this.id = id; this.name = name; this.baseUrl = baseUrl; this.model = model
  }
}

// DZMM 使用用户提供的 v1 Chat Completions 示例；地址和模型仍可按后台覆盖。
export function aiProviderPresets(): AiProviderPreset[] {
  return [new AiProviderPreset('deepseek', 'DeepSeek', 'https://api.deepseek.com', 'deepseek-chat'),
    new AiProviderPreset('dzmm', 'DZMM AI', 'https://api.sillytraven.dev/api/ai/v1', 'x-apex-surge-0505-16k'),
    new AiProviderPreset('openai', 'OpenAI', 'https://api.openai.com/v1', 'gpt-4o'),
    new AiProviderPreset('xai', 'Grok（xAI）', GROK_BASE_URL, GROK_DEFAULT_MODEL),
    new AiProviderPreset('openrouter', 'OpenRouter', 'https://openrouter.ai/api/v1', ''),
    new AiProviderPreset('dashscope', '通义千问', 'https://dashscope.aliyuncs.com/compatible-mode/v1', 'qwen-plus'),
    new AiProviderPreset('siliconflow', '硅基流动', 'https://api.siliconflow.cn/v1', ''),
    new AiProviderPreset('custom', '自定义 API', '', '')]
}

export function copyAiConnection(profile: AiConnectionProfile): AiConnectionProfile {
  const next = new AiConnectionProfile(profile.id, profile.name, profile.provider, profile.baseUrl, profile.model, profile.apiKey)
  next.options = normalizedModelContext(profile.options,profile.baseUrl,profile.model)
  next.credentialId = profile.credentialId ?? ''
  return next
}

export function validateAiConnection(profile: AiConnectionProfile): AiConnectionProfile {
  const next = new AiConnectionProfile(profile.id.trim(), profile.name.trim(), profile.provider.trim(),
    profile.baseUrl.trim().replace(/\/+$/, ''), profile.model.trim(), profile.apiKey.trim())
  if (!next.name) { throw new Error('请填写连接名称') }
  if (!next.apiKey || !next.baseUrl || !next.model) { throw new Error('请完整填写 API Key、地址和模型') }
  if (next.model.length > 200) { throw new Error('模型名称过长，请填写模型 ID') }
  next.options = normalizedModelContext(profile.options,next.baseUrl,next.model)
  next.credentialId = profile.credentialId ?? ''
  aiOptionalRequestFields(next.options)
  // 不允许 URL 中夹带认证信息或查询参数；认证统一通过加密保存的 Key 发送。
  if (!/^https:\/\/[a-zA-Z0-9.-]+(?::\d{1,5})?(?:\/[^\s?#]*)?$/.test(next.baseUrl)) {
    throw new Error('请填写有效的 HTTPS API 地址，不含账号、查询参数或片段')
  }
  return next
}

export function parseAiConnections(raw: string): AiConnectionDocument {
  let doc: AiConnectionDocument
  try { doc = JSON.parse(raw) as AiConnectionDocument }
  catch (_) { throw new Error('连接配置无法解析，未覆盖已保存数据') }
  if (doc === null || doc.version !== 1 || typeof doc.activeId !== 'string' || !Array.isArray(doc.profiles)) {
    throw new Error('连接配置格式异常，未覆盖已保存数据')
  }
  const ids: string[] = []
  if(!Array.isArray(doc.modelContexts)){doc.modelContexts=[]}
  doc.modelContexts=doc.modelContexts.filter((item)=>item!==null&&typeof item.credentialId==='string'&&typeof item.endpoint==='string'&&typeof item.model==='string'&&
    Number.isSafeInteger(item.windowTokens)&&item.windowTokens>=0&&typeof item.enabled==='boolean'&&typeof item.source==='string')
  for (const item of doc.profiles) {
    if (item === null || typeof item.id !== 'string' || !item.id || ids.indexOf(item.id) >= 0 ||
      typeof item.name !== 'string' || typeof item.provider !== 'string' || typeof item.baseUrl !== 'string' ||
      typeof item.model !== 'string' || typeof item.apiKey !== 'string') {
      throw new Error('连接配置格式异常，未覆盖已保存数据')
    }
    ids.push(item.id)
    if (item.options === undefined) { item.options = new AiConnectionOptions() }
    item.options=normalizedModelContext(item.options,item.baseUrl,item.model)
    aiOptionalRequestFields(item.options)
  }
  if ((doc.profiles.length > 0 && ids.indexOf(doc.activeId) < 0) || (doc.profiles.length === 0 && doc.activeId !== '')) {
    throw new Error('活动连接不存在，未覆盖已保存数据')
  }
  if (doc.credentials === undefined || (doc.credentials.length === 0 && doc.profiles.some((p: AiConnectionProfile) => !p.credentialId))) {
    migrateAiCredentials(doc)
  } else {
    if (!Array.isArray(doc.credentials)) { throw new Error('Key 列表无法读取，未覆盖数据') }
    const accountIds: string[] = []
    for (const account of doc.credentials) {
      if (account === null || typeof account.id !== 'string' || !account.id || accountIds.indexOf(account.id) >= 0 ||
        typeof account.name !== 'string' || typeof account.baseUrl !== 'string' || typeof account.apiKey !== 'string' ||
        typeof account.provider !== 'string' || !Array.isArray(account.models) || account.models.length > 300 ||
        account.models.some((model: string) => typeof model !== 'string' || model.length > 200)) {
        throw new Error('Key 列表格式异常，未覆盖数据')
      }
      accountIds.push(account.id)
    }
  }
  return hydrateAiCredentials(doc)
}

export function activeAiConnection(doc: AiConnectionDocument): AiConnectionProfile | undefined {
  return doc.profiles.find((profile: AiConnectionProfile) => profile.id === doc.activeId)
}

export interface AiConnectionStorage {
  read(): Promise<string>
  write(raw: string): Promise<void>
  legacy(): Promise<AiConnectionProfile | undefined>
}

/** 状态与密钥在同一文档提交；同一实例串行处理，失败不会阻塞后续重试。 */
export class AiConnectionRepository {
  private storage: AiConnectionStorage
  private pending: Promise<void> = Promise.resolve()
  constructor(storage: AiConnectionStorage) { this.storage = storage }

  private async serial<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.pending.then(operation)
    this.pending = result.then(() => {}, () => {})
    return result
  }

  private async readDocument(): Promise<AiConnectionDocument> {
    const raw = await this.storage.read()
    if (raw.length > 0) {
      const doc = parseAiConnections(raw)
      const stored = serializeAiConnections(doc)
      if (stored !== raw) { await this.storage.write(stored) }
      return doc
    }
    const doc = new AiConnectionDocument()
    const legacy = await this.storage.legacy()
    if (legacy !== undefined) { doc.profiles = [legacy]; doc.activeId = legacy.id }
    migrateAiCredentials(doc)
    // 即使没有旧配置也写入空文档，避免以后删除时复活旧配置。
    await this.storage.write(serializeAiConnections(doc))
    return doc
  }

  async load(): Promise<AiConnectionDocument> { return this.serial(() => this.readDocument()) }

  async save(profile: AiConnectionProfile): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      const explicitContext=profile.options?.contextModel===profile.model.trim()&&profile.options?.contextEndpoint===aiContextEndpoint(profile.baseUrl)
      const draft = copyAiConnection(profile)
      const account = doc.credentials.find((item: AiCredential) => item.id === draft.credentialId)
      if (draft.credentialId && account === undefined) { throw new Error('Key 已被删除，请重新选择账号') }
      // 老调用者仍可传完整配置；明确引用账号的 UI 则直接使用账号最新值。
      if (account !== undefined && (!draft.apiKey || (draft.apiKey === account.apiKey && draft.baseUrl === account.baseUrl))) {
        draft.apiKey = account.apiKey; draft.baseUrl = account.baseUrl; draft.provider = account.provider
      } else if (account !== undefined) { draft.credentialId = '' }
      const next = validateAiConnection(draft)
      if (next.id) {
        if (!doc.profiles.some((item: AiConnectionProfile) => item.id === next.id)) { throw new Error('连接已被删除，请重新选择') }
      } else {
        next.id = `connection-${Date.now()}-${Math.random().toString(36).slice(2)}`
      }
      if (!next.credentialId) {
        let existing = doc.credentials.find((item: AiCredential) => item.apiKey === next.apiKey && item.provider === next.provider &&
          aiAccountRoot(item.baseUrl) === aiAccountRoot(next.baseUrl))
        if (existing === undefined) {
          existing = new AiCredential(); existing.id = `key-${Date.now()}-${Math.random().toString(36).slice(2)}`
          existing.name = next.name; existing.provider = next.provider; existing.baseUrl = next.baseUrl; existing.apiKey = next.apiKey
          doc.credentials.push(existing)
        }
        next.credentialId = existing.id
      }
      doc.profiles = [...doc.profiles.filter((item: AiConnectionProfile) => item.id !== next.id), next]
      if(explicitContext){
        const policy=modelContextPolicy(next.options,next.baseUrl,next.model);policy.credentialId=next.credentialId;policy.source=next.options.contextSource
        doc.modelContexts=[...doc.modelContexts.filter((item)=>!(item.credentialId===policy.credentialId&&item.endpoint===policy.endpoint&&item.model===policy.model)),policy]
      }
      const savedAccount = doc.credentials.find((item: AiCredential) => item.id === next.credentialId)!
      if (savedAccount.models.indexOf(next.model) < 0) { savedAccount.models = [...savedAccount.models.slice(-299), next.model] }
      doc.activeId = next.id
      await this.storage.write(serializeAiConnections(doc))
      return hydrateAiCredentials(doc)
    })
  }

  async activate(id: string): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      const profile = doc.profiles.find((item: AiConnectionProfile) => item.id === id)
      if (profile === undefined) { throw new Error('连接已不存在，请重新选择') }
      validateAiConnection(profile)
      doc.activeId = id
      await this.storage.write(serializeAiConnections(doc))
      return doc
    })
  }

  async remove(id: string): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      if (!doc.profiles.some((item: AiConnectionProfile) => item.id === id)) { throw new Error('连接已不存在，请重新选择') }
      doc.profiles = doc.profiles.filter((item: AiConnectionProfile) => item.id !== id)
      if (doc.activeId === id) { doc.activeId = doc.profiles[0]?.id ?? '' }
      await this.storage.write(serializeAiConnections(doc))
      return doc
    })
  }

  async saveCredential(value: AiCredential): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      const checked = validateAiConnection(new AiConnectionProfile('', value.name, value.provider, value.baseUrl, 'account', value.apiKey))
      const previous = doc.credentials.find((item: AiCredential) => item.id === value.id)
      if (value.id && previous === undefined) { throw new Error('Key 已被删除，请重新添加') }
      const next = new AiCredential(); next.id = value.id || `key-${Date.now()}-${Math.random().toString(36).slice(2)}`
      next.name = checked.name; next.provider = checked.provider; next.baseUrl = checked.baseUrl; next.apiKey = checked.apiKey
      next.models = previous !== undefined && previous.apiKey === next.apiKey && previous.baseUrl === next.baseUrl ? previous.models : []
      doc.credentials = [...doc.credentials.filter((item: AiCredential) => item.id !== next.id), next]
      await this.storage.write(serializeAiConnections(doc)); return hydrateAiCredentials(doc)
    })
  }

  async removeCredential(id: string): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      if (!doc.credentials.some((item: AiCredential) => item.id === id)) { throw new Error('Key 已不存在') }
      doc.credentials = doc.credentials.filter((item: AiCredential) => item.id !== id)
      doc.modelContexts=doc.modelContexts.filter((item)=>item.credentialId!==id)
      doc.profiles = doc.profiles.filter((item: AiConnectionProfile) => item.credentialId !== id)
      if (!doc.profiles.some((item: AiConnectionProfile) => item.id === doc.activeId)) { doc.activeId = doc.profiles[0]?.id ?? '' }
      await this.storage.write(serializeAiConnections(doc)); return doc
    })
  }

  async rememberModels(id: string, baseUrl: string, apiKey: string, models: string[]): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      const account = doc.credentials.find((item: AiCredential) => item.id === id)
      if (account === undefined || account.apiKey !== apiKey || account.baseUrl !== baseUrl) { throw new Error('账号已改变，请重新读取模型') }
      account.models = models.filter((model: string, index: number) => model.trim().length > 0 && model.length <= 200 && models.indexOf(model) === index).slice(0, 300)
      await this.storage.write(serializeAiConnections(doc)); return doc
    })
  }

  async rememberContextWindow(id:string,baseUrl:string,model:string,tokens:number,source:string='response',apiKey?:string):Promise<void>{
    if(!Number.isSafeInteger(tokens)||tokens<=0){return}
    return this.serial(async()=>{
      const doc=await this.readDocument(),account=doc.credentials.find((item)=>item.id===id)
      if(account===undefined||aiContextEndpoint(account.baseUrl)!==aiContextEndpoint(baseUrl)||(apiKey!==undefined&&account.apiKey!==apiKey)){return}
      const existing=doc.modelContexts.find((item)=>item.credentialId===id&&item.endpoint===aiContextEndpoint(baseUrl)&&item.model===model)
      if(existing?.source==='manual'&&existing.windowTokens>0&&(source!=='response'||tokens>=existing.windowTokens)){return}
      const policy=new AiModelContextPolicy();policy.credentialId=id;policy.endpoint=aiContextEndpoint(baseUrl);policy.model=model;policy.windowTokens=tokens
      policy.enabled=existing?.enabled??true;policy.source=source
      doc.modelContexts=[...doc.modelContexts.filter((item)=>!(item.credentialId===id&&item.endpoint===policy.endpoint&&item.model===model)),policy]
      await this.storage.write(serializeAiConnections(hydrateAiCredentials(doc)))
    })
  }

  async selectModel(profileId: string, model: string): Promise<AiConnectionDocument> {
    return this.serial(async () => {
      const doc = await this.readDocument()
      const profile = doc.profiles.find((item: AiConnectionProfile) => item.id === profileId)
      if (profile === undefined) { throw new Error('AI 配置已不存在') }
      if (!model.trim() || model.length > 200) { throw new Error('请填写有效模型名称') }
      profile.model = model.trim()
      const account = doc.credentials.find((item: AiCredential) => item.id === profile.credentialId)!
      if (account.models.indexOf(profile.model) < 0) { account.models = [...account.models.slice(-299), profile.model] }
      await this.storage.write(serializeAiConnections(hydrateAiCredentials(doc))); return doc
    })
  }
}
