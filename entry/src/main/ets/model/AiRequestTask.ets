/** 用途由调用方指定；它只标识本地任务，不是服务端会话编号。 */
export type AiRequestScope = 'conversation-reply' | 'gameplay-memory-extraction' | 'canon-extraction' |
  'canon-repair' | 'context-selection' | 'worldbook-selection' | 'narrative-claim-review' |
  'knowledge-query' | 'writing-style-analysis' | 'request-compaction' | 'auxiliary-analysis' | 'unspecified'

/** 兼容旧 purpose；任一字段表明是分析任务，都不加载正文展示配置。 */
export function analysisAiTask(purpose?:string,scope?:AiRequestScope):boolean {
  return purpose==='claim-extraction' || (scope!==undefined && scope!=='conversation-reply' && scope!=='unspecified')
}

export function aiRequestScopeLabel(scope:AiRequestScope):string {
  if(scope==='conversation-reply'){return '正文回复'}
  if(scope==='gameplay-memory-extraction'){return '游玩线整理'}
  if(scope==='canon-extraction'){return '原作整理'}
  if(scope==='canon-repair'){return '原作待补修复'}
  if(scope==='context-selection'||scope==='worldbook-selection'){return '资料选择'}
  if(scope==='narrative-claim-review'){return '叙事核对'}
  if(scope==='knowledge-query'){return '知识查询'}
  if(scope==='writing-style-analysis'){return '文风分析'}
  if(scope==='request-compaction'){return '单轮输入压缩'}
  return scope==='auxiliary-analysis'?'独立分析':'未标记用途'
}
