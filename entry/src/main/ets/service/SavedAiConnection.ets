import { AiConfig } from './AiClient'
import { AiConnectionStore } from './AiConnectionStore'
import { activeAiConnection } from './AiConnectionProfiles'
import { modelContextPolicy } from './AiModelContext'

export async function loadAiConnectionConfig(context: Context): Promise<AiConfig | undefined> {
  const repository=AiConnectionStore.get(context),doc=await repository.load(),profile = activeAiConnection(doc)
  if (profile === undefined) { return undefined }
  const policies=doc.modelContexts.filter((item)=>item.credentialId===profile.credentialId)
  if(!policies.some((item)=>item.model===profile.model&&item.endpoint===modelContextPolicy(profile.options,profile.baseUrl,profile.model).endpoint)){
    policies.push(modelContextPolicy(profile.options,profile.baseUrl,profile.model))
  }
  return { apiKey: profile.apiKey, baseUrl: profile.baseUrl, model: profile.model, connectionOptions: profile.options,modelContexts:policies,
    onContextWindow:async(model:string,tokens:number):Promise<void>=>{await repository.rememberContextWindow(profile.credentialId,profile.baseUrl,model,tokens,'response',profile.apiKey)} }
}

/** 正式聊天和 opt-in 实测共用相同的活动连接快照。 */
export async function requireAiConnectionConfig(context: Context): Promise<AiConfig> {
  const config = await loadAiConnectionConfig(context)
  if (config === undefined) { throw new Error('尚未配置 AI 连接，请在全局设置中新增并保存') }
  return config
}
