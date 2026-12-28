/** Counts reported by the provider, not a local estimate or a monetary charge. */
export class AiTokenUsage {
  prompt_tokens?:number
  completion_tokens?:number
  total_tokens?:number
  prompt_cache_hit_tokens?:number
  prompt_cache_miss_tokens?:number
}
function count(value?:number):number|undefined{return typeof value==='number'&&Number.isSafeInteger(value)&&value>=0?value:undefined}
export function cleanAiTokenUsage(value?:AiTokenUsage):AiTokenUsage|undefined{
  if(value===null||typeof value!=='object'||Array.isArray(value)){return undefined}
  const out=new AiTokenUsage();out.prompt_tokens=count(value.prompt_tokens);out.completion_tokens=count(value.completion_tokens)
  out.total_tokens=count(value.total_tokens);out.prompt_cache_hit_tokens=count(value.prompt_cache_hit_tokens);out.prompt_cache_miss_tokens=count(value.prompt_cache_miss_tokens)
  return out.prompt_tokens!==undefined||out.completion_tokens!==undefined||out.total_tokens!==undefined||
    out.prompt_cache_hit_tokens!==undefined||out.prompt_cache_miss_tokens!==undefined?out:undefined
}
/** Usage SSE frames are cumulative. Retain supplied fields; never add repeated totals. */
export function mergeAiTokenUsage(previous:AiTokenUsage|undefined,next:AiTokenUsage|undefined):AiTokenUsage|undefined{
  const a=cleanAiTokenUsage(previous),b=cleanAiTokenUsage(next);if(b===undefined){return a}
  const out=new AiTokenUsage();out.prompt_tokens=b.prompt_tokens??a?.prompt_tokens;out.completion_tokens=b.completion_tokens??a?.completion_tokens
  out.total_tokens=b.total_tokens??a?.total_tokens;out.prompt_cache_hit_tokens=b.prompt_cache_hit_tokens??a?.prompt_cache_hit_tokens
  out.prompt_cache_miss_tokens=b.prompt_cache_miss_tokens??a?.prompt_cache_miss_tokens;return out
}
