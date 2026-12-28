import { preferences } from '@kit.ArkData'
import { AiConfig } from './AiClient'
import { AiConnectionStore } from './AiConnectionStore'
import { AiConnectionProfile } from './AiConnectionProfiles'
import { canonConnectionChoice } from '../model/CanonConnectionChoice'

export async function canonAiConnection(context:Context):Promise<AiConnectionProfile> {
  const prefs=await preferences.getPreferences(context,'CanonOrganizer')
  const selected=String(await prefs.get('connectionId',''))
  const profile=canonConnectionChoice(await AiConnectionStore.get(context).load(),selected)
  if(profile===undefined){throw new Error('整理连接已不存在，请在整理参数中选择已保存的模型连接')}
  return profile
}
export async function requireCanonConnectionConfig(context:Context):Promise<AiConfig> {
  const profile=await canonAiConnection(context)
  return {apiKey:profile.apiKey,baseUrl:profile.baseUrl,model:profile.model,connectionOptions:profile.options}
}
