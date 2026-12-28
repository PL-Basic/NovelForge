import { AiClient, AiConfig, ChatCompletionMessage, AiCompletionTransport, AiRequestObserver } from './AiClient'
import { AiDataReference } from '../model/AiCallRecord'
import { copyAiOptions } from './AiConnectionOptions'
import { CanonInput, CanonSavedResponse, CanonStatus, CanonJob, CanonJobOptions, CanonJobPhase, CanonFactError, CanonRepairResult, CanonRepairIssue, validateCanonJobOptions, CANON_EXTRACTION_PROMPT } from '../model/CanonKnowledge'
import { CanonResponseError } from '../model/CanonResponse'
import { canonRequestText,canonReuseInstruction } from '../model/CanonRequest'
import { canonAiRecoveryText,CANON_REPAIR_PROMPT } from '../model/CanonAiRecovery'
import { mergeCanonRepair } from '../model/CanonRepairPatch'
import { AiRequestFailure } from '../model/AiRequestFailure'
import { CanonKnowledgeStore } from './CanonKnowledgeStore'
import { CanonRecoveryOptions,validateCanonRecoveryOptions } from '../model/CanonRecoveryOptions'

export interface CanonProvider { extract(input:CanonInput):Promise<string>; cancel():void }
export interface CanonRecoveryProvider { repair(saved:CanonSavedResponse):Promise<string>; cancel():void }
export interface CanonAutomaticRecovery { options:CanonRecoveryOptions;provider:CanonRecoveryProvider;model:string }
class CanonRecoveryFailure extends Error {}
/** Only schema/content problems can be quarantined. Disk, source and connection failures still pause safely. */
export function canonContentFailure(error:Error):boolean {
  return error instanceof CanonResponseError||error instanceof CanonFactError||error instanceof SyntaxError||[
    '原作整理结果不完整；未更新整理进度','原作对象缺少可核对的身份或出处','既有原作身份不能被改名或改类',
    '原作事件缺少有效时点、身份或出处','既有事件不能被替换','原作事件前后关系引用无效','原作事件前后关系形成循环',
    '原作属性或关系缺少有效引用和出处','属性有效终点与起点相同','原作属性的结束事件缺少先后依据'
  ].includes(error.message)
}
/** Persist fixed diagnostics only: upstream bodies and URLs may contain credentials. */
export function canonOrganizerFailure(error:Error,phase:CanonJobPhase):string {
  if(error instanceof CanonRecoveryFailure){return error.message}
  if(error instanceof CanonFactError||error instanceof CanonResponseError){return error.message}
  if(error instanceof AiRequestFailure){
    const d=error.diagnostic
    if(d.kind==='http'){return `服务返回 HTTP ${d.httpStatus===null?'未知':d.httpStatus}；未自动重试`}
    if(d.kind==='network'){return `请求连接中断${d.networkCode===null?'':'（错误码 '+d.networkCode+'）'}；未自动重试`}
    if(d.kind==='cancelled'){return '请求已取消'}
    if(d.kind==='invalid_json'){return '服务响应格式无法解析；未自动重试'}
    if(d.kind==='empty_content'){return '服务没有返回可用正文；未自动重试'}
    if(d.kind==='refusal'){return '整理模型未接受本次请求；未自动重试'}
    if(d.kind==='configuration'){return '整理连接配置无效，请检查当前连接'}
  }
  const known=[
    '整理连接已不存在，请在整理参数中选择已保存的模型连接',
    '待补恢复连接已不存在，请在恢复设置中选择已保存的模型',
    '恢复输出预算请输入1～1000000 Token','恢复等待秒数请输入0～2147483；0为不限时',
    '每段补正次数请输入1～1000000','恢复总请求上限请输入0～1000000；0为仅按每段次数限制',
    '恢复设置请填写整数，等待时间和总请求上限可填0',
    '原作整理结果不完整；未更新整理进度','原作对象缺少可核对的身份或出处','既有原作身份不能被改名或改类',
    '原作事件缺少有效时点、身份或出处','既有事件不能被替换','原作事件前后关系引用无效','原作事件前后关系形成循环',
    '原作属性或关系缺少有效引用和出处','属性有效终点与起点相同','原作属性的结束事件缺少先后依据',
    '小说来源已变化，未保存过期资料','本段已处理或整理进度已变化，请刷新','本段原文已变化','原文存在缺口，请先恢复导入',
    '原文长度与来源记录不一致','原作整理任务已变化，请刷新','请先完成小说原文导入','小说来源不存在',
    '请选择整理范围','片段数、请求上限和输出预算请输入1～1000000','单次原文长度请输入256～48000',
    '等待秒数请输入0～2147483；0为不限时','整理参数请填写整数，等待时间可填0','本次片段数请输入1～1000000',
    '请填写有效的整理输出预算和等待时间','原作整理已在运行','原作整理已在运行，请等待当前任务完成',
    '待重发的归档已变化，请重新查看','归档原文范围已变化，请刷新','没有可继续的整理任务',
    '续跑需使用上次整理模型；切换模型请按新计划开始','待核对的主体或归档已变化，请重新查看'
  ]
  if(known.includes(error.message)){return error.message}
  if(error instanceof SyntaxError&&phase==='commit'){return '模型返回的整理 JSON 不完整或无法解析'}
  return phase==='request'?'模型请求未完成；未自动重试':phase==='archive'?'模型已返回，但本段结果归档失败':
    phase==='commit'?'本段返回未能写入原作档案':phase==='progress'?'本段已保存，但页面进度更新失败':'准备下一段原文时失败'
}
export class CloudCanonProvider implements CanonProvider,CanonRecoveryProvider {
  private readonly client:AiClient
  private readonly repairClient:AiClient
  constructor(base:AiConfig,maxTokens:number=16384,timeoutSeconds:number=0,transport?:AiCompletionTransport,observer?:AiRequestObserver){
    if(!Number.isSafeInteger(maxTokens)||maxTokens<1||maxTokens>1000000||!Number.isSafeInteger(timeoutSeconds)||timeoutSeconds<0||timeoutSeconds>2147483){
      throw new Error('请填写有效的整理输出预算和等待时间')}
    const options=copyAiOptions(base.connectionOptions);options.maxTokens=String(maxTokens);options.readTimeoutMs=String(timeoutSeconds*1000);options.responseFormat='auto'
    const official=/^https:\/\/api\.deepseek\.com(\/|$)/i.test(base.baseUrl.trim())
    const config:AiConfig={apiKey:base.apiKey,baseUrl:base.baseUrl,model:base.model,connectionOptions:options,
      systemPrompt:CANON_EXTRACTION_PROMPT,audit:base.audit,maxTokens:maxTokens,purpose:'claim-extraction',requestScope:'canon-extraction',readTimeoutMs:timeoutSeconds*1000,
      thinking:official?false:undefined,jsonOutput:false}
    this.client=new AiClient(config,observer,transport)
    const repairConfig:AiConfig={apiKey:config.apiKey,baseUrl:config.baseUrl,model:config.model,connectionOptions:copyAiOptions(options),
      systemPrompt:CANON_REPAIR_PROMPT,audit:base.audit,maxTokens:maxTokens,purpose:'claim-extraction',requestScope:'canon-repair',readTimeoutMs:timeoutSeconds*1000,thinking:config.thinking,jsonOutput:false}
    this.repairClient=new AiClient(repairConfig,observer,transport)
  }
  cancel():void{this.client.cancel();this.repairClient.cancel()}
  async extract(input:CanonInput):Promise<string>{
    return await this.request(canonRequestText(input),this.client,input,canonReuseInstruction(input))
  }
  async repair(saved:CanonSavedResponse):Promise<string>{return await this.request(canonAiRecoveryText(saved),this.repairClient,saved.input)}
  private async request(text:string,client:AiClient,input:CanonInput,control:string=''):Promise<string>{
    const ref=new AiDataReference('原作区间',input.sourceId,input.sourceId);ref.start=input.start;ref.end=input.end
    const messages:ChatCompletionMessage[]=[];if(control){messages.push(new ChatCompletionMessage('system',control))}
    messages.push(new ChatCompletionMessage('user',text))
    const result=await client.complete(messages,[ref])
    // Keep incomplete output for diagnosis without accepting it as a completed source interval.
    if(result.finishReason==='length'||result.partial||!result.complete){return JSON.stringify({version:'canon-incomplete',raw:result.content})}
    return result.content
  }
}

/** Sequential, resumable source processing. Merely opening a page never makes a paid request. */
export class CanonOrganizer {
  private static readonly activeSources:Set<string>=new Set()
  private static readonly activeOrganizers:Map<string,CanonOrganizer>=new Map()
  static active(store:CanonKnowledgeStore,story:string,source:string):CanonOrganizer|undefined {
    return CanonOrganizer.activeOrganizers.get(store.scopeKey(story,source))
  }
  isRunning():boolean{return this.running}
  private stopped:boolean=false;private running:boolean=false;private provider:CanonProvider|CanonRecoveryProvider|undefined
  aiRepairResult:CanonRepairResult|undefined=undefined
  private pausing:boolean=false
  private pauseReason:'manual'|'page_left'='manual'
  reusedBatches:number=0;requestedBatches:number=0
  stop():void{this.stopped=true;this.provider?.cancel()}
  pause(reason:'manual'|'page_left'='manual'):void{this.pausing=true;this.pauseReason=reason}
  async lastJob(store:CanonKnowledgeStore,story:string,source:string):Promise<CanonJob|undefined>{
    const job=await store.job(story,source)
    if(job?.state==='running'&&!CanonOrganizer.activeSources.has(store.scopeKey(story,source))){job.state='interrupted';job.stopReason='interrupted';await store.saveJob(job)}
    return job
  }
  /** One local pass, including failures. No provider and no replacement of the original task's remaining allowance. */
  async repairPending(store:CanonKnowledgeStore,story:string,source:string,attemptId:number=0,
    progress?:(status:CanonStatus,result:CanonRepairResult)=>Promise<void>):Promise<CanonRepairResult>{
    const key=store.scopeKey(story,source)
    if(this.running||CanonOrganizer.activeSources.has(key)){throw new Error('原作整理已在运行，请等待当前任务完成')}
    this.running=true;this.stopped=false;this.pausing=false;this.reusedBatches=0;this.requestedBatches=0;this.aiRepairResult=undefined
    CanonOrganizer.activeSources.add(key);CanonOrganizer.activeOrganizers.set(key,this)
    const result=new CanonRepairResult();let cursor=-1
    try{
      while(!this.stopped&&!this.pausing){
        const queue=attemptId>0?[]:await store.pendingAfter(story,source,cursor)
        if(attemptId===0&&queue.length===0){break}
        const ids=attemptId>0?[attemptId]:queue.map((item)=>item.attemptId)
        for(const id of ids){
          if(this.stopped||this.pausing){break}
          const item=queue.find((pending)=>pending.attemptId===id)
          if(item!==undefined){cursor=item.start}
          result.checked++;this.reusedBatches++
          const saved=await store.archived(story,source,true,id)
          if(saved===undefined){
            const issue=new CanonRepairIssue();issue.attemptId=id;issue.start=item?.start??0;issue.end=item?.end??0
            issue.reason='原回复归档缺失；点击可打开本段原文，手动补入或选择重新请求；其余片段继续检查'
            result.issues.push(issue);await store.notePendingFailure(story,source,id,issue.reason)
            result.remaining=(await store.status(story,source)).pending
            if(progress!==undefined){await progress(await store.status(story,source),result)}
            continue
          }
          cursor=saved.input.start
          try{await store.commit(saved.input,saved.raw,saved.model);result.recovered++}
          catch(error){
            if(!canonContentFailure(error as Error)){throw error as Error}
            await store.defer(saved.input,saved.id,canonOrganizerFailure(error as Error,'commit'),error as Error)
            const issue=new CanonRepairIssue();issue.attemptId=saved.id;issue.start=saved.input.start;issue.end=saved.input.end
            issue.reason=canonOrganizerFailure(error as Error,'commit');result.issues.push(issue)
          }
          const status=await store.status(story,source);result.remaining=status.pending
          if(progress!==undefined){await progress(status,result)}
        }
        if(attemptId>0){break}
      }
      result.cancelled=this.stopped||this.pausing;result.remaining=(await store.status(story,source)).pending;return result
    }finally{this.running=false;CanonOrganizer.activeSources.delete(key);CanonOrganizer.activeOrganizers.delete(key)}
  }
  /** Each failed reply supplies fresh diagnostics to the next bounded correction. */
  private async repairSaved(store:CanonKnowledgeStore,saved:CanonSavedResponse,provider:CanonRecoveryProvider,model:string,
    result:CanonRepairResult,maxRequests:number,maxAttempts:number,progress?:(status:CanonStatus,result:CanonRepairResult)=>Promise<void>,job?:CanonJob):Promise<boolean>{
    for(let attempt=job?.recoveryAttempt??0;attempt<maxAttempts&&!this.stopped&&!this.pausing;attempt++){
      if(maxRequests>0&&result.requested>=maxRequests){result.limited=true;return false}
      const reviewed=await store.archived(saved.input.storyId,saved.input.sourceId,true,saved.id)
      if(reviewed===undefined||reviewed.id!==saved.id){throw new Error('待重发的归档已变化，请重新查看')}
      saved=reviewed;result.start=saved.input.start;result.end=saved.input.end;result.phase='request';result.requested++
      if(progress!==undefined){await progress(await store.status(saved.input.storyId,saved.input.sourceId),result)}
      if(this.stopped||this.pausing){result.requested--;return false}
      if(job!==undefined){job.recoveryAttempt=attempt+1;job.recoveryRequested=result.requested;job.phase='request';job.phaseStartedAt=Date.now();await store.saveJob(job)}
      let raw='';this.provider=provider
      try{raw=await provider.repair(saved)}
      catch(error){
        if(!this.stopped){result.failure=canonOrganizerFailure(error as Error,'request');await store.notePendingFailure(saved.input.storyId,saved.input.sourceId,saved.id,result.failure)}
        return false
      }
      result.phase='archive'
      let resolved=saved.raw;let patchNotes:string[]=[]
      try{const patch=mergeCanonRepair(saved,raw);resolved=patch.raw;patchNotes=patch.notes}
      catch(error){patchNotes=[error instanceof Error?error.message:'局部补正未能合并，原资料与模型返回均已保留']}
      const revised=await store.recordAttempt(saved.input,model,raw,saved.id,JSON.stringify({kind:job===undefined?'ai-recovery':'auto-recovery',runId:job?.id??'',attempt:attempt+1,patchNotes:patchNotes}),resolved)
      // A completed paid response is archived and committed even when cancellation arrives simultaneously.
      result.phase='commit'
      try{await store.commit(saved.input,resolved,model);result.recovered++;result.aiRecovered++;return true}
      catch(error){
        if(!canonContentFailure(error as Error)){throw error as Error}
        await store.defer(saved.input,revised,canonOrganizerFailure(error as Error,'commit'),error as Error)
        const next=await store.archived(saved.input.storyId,saved.input.sourceId,true,revised)
        if(next===undefined){throw new Error('待重发的归档已变化，请重新查看')};saved=next
      }
    }
    const issue=new CanonRepairIssue();issue.attemptId=saved.id;issue.start=saved.input.start;issue.end=saved.input.end
    issue.reason=saved.issue;result.issues.push(issue);return false
  }
  /** Local first, bounded paid corrections per range, with an independent total allowance (0 = per-range only). */
  async repairPendingWithAi(store:CanonKnowledgeStore,story:string,source:string,provider:CanonRecoveryProvider,model:string,maxRequests:number=1,attemptId:number=0,
    progress?:(status:CanonStatus,result:CanonRepairResult)=>Promise<void>,maxAttempts:number=1):Promise<CanonRepairResult>{
    const budget=new CanonRecoveryOptions();budget.attempts=maxAttempts;budget.maxRequests=maxRequests;validateCanonRecoveryOptions(budget)
    const key=store.scopeKey(story,source)
    if(this.running||CanonOrganizer.activeSources.has(key)){throw new Error('原作整理已在运行，请等待当前任务完成')}
    const result=new CanonRepairResult();let cursor=-1;let failed=false
    this.running=true;this.stopped=false;this.pausing=false;this.provider=provider;this.requestedBatches=0;this.reusedBatches=0;this.aiRepairResult=result
    CanonOrganizer.activeSources.add(key);CanonOrganizer.activeOrganizers.set(key,this)
    try{
      while(!this.stopped&&!this.pausing&&!failed){
        const queue=attemptId>0?[]:await store.pendingAfter(story,source,cursor)
        if(attemptId===0&&queue.length===0){break}
        for(const id of attemptId>0?[attemptId]:queue.map((item)=>item.attemptId)){
          if(this.stopped||this.pausing||failed){break}
          const item=queue.find((pending)=>pending.attemptId===id)
          if(item!==undefined){cursor=item.start}
          let saved=await store.archived(story,source,true,id)
          if(attemptId>0&&saved!==undefined&&saved.id!==id){throw new Error('待重发的归档已变化，请重新查看')}
          if(saved===undefined){saved=await store.openMissingPending(story,source,id)}
          result.checked++;result.phase='local';result.start=saved?.input.start??item?.start??0;result.end=saved?.input.end??item?.end??0
          if(saved===undefined){
            const issue=new CanonRepairIssue();issue.attemptId=id;issue.start=result.start;issue.end=result.end
            issue.reason='本段原文归档无法读取，请刷新后核对来源；未发起 AI 请求'
            result.issues.push(issue);await store.notePendingFailure(story,source,id,issue.reason)
          }else{
            cursor=saved.input.start
            let localComplete=false
            try{await store.commit(saved.input,saved.raw,saved.model);localComplete=true;result.recovered++;result.localRecovered++;this.reusedBatches++}
            catch(error){
              if(!canonContentFailure(error as Error)){throw error as Error}
              await store.defer(saved.input,saved.id,canonOrganizerFailure(error as Error,'commit'),error as Error)
            }
            if(!localComplete){
              if(this.stopped||this.pausing){break}
              if(maxRequests>0&&result.requested>=maxRequests){result.limited=true;failed=true;break}
              await this.repairSaved(store,saved,provider,model,result,maxRequests,maxAttempts,progress)
              this.requestedBatches=result.requested
              if(result.failure){failed=true}
            }
          }
          const status=await store.status(story,source);result.remaining=status.pending
          if(progress!==undefined){await progress(status,result)}
        }
        if(attemptId>0){break}
      }
      result.cancelled=this.stopped||this.pausing;result.remaining=(await store.status(story,source)).pending;return result
    }catch(error){
      result.failure=canonOrganizerFailure(error as Error,result.phase==='local'?'commit':result.phase==='done'?'progress':result.phase)
      throw error as Error
    }finally{result.phase='done';this.running=false;this.provider=undefined;CanonOrganizer.activeSources.delete(key);CanonOrganizer.activeOrganizers.delete(key)}
  }
  private async repairRunRange(store:CanonKnowledgeStore,job:CanonJob,recovery:CanonAutomaticRecovery,
    progress?:(value:CanonStatus)=>Promise<void>,replayLocal:boolean=true):Promise<void>{
    const settings=job.recoveryOptions!
    const result=new CanonRepairResult();result.requested=job.recoveryRequested??0;result.start=job.activeStart;result.end=job.activeEnd
    this.aiRepairResult=result
    const saved=await store.archived(job.storyId,job.sourceId,true,job.activeRecoveryId)
    let complete=false
    if(saved!==undefined){
      // Replaying a reply after process interruption is free and precedes any further paid request.
      if(replayLocal){
        try{await store.commit(saved.input,saved.raw,saved.model);complete=true}
        catch(error){if(!canonContentFailure(error as Error)){throw error as Error};await store.defer(saved.input,saved.id,canonOrganizerFailure(error as Error,'commit'),error as Error)}
      }
      if(!complete){complete=await this.repairSaved(store,saved,recovery.provider,recovery.model,result,settings.maxRequests,settings.attempts,
        progress===undefined?undefined:async(status:CanonStatus):Promise<void>=>{await progress(status)},job)}
    }else{
      complete=await store.completedRange(job.storyId,job.sourceId,job.activeStart,job.activeEnd)
      if(!complete){throw new Error('待重发的归档已变化，请重新查看')}
    }
    job.recoveryRequested=result.requested
    if(complete){job.committed++;job.recoveryRecovered=(job.recoveryRecovered??0)+1}else{job.deferred++}
    job.end=Math.max(job.end,job.activeEnd);job.activeRecoveryId=0;job.recoveryAttempt=0;job.activeStart=0;job.activeEnd=0
    job.phase='progress';await store.saveJob(job);result.remaining=(await store.status(job.storyId,job.sourceId)).pending;result.phase='done'
    if(progress!==undefined){await progress(await store.status(job.storyId,job.sourceId))}
    this.aiRepairResult=undefined
    if(result.failure){throw new CanonRecoveryFailure('自动补正暂停：'+result.failure+'；已保存返回和待补进度')}
  }
  async run(store:CanonKnowledgeStore,story:string,source:string,provider:CanonProvider|undefined,model:string,batches:number=1,characters:number=10000,
    progress?:(value:CanonStatus)=>Promise<void>,settings?:CanonJobOptions,replaceAttemptId:number=0,localAttemptId:number=0,resumePrevious:boolean=false,
    recovery?:CanonAutomaticRecovery):Promise<CanonStatus>{
    if(this.running){throw new Error('原作整理已在运行')}
    if(!Number.isSafeInteger(batches)||batches<1||batches>1000000){throw new Error('本次片段数请输入1～1000000')}
    if(!Number.isSafeInteger(characters)||characters<256||characters>48000){throw new Error('单次原文长度请输入256～48000')}
    let options=settings??new CanonJobOptions()
    if(settings===undefined){options.batches=batches;options.characters=characters;options.maxRequests=batches}
    validateCanonJobOptions(options)
    if(recovery!==undefined){validateCanonRecoveryOptions(recovery.options)}
    const key=store.scopeKey(story,source)
    if(CanonOrganizer.activeSources.has(key)){throw new Error('原作整理已在运行，请等待当前任务完成')}
    CanonOrganizer.activeSources.add(key);CanonOrganizer.activeOrganizers.set(key,this);this.running=true;this.stopped=false;this.pausing=false;this.provider=provider;this.reusedBatches=0;this.requestedBatches=0;this.aiRepairResult=undefined
    let job:CanonJob|undefined;let replacement=replaceAttemptId
    try{
      job=resumePrevious?await store.resumeJob(story,source,model):await store.beginJob(story,source,model,options)
      if(resumePrevious){options=job.options;this.requestedBatches=job.requested;this.reusedBatches=job.reused}
      if((!resumePrevious||job.recoveryOptions===undefined)&&recovery!==undefined){job.recoveryOptions=JSON.parse(JSON.stringify(recovery.options)) as CanonRecoveryOptions;job.recoveryModel=recovery.model;await store.saveJob(job)}
      if(job.recoveryOptions?.automatic&&recovery===undefined){throw new CanonRecoveryFailure('自动补正连接未就绪，请在恢复设置中选择已保存的模型后继续')}
      if(job.recoveryOptions?.automatic&&recovery!==undefined&&(job.recoveryModel!==recovery.model||job.recoveryOptions.connectionId!==recovery.options.connectionId)){
        throw new CanonRecoveryFailure('续跑需使用上次恢复连接；请恢复该连接，或按新计划开始')
      }
      if((job.activeRecoveryId??0)>0&&recovery!==undefined){await this.repairRunRange(store,job,recovery,progress)}
      while(!this.stopped&&!this.pausing&&(options.mode==='remaining'||job.committed+job.deferred<options.batches)){
        job.phase='preparing';job.phaseStartedAt=Date.now();job.responseSaved=false;await store.saveJob(job)
        const saved=await store.archived(story,source,provider===undefined||replacement>0,replacement||localAttemptId)
        if(localAttemptId>0&&saved?.id!==localAttemptId){throw new Error('待重发的归档已变化，请重新查看')}
        localAttemptId=0
        // An explicit replacement applies once, only to the exact archive the user reviewed.
        if(replacement>0&&saved?.id!==replacement){throw new Error('待重发的归档已变化，请重新查看')}
        const replacing=replacement>0;replacement=0
        const input=saved?.input??await store.next(story,source,options.characters);if(input===undefined||this.stopped||this.pausing){break}
        job.prepareMs=Date.now()-job.phaseStartedAt
        if((saved===undefined||replacing)&&(provider===undefined||this.requestedBatches>=options.maxRequests)){break}
        job.activeStart=input.start;job.activeEnd=input.end
        let raw='';let usedModel=model;let attemptId=saved?.id??0
        if(saved!==undefined&&!replacing){raw=saved.raw;usedModel=saved.model;this.reusedBatches++;job.reused=this.reusedBatches;job.requestMs=0;job.archiveMs=0;job.responseSaved=true}
        else{
          this.requestedBatches++;job.requested=this.requestedBatches;job.phase='request';job.phaseStartedAt=Date.now();await store.saveJob(job)
          // Older archives remain intact even if the replacement request fails.
          job.responseSaved=saved!==undefined
          this.provider=provider
          try{raw=await provider!.extract(input)}finally{job.requestMs=Date.now()-job.phaseStartedAt}
          job.phase='archive';job.phaseStartedAt=Date.now();await store.saveJob(job)
          attemptId=await store.recordAttempt(input,model,raw);job.archiveMs=Date.now()-job.phaseStartedAt;job.responseSaved=true
        }
        if(this.stopped){break}
        job.phase='commit';job.phaseStartedAt=Date.now();await store.saveJob(job)
        try{await store.commit(input,raw,usedModel);job.committed++}
        catch(error){
          if(!canonContentFailure(error as Error)){throw error as Error}
          await store.defer(input,attemptId,canonOrganizerFailure(error as Error,'commit'),error as Error)
          const formatIssue=error instanceof CanonResponseError&&error.field==='text'
          if(!formatIssue&&job.recoveryOptions?.automatic&&recovery!==undefined&&!this.stopped&&!this.pausing){
            job.activeRecoveryId=attemptId;job.recoveryAttempt=0;await store.saveJob(job)
            await this.repairRunRange(store,job,recovery,progress,false)
          }else{job.deferred++}
        }
        job.commitMs=Date.now()-job.phaseStartedAt
        job.end=Math.max(job.end,input.end);job.activeStart=0;job.activeEnd=0;job.phase='progress';job.phaseStartedAt=Date.now();job.responseSaved=false;await store.saveJob(job)
        if(progress!==undefined){await progress(await store.status(story,source))}
        // Manual repair is one exact archived range. A failed local replay must not spin on the same queue item.
        if(replacing||(provider===undefined&&job.deferred>0)){break}
      }
      const status=await store.status(story,source)
      job.state=status.coveredEnd>=status.sourceLength&&status.pending===0?'completed':this.stopped||this.pausing?'paused':'limited'
      job.stopReason=job.state==='completed'?'source_complete':this.stopped?'cancelled':this.pausing?this.pauseReason:
        provider===undefined?'local_only':status.scannedEnd>=status.sourceLength&&status.pending>0?'pending_remaining':
        options.mode==='batches'&&job.committed+job.deferred>=options.batches?'batch_limit':'request_limit'
      job.phase='idle';job.phaseStartedAt=0
      await store.saveJob(job);return status
    }catch(error){
      if(job!==undefined){job.state=this.stopped?'paused':'failed';job.stopReason=this.stopped?'cancelled':'error';job.failure=canonOrganizerFailure(error as Error,job.phase)
        try{await store.saveJob(job)}catch(_){/* Source deletion must not recreate the task or mask the original error. */}}
      throw error as Error
    }finally{this.running=false;this.provider=undefined;CanonOrganizer.activeSources.delete(key);CanonOrganizer.activeOrganizers.delete(key)}
  }
}
