import { preferences } from '@kit.ArkData'
import { AiConfig } from './AiClient'
import { AiConnectionStore } from './AiConnectionStore'
import { canonConnectionChoice } from '../model/CanonConnectionChoice'
import { CanonRecoveryOptions,validateCanonRecoveryOptions } from '../model/CanonRecoveryOptions'

export async function loadCanonRecoveryOptions(context:Context,story:string,source:string):Promise<CanonRecoveryOptions>{
  const prefs=await preferences.getPreferences(context,'CanonRecovery'),prefix=`${story}/${source}/`,value=new CanonRecoveryOptions()
  value.automatic=Boolean(await prefs.get(prefix+'automatic',true));value.connectionId=String(await prefs.get(prefix+'connectionId',''))
  value.tokens=Number(await prefs.get(prefix+'tokens',16384));value.timeout=Number(await prefs.get(prefix+'timeout',0))
  value.attempts=Number(await prefs.get(prefix+'attempts',5));value.maxRequests=Number(await prefs.get(prefix+'requests',0))
  if(!value.connectionId){value.connectionId=canonConnectionChoice(await AiConnectionStore.get(context).load())?.id??''}
  return value
}
export async function saveCanonRecoveryOptions(context:Context,story:string,source:string,value:CanonRecoveryOptions):Promise<void>{
  validateCanonRecoveryOptions(value)
  const prefs=await preferences.getPreferences(context,'CanonRecovery'),prefix=`${story}/${source}/`
  await prefs.put(prefix+'automatic',value.automatic);await prefs.put(prefix+'connectionId',value.connectionId)
  await prefs.put(prefix+'tokens',value.tokens);await prefs.put(prefix+'timeout',value.timeout)
  await prefs.put(prefix+'attempts',value.attempts);await prefs.put(prefix+'requests',value.maxRequests);await prefs.flush()
}
export async function requireCanonRecoveryConfig(context:Context,value:CanonRecoveryOptions):Promise<AiConfig>{
  validateCanonRecoveryOptions(value)
  const doc=await AiConnectionStore.get(context).load(),profile=canonConnectionChoice(doc,value.connectionId)
  if(profile===undefined){throw new Error('待补恢复连接已不存在，请在恢复设置中选择已保存的模型')}
  return {apiKey:profile.apiKey,baseUrl:profile.baseUrl,model:profile.model,connectionOptions:profile.options}
}
