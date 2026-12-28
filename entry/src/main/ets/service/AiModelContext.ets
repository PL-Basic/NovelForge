import { AiConnectionOptions,copyAiOptions } from './AiConnectionOptions'

export const MODEL_CONTEXT_COMPRESSION_RATIO:number=0.8
export function aiContextEndpoint(url:string):string{return url.trim().replace(/\/+$/,'').replace(/\/chat\/completions$/,'')}
export function parseModelContextWindow(value:string):number{
  const text=value.trim();if(!text){return 0};const n=Number(text)
  if(!/^\d+$/.test(text)||!Number.isSafeInteger(n)||n<0){throw new Error('模型上下文容量请填写正整数 Token，留空表示尚未取得容量')}
  return n
}
export class AiModelContextPolicy {
  endpoint:string='';model:string='';windowTokens:number=0;enabled:boolean=true
  credentialId:string='';source:string=''
}
/** Metadata belongs to the exact endpoint and model, never a reused key or another model name. */
export function normalizedModelContext(options:AiConnectionOptions,url:string,model:string):AiConnectionOptions{
  const out=copyAiOptions(options)
  if(out.contextModel!==model.trim()||out.contextEndpoint!==aiContextEndpoint(url)){
    out.contextWindowTokens='';out.contextSource='';out.contextCompression=true
  }
  try{parseModelContextWindow(out.contextWindowTokens)}catch(_){out.contextWindowTokens='';out.contextSource=''}
  out.contextModel=model.trim();out.contextEndpoint=aiContextEndpoint(url);return out
}
export function modelContextPolicy(options:AiConnectionOptions,url:string,model:string):AiModelContextPolicy{
  const normalized=normalizedModelContext(options,url,model),out=new AiModelContextPolicy()
  out.endpoint=aiContextEndpoint(url);out.model=model.trim();out.windowTokens=parseModelContextWindow(normalized.contextWindowTokens)
  out.enabled=normalized.contextCompression;return out
}
export function applyModelContext(options:AiConnectionOptions,policy:AiModelContextPolicy,url:string,model:string):AiConnectionOptions{
  const out=copyAiOptions(options)
  out.contextModel=model.trim();out.contextEndpoint=aiContextEndpoint(url);out.contextWindowTokens=policy.windowTokens>0?String(policy.windowTokens):''
  out.contextCompression=policy.enabled;out.contextSource=policy.source;return out
}
/** Reserve the user's actual output cap. This never changes that cap or declares a local overflow. */
export function modelContextTrigger(windowTokens:number,outputTokens:number):number{
  if(!Number.isSafeInteger(windowTokens)||windowTokens<=0){return 0}
  return Math.max(0,Math.min(Math.floor(windowTokens*MODEL_CONTEXT_COMPRESSION_RATIO),windowTokens-outputTokens-512))
}
export function resolveModelContext(policies:AiModelContextPolicy[]|undefined,url:string,model:string):AiModelContextPolicy|undefined{
  return policies?.find((entry)=>entry.endpoint===aiContextEndpoint(url)&&entry.model===model.trim())
}
