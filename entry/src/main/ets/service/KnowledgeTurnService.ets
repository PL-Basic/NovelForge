import { AiConfig,AiCompletionTransport } from './AiClient'
import { AiConnectionDocument } from './AiConnectionProfiles'
import { ConversationStore } from './ConversationStore'
import { KnowledgeLoopSettings } from '../model/KnowledgeLoopSettings'
import { KnowledgeQueryLoop,KnowledgeLoopResult,knowledgeModelConfig } from './KnowledgeQueryLoop'
import { OrdinaryContextPacket } from '../model/NovelProgress'
import { NarrativeContextPacket } from '../model/NarrativeScene'
import { WorldbookTurn,WorldbookInput,worldbookWriterPrompt } from '../model/WorldbookTurn'
import { WorldbookTurnProvider } from './WorldbookDirector'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { KnowledgeAccessChanged } from '../model/KnowledgeQuery'
import { worldbookHistory } from './WorldbookRequest'
import { worldbookControlledNames } from '../model/WorldbookAgency'
import { callContext,narrativeCallContext } from './AiCallContext'
import { RagPassage,formatRagPassages } from './RagStore'
import { AiCallRecord } from '../model/AiCallRecord'
import { passageReferences } from './AiCallContext'
import { knowledgeHistoryReferences } from './KnowledgeContextCompaction'
import { util } from '@kit.ArkTS'
class KnowledgeSourceAnchor {
  id:number;start:number;end:number
  constructor(passage:RagPassage){this.id=passage.id;this.start=passage.startOffset;this.end=passage.endOffset}
}

/** Failure fallback uses the existing locally retrieved candidates without buying another selector call. */
export class LocalKnowledgeFallback implements WorldbookTurnProvider {
  async plan(input:WorldbookInput,_token:NarrativeBranchToken,_revision:number):Promise<WorldbookTurn>{
    const plan=new WorldbookTurn();plan.task='auto';plan.passageIds=input.passages.map((p)=>p.id);return plan
  }
  cancel():void{}
}
export class KnowledgeTurnService {
  private readonly store:ConversationStore
  private readonly writer:AiConfig
  private readonly connections:AiConnectionDocument
  private readonly transport:AiCompletionTransport|undefined
  private readonly loop:KnowledgeQueryLoop=new KnowledgeQueryLoop()
  private stopped:boolean=false
  warning:string=''
  lastResult:KnowledgeLoopResult|undefined
  constructor(store:ConversationStore,writer:AiConfig,connections:AiConnectionDocument,transport?:AiCompletionTransport){this.store=store;this.writer=writer;this.connections=connections;this.transport=transport}
  cancel():void{this.stopped=true;this.loop.cancel()}
  private check():void{if(this.stopped){throw new Error('知识查询已取消')}}
  async ordinary(conversationId:string,text:string,settings:KnowledgeLoopSettings,fallback:()=>Promise<OrdinaryContextPacket>):Promise<OrdinaryContextPacket>{
    if(!settings.enabled){return await fallback()}
    const progress=await this.store.getNovelProgress(),packet=await progress.capture(conversationId,text)
    this.check()
    const reader=await(await this.store.getKnowledge()).open(packet.token,settings.pageSize,true,null,packet.previousWorldSourceAnchor?.startOffset??packet.progress?.start??0)
    const audit=(await this.store.getAiCalls()).bind(callContext(packet.token,packet.progress?.sourceId??''))
    const localFallback=async():Promise<OrdinaryContextPacket>=>{
      this.check();let local:OrdinaryContextPacket
      try{local=await fallback()}catch(error){this.check();await reader.assertCurrent();throw error as Error}
      this.check();await reader.assertCurrent();this.check();return local
    }
    let result:KnowledgeLoopResult
    try{
      const seed=JSON.stringify({current:text,inputId:packet.inputMessageId,setup:packet.setup,cast:packet.castContext,currentState:packet.automatic?.current??'',
        recent:knowledgeHistoryReferences(worldbookHistory(packet),packet.inputMessageId,text),source:packet.progress,previousSource:packet.previousWorldSourceAnchor===undefined?undefined:
          new KnowledgeSourceAnchor(packet.previousWorldSourceAnchor)})
      result=await this.loop.run(reader,seed,knowledgeModelConfig(settings,this.writer,this.connections,audit),settings,audit,this.transport)
      this.lastResult=result;this.warning=result.warning
    }catch(error){
      this.check();if(error instanceof KnowledgeAccessChanged){throw error}
      this.warning='按需查询连接未能启用，改用本地资料；未自动切换付费模型'
      const row=new AiCallRecord();row.id=util.generateRandomUUID();row.scope='knowledge-query';row.model='本地知识库';row.status='fallback';row.startedAt=Date.now();row.diagnostic=this.warning
      try{await audit.record(row)}catch(_){}
      return await localFallback()
    }
    this.check();if(result.fallback){return await localFallback()}
    const supplement:RagPassage[]=[]
    let backgroundRecords=''
    if(!result.completed||!result.completeSourceResults.some((source)=>source.tool!=='writing'&&source.items.length>0)){
      const local=await localFallback()
      for(const passage of local.selectedPassages??[]){
        const ref=passageReferences([passage])[0]
        if(!result.completeSourceResults.some((source)=>source.items.some((item)=>item.reference.kind===ref.kind&&item.reference.id===ref.id&&
          item.sourceKey===passage.sourceKey&&item.reference.start<=ref.start&&item.reference.end>=ref.end))){supplement.push(passage)}
      }
      backgroundRecords=local.backgroundRecords
      const row=new AiCallRecord();row.id=util.generateRandomUUID();row.scope='knowledge-query';row.model='本地知识库';row.status='fallback';row.startedAt=Date.now()
      row.context.references=passageReferences(supplement);row.diagnostic='按需查询未完成，已用本地检索补足当前资料；未追加模型请求'
      try{await audit.record(row)}catch(_){this.warning+='；本地补充的调用记录未能保存'}
      this.warning+='；已补充本地检索资料'
    }
    packet.worldTurn=new WorldbookTurn();packet.worldTurn.task=result.task
    packet.references=[...result.references,...passageReferences(supplement)]
    packet.backgroundRecords=backgroundRecords
    const evidence=[packet.setup?`本会话世界卡（背景规则持续适用，开场不重演）：\n${packet.setup}`:'',packet.castContext,
      packet.automatic?.current??'',packet.timeline?.context??'',result.context,
      formatRagPassages(supplement,worldbookHistory(packet).map((m)=>m.id)),backgroundRecords].filter((s)=>s.length>0).join('\n')
    packet.context=worldbookWriterPrompt(packet.worldTurn,evidence,worldbookControlledNames(packet.setup,packet.personaType === 'god' ? '' : packet.personaName))
    const passages:RagPassage[]=[]
    for(const source of result.completeSourceResults){for(const item of source.items){
      if(item.reference.kind!=='原作原文'||passages.some((p)=>p.id===Number(item.reference.id))){continue}
      const p=new RagPassage();p.id=Number(item.reference.id);p.storyId=packet.token.storyId;p.sourceKey=item.sourceKey
      p.startOffset=item.reference.start;p.endOffset=item.reference.end;p.text=item.value;passages.push(p)
    }}
    for(const passage of supplement){if(!passages.some((p)=>p.id===passage.id)){passages.push(passage)}}
    packet.worldTurn.passageIds=passages.map((p)=>p.id)
    await progress.record(packet,JSON.stringify(passages));this.check();return packet
  }
  async narrative(packet:NarrativeContextPacket,settings:KnowledgeLoopSettings):Promise<NarrativeContextPacket>{
    if(!settings.enabled){return packet}
    const reader=await(await this.store.getKnowledge()).open(packet.token,settings.pageSize,packet.actorId===null,packet.actorId)
    const audit=(await this.store.getAiCalls()).bind(narrativeCallContext(packet))
    try{
      const seed=JSON.stringify({current:packet.inputEvidence?.text??'',authorizedScene:packet.context})
      const result=await this.loop.run(reader,seed,knowledgeModelConfig(settings,this.writer,this.connections,audit),settings,audit,this.transport)
      this.lastResult=result;this.warning=result.warning;this.check()
      if(!result.fallback){packet.context+=`\n${result.context}`;packet.references=result.references}
    }catch(error){this.check();if(error instanceof KnowledgeAccessChanged){throw error};this.warning='按需查询不可用，已沿用当前场景的授权资料'}
    return packet
  }
}
