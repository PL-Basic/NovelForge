export class KnowledgeLoopSettings {
  enabled:boolean=false
  profileId:string=''
  maxRequests:number=3
  maxQueries:number=8
  outputTokens:number=1024
  inputTokens:number=24000
  pageSize:number=8
  transferCharacters:number=6000
}
export function validateKnowledgeLoopSettings(value:KnowledgeLoopSettings):KnowledgeLoopSettings{
  if(value===null||typeof value.enabled!=='boolean'||typeof value.profileId!=='string'){
    throw new Error('知识查询设置格式无效，请重新保存开关和模型连接')
  }
  for(const count of [value.maxRequests,value.maxQueries,value.outputTokens,value.pageSize,value.transferCharacters]){
    if(!Number.isSafeInteger(count)||count<1){throw new Error('请求次数、查询次数、输出 Token、每页条数和传输字符数须为正整数')}
  }
  if(!Number.isSafeInteger(value.inputTokens)||value.inputTokens<0){throw new Error('累计输入预算须为非负整数；0为不限')}
  const copy=new KnowledgeLoopSettings();copy.enabled=value.enabled;copy.profileId=value.profileId
  copy.maxRequests=value.maxRequests;copy.maxQueries=value.maxQueries;copy.outputTokens=value.outputTokens;copy.inputTokens=value.inputTokens
  copy.pageSize=value.pageSize;copy.transferCharacters=value.transferCharacters;return copy
}
/** Conservative local estimate, not provider billing or an exact tokenizer. */
export function knowledgeTokenEstimate(text:string):number{
  let bytes=0
  for(const character of text){const cp=character.codePointAt(0)??0;bytes+=cp<=0x7f?1:cp<=0x7ff?2:cp<=0xffff?3:4}
  return bytes+64
}
