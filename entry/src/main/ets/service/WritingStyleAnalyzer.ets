import { AiClient,AiConfig,AiCompletionTransport,ChatCompletionMessage } from './AiClient'
import { AiConnectionDocument } from './AiConnectionProfiles'
import { AiConnectionOptions } from './AiConnectionOptions'
import { WritingStyleStudy,WritingStylePart,WRITING_STYLE_STUDY_PROMPT,WRITING_STYLE_SYNTHESIS_PROMPT,validateWritingStyleStudy } from '../model/WritingStyleStudy'
import { writingStyleOverviewRanges,WRITING_STYLE_OVERVIEW_NOTE } from '../model/WritingStyleOverview'
import { WritingStyleStore } from './WritingStyleStore'
import { AiCallAudit,AiDataReference } from '../model/AiCallRecord'
interface WritingStyleOverviewExcerpt {start:number;end:number;text:string}

export function writingStyleAnalysisConfig(study:WritingStyleStudy,doc:AiConnectionDocument,audit?:AiCallAudit):AiConfig{
  validateWritingStyleStudy(study)
  const profile=doc.profiles.find((p)=>p.id===study.profileId)
  if(!profile||!profile.apiKey||!profile.baseUrl||!profile.model){throw new Error('请选择可用的分析模型；在“我的 AI”中保存账号后即可选择')}
  const options=new AiConnectionOptions();options.stream=profile.options.stream
  return {apiKey:profile.apiKey,baseUrl:profile.baseUrl,model:profile.model,connectionOptions:options,requestScope:'writing-style-analysis',
    purpose:'claim-extraction',systemPrompt:WRITING_STYLE_STUDY_PROMPT,maxTokens:study.outputTokens,readTimeoutMs:0,temperature:0.3,
    thinking:/^https:\/\/api\.deepseek\.com(?:\/|$)/i.test(profile.baseUrl)?false:undefined,audit:audit}
}
export class WritingStyleAnalyzer {
  private client:AiClient|undefined
  private stopped:boolean=false
  private stopWait:(()=>void)|undefined
  lastResponse:string=''
  cancel():void{this.stopped=true;this.client?.cancel();this.stopWait?.()}
  private check():void{if(this.stopped){throw new Error('已停止分析，已完成的进度保留')}}
  async run(store:WritingStyleStore,id:string,config:AiConfig,onProgress?:(state:WritingStyleStudy,requests:number)=>void,transport?:AiCompletionTransport):Promise<WritingStyleStudy>{
    let state=await store.study(id);validateWritingStyleStudy(state)
    if(!state.sourceId){throw new Error('请先导入或粘贴参考文章')}
    const cap=state.maxRequests
    const safe:AiConfig={apiKey:config.apiKey,baseUrl:config.baseUrl,model:config.model,connectionOptions:config.connectionOptions,
      requestScope:'writing-style-analysis',purpose:'claim-extraction',systemPrompt:WRITING_STYLE_STUDY_PROMPT,
      maxTokens:state.outputTokens,readTimeoutMs:0,temperature:0.3,thinking:config.thinking,audit:config.audit}
    if(state.mode==='overview'){safe.systemPrompt+='\n'+WRITING_STYLE_OVERVIEW_NOTE}
    this.client=new AiClient(safe,undefined,transport)
    let requests=0
    try{
      while((state.pendingAnalysis.length>0||state.mode==='overview'||state.progress<state.totalCharacters)&&requests<cap){
        this.check();const parts:WritingStylePart[]=[]
        if(state.pendingAnalysis){
          const mergeConfig:AiConfig={apiKey:safe.apiKey,baseUrl:safe.baseUrl,model:safe.model,connectionOptions:safe.connectionOptions,
            requestScope:'writing-style-analysis',purpose:'claim-extraction',systemPrompt:WRITING_STYLE_SYNTHESIS_PROMPT,maxTokens:state.outputTokens,
            readTimeoutMs:0,temperature:0.3,thinking:safe.thinking,audit:safe.audit}
          this.client=new AiClient(mergeConfig,undefined,transport)
          const refs=state.pendingAnalysisRanges.map((range)=>{const ref=new AiDataReference('文风分析归纳',state.sourceName,state.sourceId);ref.start=range.start;ref.end=range.end;return ref})
          requests++;onProgress?.(state,requests);this.check()
          const cancelled=new Promise<never>((_resolve,reject)=>{this.stopWait=()=>reject(new Error('已停止分析，已完成的进度保留'))})
          const response=await Promise.race([this.client.complete([new ChatCompletionMessage('user',JSON.stringify({existing:state.report,newAnalysis:state.pendingAnalysis}))],refs),cancelled])
          this.stopWait=undefined;this.lastResponse=response.content;this.check()
          const complete=response.complete&&!response.partial&&response.finishReason!=='length'&&response.content.trim().length>0
          state=await store.synthesisResult(id,state,response.content,complete,complete?'':'归纳返回未完成，旧方案和独立分析均保留；可继续归纳或手动编辑，不会重发原文')
          onProgress?.(state,requests);if(!complete){break};this.client=new AiClient(safe,undefined,transport);continue
        }
        if(state.mode==='overview'){
          const ranges=writingStyleOverviewRanges(state.totalCharacters,state.overviewCharacters,state.overviewPass,state.overviewRanges)
          for(const range of ranges){this.check();parts.push(await store.studyRange(id,state,range))}
          if(!parts.length){break}
        }else{parts.push(await store.studyPart(id,state))}
        this.check();const part=parts[0]
        if(parts.every((p)=>!p.text.trim())){
          state=state.mode==='overview'?await store.overviewResult(id,state,parts,state.report,true,'取样位置只有排版空白，可增加取样量后补充分析'):await store.studyResult(id,state,part,state.report,'',true)
          onProgress?.(state,requests);if(state.mode==='overview'){break};continue
        }
        const refs=parts.map((p)=>{const ref=new AiDataReference('文风参考原文',state.sourceName,state.sourceId);ref.start=p.start;ref.end=p.end;return ref})
        requests++;onProgress?.(state,requests);this.check()
        const cancelled=new Promise<never>((_resolve,reject)=>{this.stopWait=()=>reject(new Error('已停止分析，已完成的进度保留'))})
        const material=state.mode==='overview'?JSON.stringify({source:state.sourceName,method:'全书分布取样，不是逐字通读',round:state.overviewPass+1,
          totalCharacters:state.totalCharacters,excerpts:parts.map((p):WritingStyleOverviewExcerpt=>({start:p.start,end:p.end,text:p.text}))}):
          JSON.stringify({source:state.sourceName,coveredBefore:state.progress,totalCharacters:state.totalCharacters,sample:part.text})
        const response=await Promise.race([this.client.complete([new ChatCompletionMessage('user',material)],refs),cancelled])
        this.stopWait=undefined;this.lastResponse=response.content
        this.check()
        const complete=response.complete&&!response.partial&&response.finishReason!=='length'&&response.content.trim().length>0
        const warning=complete?'':response.finishReason==='length'?`本次输出达到设置的 ${state.outputTokens} Token，分析未完整结束；返回已保留，进度未前移，可编辑采用或调整预算继续`:
          response.partial?'本次连接仅收到部分分析，返回已保留，进度未前移；不把它当成完整方案':'本次分析没有完整正文，返回与进度保留，可检查服务返回后继续'
        state=state.mode==='overview'?await store.overviewResult(id,state,parts,response.content,complete,warning):
          await store.studyResult(id,state,part,response.content,response.content,complete,warning)
        onProgress?.(state,requests)
        if(!complete){break}
      }
      return state
    }finally{this.stopWait=undefined;this.client=undefined}
  }
}
