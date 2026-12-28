import { AiDataReference,AiCallContext } from './AiCallRecord'
export type KnowledgeTool='play'|'background'|'original'|'message'|'events'|'writing'
export class KnowledgeQuery {
  tool:KnowledgeTool='play'
  query:string=''
  id:number=0
  sourceOffset:number=-1
  offset:number=0
  limit:number=8
}
export class KnowledgeItem {
  sourceKey:string=''
  reference:AiDataReference=new AiDataReference()
  origin:'background'|'play'|'writing'='play'
  label:string=''
  value:string=''
  quote:string=''
  objectId:number=0
  targetId:number=0
  nodeId:number=0
  temporalMode:string='reference'
  current:boolean=false
  basis:string='explicit'
  knowerId:number=0
}
export class KnowledgeQueryResult {
  tool:KnowledgeTool='play'
  context:AiCallContext=new AiCallContext()
  items:KnowledgeItem[]=[]
  nextOffset:number|null=null
  note:string='原作只作背景；本分支事实优先。回忆、计划和未来引用不改变当前进度或角色知情。'
}
export class KnowledgeAccessChanged extends Error {constructor(){super('会话、背景或时点已变化，请基于当前游玩线重新准备资料')}}
export function validateKnowledgeQuery(request:KnowledgeQuery,pageSize:number):void{
  const allowed=['tool','query','id','sourceOffset','offset','limit']
  if(request===null||Object.keys(request).some((key)=>!allowed.includes(key))||
    !['play','background','original','message','events','writing'].includes(request.tool)||typeof request.query!=='string'||
    !Number.isSafeInteger(request.id)||request.id<0||!Number.isSafeInteger(request.offset)||request.offset<0||
    !Number.isSafeInteger(request.sourceOffset)||request.sourceOffset< -1||
    !Number.isSafeInteger(request.limit)||request.limit<1||request.limit>pageSize){
    throw new Error(`查询字段为 tool、query、id、sourceOffset、offset、limit；tool 选 play/background/original/message/events/writing，id/offset 为非负整数，sourceOffset=-1表示默认原文位置，或填非负原文字符位置；limit 为1～${pageSize}。会话、来源、分支和时点由软件绑定，不能通过参数修改。`)
  }
}
