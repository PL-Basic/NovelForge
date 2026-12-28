import { AiRequestScope } from './AiRequestTask'
import { AiTokenUsage } from './AiTokenUsage'

export class AiDataReference {
  kind:string=''
  id:string=''
  sourceId:string=''
  revision:number=0
  start:number=0
  end:number=0
  constructor(kind:string='',id:string='',sourceId:string=''){this.kind=kind;this.id=id;this.sourceId=sourceId}
}
export class AiCallContext {
  writingStyleId:string=''
  conversationId:string=''
  storyId:string=''
  sourceId:string=''
  branchId:string=''
  branchVersion:number=0
  storyTime:number|null=null
  inputMessageId:number=0
  references:AiDataReference[]=[]
}
export class AiCallRecord {
  usage?:AiTokenUsage
  id:string=''
  scope:AiRequestScope='unspecified'
  model:string=''
  status:'started'|'completed'|'failed'|'cancelled'|'fallback'='started'
  startedAt:number=0
  milliseconds:number=0
  inputCharacters:number=0
  outputCharacters:number=0
  outputBudget:number=0
  finishReason:string=''
  diagnostic:string=''
  context:AiCallContext=new AiCallContext()
}
/** Only metadata crosses this boundary. Never pass prompts, replies, headers or reasoning. */
export interface AiCallAudit {
  readonly replyInspectionConversation?: string
  record(value:AiCallRecord):Promise<void>
}
export function copyAiCallContext(value:AiCallContext):AiCallContext {
  const out=new AiCallContext();out.conversationId=value.conversationId;out.storyId=value.storyId;out.sourceId=value.sourceId
  out.writingStyleId=value.writingStyleId??''
  out.branchId=value.branchId;out.branchVersion=value.branchVersion;out.storyTime=value.storyTime;out.inputMessageId=value.inputMessageId
  out.references=value.references.map((item)=>{
    const ref=new AiDataReference(item.kind,item.id,item.sourceId);ref.revision=item.revision;ref.start=item.start;ref.end=item.end;return ref
  });return out
}
