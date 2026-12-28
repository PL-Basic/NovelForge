import { AiCallContext,AiDataReference } from '../model/AiCallRecord'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { RagPassage } from './RagStore'
import { OrdinaryContextPacket } from '../model/NovelProgress'
import { NarrativeContextPacket } from '../model/NarrativeScene'
import { worldbookHistory } from './WorldbookRequest'
export function callContext(token:NarrativeBranchToken,source:string='',references:AiDataReference[]=[]):AiCallContext{
  const context=new AiCallContext();context.conversationId=token.conversationId;context.storyId=token.storyId
  context.branchId=token.branchId;context.branchVersion=token.version;context.storyTime=token.storyTime
  context.inputMessageId=token.headMessageId;context.sourceId=source;context.references=references;return context
}
export function passageReferences(passages:RagPassage[]):AiDataReference[]{
  return passages.map((p)=>{const ref=new AiDataReference(p.sourceKind==='novel'?'原作原文':'游玩消息',String(p.messageId||p.id),p.sourceKey)
    ref.start=p.startOffset;ref.end=p.endOffset;return ref})
}
export function ordinaryCallContext(packet:OrdinaryContextPacket):AiCallContext{
  const references:AiDataReference[]=[...packet.references]
  const history=worldbookHistory(packet)
  for(const version of packet.historyVersions.filter((v)=>history.some((m)=>m.id===v.messageId))){const ref=new AiDataReference('会话历史',String(version.messageId));ref.revision=version.revision;references.push(ref)}
  for(const state of packet.automatic?.states??[]){const ref=new AiDataReference('游玩属性出处',String(state.messageId));ref.revision=state.revision;references.push(ref)}
  return callContext(packet.token,packet.progress?.sourceId??'',references)
}
export function narrativeCallContext(packet:NarrativeContextPacket):AiCallContext{
  const references:AiDataReference[]=[...packet.references]
  for(const id of packet.factIds){references.push(new AiDataReference('事实',String(id)))}
  for(const id of packet.beliefIds){references.push(new AiDataReference('知情',String(id)))}
  for(const id of packet.messageIds){references.push(new AiDataReference('会话历史',String(id)))}
  return callContext(packet.token,'',references)
}
