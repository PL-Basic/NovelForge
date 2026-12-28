import { ContextAssistantSettings, ContextSelection, ContextSelectionInput, parseContextSelection, parseContextSelectionRuntime } from '../model/ContextAssistant'
import { ContextAssistantStore } from './ContextAssistantStore'
import { AiClient, AiConfig, AiCompletionResult, ChatCompletionMessage, AiCompletionTransport } from './AiClient'
import { AiConnectionDocument, AiConnectionProfile } from './AiConnectionProfiles'
import { AiConnectionOptions } from './AiConnectionOptions'
import { AiFailureDiagnostic, AiRequestFailure } from '../model/AiRequestFailure'
import { narrativeTaskPrompt } from './NarrativeTaskSkills'
import { worldbookFailureReason } from './WorldbookDirector'
import { AiCallAudit,AiDataReference } from '../model/AiCallRecord'

export const CONTEXT_SELECTION_PROMPT: string = narrativeTaskPrompt('selection')

export interface ContextSelectionProvider {
  select(input: ContextSelectionInput, settings: ContextAssistantSettings): Promise<AiCompletionResult>
  cancel(): void
}
export class CloudContextSelectionProvider implements ContextSelectionProvider {
  private readonly client: AiClient
  constructor(config: AiConfig, settings: ContextAssistantSettings, transport?: AiCompletionTransport) {
    // The role owns its small output budget, prompt and deadline, independently of the writer.
    const options = new AiConnectionOptions(); options.stream = config.connectionOptions?.stream ?? false
    this.client = new AiClient({ apiKey:config.apiKey,baseUrl:config.baseUrl,model:config.model,systemPrompt:CONTEXT_SELECTION_PROMPT,
      maxTokens:settings.maxTokens,purpose:'claim-extraction',audit:config.audit,requestScope:'context-selection',thinking:/^https:\/\/api\.deepseek\.com(?:\/|$)/i.test(config.baseUrl) ? false : undefined,
      jsonOutput:/^https:\/\/api\.deepseek\.com(?:\/|$)/i.test(config.baseUrl) || config.connectionOptions?.responseFormat==='json_object',readTimeoutMs:settings.timeoutSeconds*1000,temperature:0,connectionOptions:options,refusalAsFailure:true },undefined,transport)
  }
  cancel(): void { this.client.cancel() }
  async select(input: ContextSelectionInput, _settings: ContextAssistantSettings): Promise<AiCompletionResult> {
    return await this.client.complete([new ChatCompletionMessage('user', JSON.stringify(input))],input.objects.map((o)=>new AiDataReference('对象候选',String(o.id))))
  }
}

/** Recognize explicit refusal prose only outside the JSON selection protocol. */
export function contextSelectionRefused(result: AiCompletionResult): boolean {
  if(result.finishReason==='content_filter'){return true}
  const text=result.content.trim().slice(0,600).replace(/[’‘]/g,"'")
  if(text.startsWith('{') || text.startsWith('[')){return false}
  return /^(?:(?:很抱歉|抱歉|对不起|很遗憾)[，,。！!\s]*(?:但(?:是)?[，,\s]*)?)?(?:作为(?:一个|一名)?(?:AI|人工智能)(?:助手|语言模型)?[，,\s]*)?(?:我(?:无法|不能|不便|不会|不愿意)|无法|不能|不予|拒绝).{0,40}(?:协助|帮助|提供|处理|继续|完成|生成|回答|满足)/i.test(text) ||
    /^(?:(?:i(?:'m| am) sorry|sorry)[,.!\s]*(?:but\s+)?)?(?:as an ai(?: language model)?[,\s]*)?i(?: (?:cannot|can't|am unable to|must decline)|'m unable to)\b/i.test(text)
}

/** At most one primary and one explicitly configured refusal fallback; neither rewrites story knowledge. */
export class ContextAssistantService {
  private readonly store: ContextAssistantStore
  private provider: ContextSelectionProvider | undefined
  private cancelled: boolean = false
  private cancelWait: (()=>void)|undefined=undefined
  private readonly audit:AiCallAudit|undefined
  constructor(store: ContextAssistantStore,audit?:AiCallAudit) { this.store = store;this.audit=audit }
  cancel(): void { this.cancelled = true; this.provider?.cancel();this.cancelWait?.() }
  async select(conversationId: string, question: string, connections: AiConnectionDocument,
    provider?: ContextSelectionProvider, fallbackProvider?: ContextSelectionProvider): Promise<ContextSelection | undefined> {
    const settings = await this.store.settings()
    if (!settings.enabled) { return undefined }
    const input = await this.store.input(conversationId,question)
    if (this.cancelled) { throw new Error('资料判断已停止') }
    if(input.objects.length===0){
      if(settings.failureMode==='local'){return this.local(input,'尚无已确认的结构化对象，本轮未调用资料助手')}
      throw new Error('还没有可选择的结构化资料；请先建立故事对象，小说首次整理另做')
    }
    const cached = await this.store.cached(input,settings)
    if(this.cancelled){throw new Error('资料判断已停止')}
    if (cached !== undefined) { return cached }
    const profile = connections.profiles.find((item) => item.id === settings.profileId)
    if (profile === undefined || !profile.apiKey || !profile.baseUrl || !profile.model) {
      if (settings.failureMode === 'local') { return this.local(input,'资料助手连接尚未配置，使用本地结构化资料') }
      throw new Error('资料助手连接或 Key 已删除，请重新选择已保存的 AI')
    }
    let primaryId=0;let fallbackId=0;let primaryFinished=false;let completed=false;let refused=false;let raw='';let protocolFailure=false
    let activeStart=Date.now();const inputChars=JSON.stringify(input).length
    try {
      primaryId=await this.store.reserve(input,settings,profile.model,inputChars)
      let result:AiCompletionResult
      try{result=await this.request(input,settings,profile,provider)}catch(error){
        if(this.cancelled || !(error instanceof AiRequestFailure) || error.diagnostic.kind!=='refusal'){
          throw error instanceof Error ? error : new Error('主资料请求未完成')
        }
        refused=true
        const backup=connections.profiles.find((item)=>item.id===settings.fallbackProfileId)
        if(backup===undefined || backup.id===profile.id || !backup.apiKey || !backup.baseUrl || !backup.model){throw new Error('未配置可用的备用资料模型')}
        if(this.cancelled){throw new Error('资料判断已停止')}
        // Reserve the child while the primary is pending, leaving no duplicate-call window.
        fallbackId=await this.store.reserve(input,settings,backup.model,inputChars,primaryId)
        await this.store.finish(primaryId,input,undefined,Date.now()-activeStart,0,`主模型明确拒绝，已转备用请求 #${fallbackId}`)
        primaryFinished=true;activeStart=Date.now()
        result=await this.request(input,settings,backup,fallbackProvider)
      }
      if (this.cancelled) { throw new Error('资料判断已停止') }
      raw=result.content
      let selection:ContextSelection
      try { selection = parseContextSelectionRuntime(result.content,input,result.finishReason,settings.maxTokens) }
      catch (_) {
        protocolFailure=true
        await this.store.finish(fallbackId || primaryId,input,undefined,Date.now()-activeStart,result.content.length,
          '资料选择协议异常；已保留原始返回并改用本地资料继续',result.content)
        completed=true
        return this.local(input,'资料选择返回格式不标准，已自动改用本地资料继续')
      }
      selection.runId=fallbackId || primaryId;selection.fallbackUsed=fallbackId>0
      await this.store.finish(selection.runId,input,selection,Date.now()-activeStart,result.content.length,
        fallbackId>0?`备用模型接手主请求 #${primaryId}`:'')
      completed = true;if(this.cancelled){throw new Error('资料判断已停止')};return selection
    } catch (error) {
      if(error instanceof AiRequestFailure && error.diagnostic.kind==='invalid_json'){protocolFailure=true;raw=error.responseText}
      const cause=refused?'资料模型明确拒绝，备用请求未完成':worldbookFailureReason(error instanceof Error?error:new Error('资料请求异常'))
      try{
        if(fallbackId>0 && !completed){await this.store.finish(fallbackId,input,undefined,Date.now()-activeStart,raw.length,`备用请求未完成；关联主请求 #${primaryId}，未继续切换`,raw)}
        if(primaryId>0 && !primaryFinished && !completed){await this.store.finish(primaryId,input,undefined,Date.now()-activeStart,raw.length,
          refused?'主模型明确拒绝，备用未能调用；未重复请求':`${cause}；未自动重试`,raw)}
      }catch(_){console.error('资料判断记录未能保存')}
      if (this.cancelled) { throw new Error('资料判断已停止') }
      if(primaryId===0){const existing=await this.store.cached(input,settings);if(existing!==undefined){return existing}}
      if (protocolFailure || (settings.failureMode !== 'stop' && !refused)) { return this.local(input,`${cause}；已使用本地结构化资料继续`) }
      if (settings.failureMode === 'stop') { throw new Error(`${cause}；已按设置暂停，未自动重试；可在资料助手中改为本地继续`) }
      return this.local(input,'资料助手不可用或已达上限，使用本地结构化资料')
    }
  }
  private async request(input:ContextSelectionInput,settings:ContextAssistantSettings,profile:AiConnectionProfile,
    injected?:ContextSelectionProvider):Promise<AiCompletionResult>{
    if(this.cancelled){throw new Error('资料判断已停止')}
    let timer:number|undefined=undefined
    this.provider=injected ?? new CloudContextSelectionProvider({apiKey:profile.apiKey,baseUrl:profile.baseUrl,model:profile.model,connectionOptions:profile.options,audit:this.audit},settings)
    try{
      const deadline=new Promise<AiCompletionResult>((_resolve,reject)=>{
        if(settings.timeoutSeconds>0){timer=setTimeout(()=>{this.provider?.cancel();reject(new Error('资料判断超时'))},settings.timeoutSeconds*1000)}
      })
      const stopped=new Promise<AiCompletionResult>((_resolve,reject)=>{this.cancelWait=()=>reject(new Error('资料判断已停止'))})
      const result=await Promise.race([this.provider.select(input,settings),deadline,stopped])
      if(this.cancelled){throw new Error('资料判断已停止')}
      if(contextSelectionRefused(result)){
        const diagnostic=new AiFailureDiagnostic();diagnostic.kind='refusal'
        throw new AiRequestFailure('资料模型明确拒绝',diagnostic)
      }
      return result
    } finally { if(timer!==undefined){clearTimeout(timer)};this.provider = undefined;this.cancelWait=undefined }
  }
  private local(input: ContextSelectionInput, reason: string): ContextSelection {
    const selection = parseContextSelection(JSON.stringify({version:'context-selection-v1',objectIds:[],query:'',reason:reason}),input,'stop')
    selection.local = true; return selection
  }
}
