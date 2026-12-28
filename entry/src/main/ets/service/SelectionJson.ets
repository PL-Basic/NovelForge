/**
 * Providers commonly wrap a valid selection in a reasoning block, Markdown
 * fence, or one short explanatory sentence. Keep only one balanced JSON
 * object. Repair punctuation only outside strings; never invent missing facts.
 */
export function selectionJsonText(raw: string): string {
  let text=raw.replace(/^\uFEFF/,'').trim()
  if(text.startsWith('<think>')){
    const end=text.indexOf('</think>')
    if(end<0){throw new Error('资料选择没有返回思考区以外的结果')}
    text=text.substring(end+8).trim()
  }
  const fenced=/^```(?:json)?\s*([\s\S]*?)\s*```$/i.exec(text)
  if(fenced!==null){text=fenced[1].trim()}
  text=selectionPunctuation(text)
  try{JSON.parse(text);return text}catch(_){ }
  const candidates:string[]=[]
  for(let start=0;start<text.length;start++){
    if(text[start]!=='{'){continue}
    let depth=0;let quoted=false;let escaped=false
    for(let index=start;index<text.length;index++){
      const ch=text[index]
      if(quoted){if(escaped){escaped=false}else if(ch==='\\'){escaped=true}else if(ch==='"'){quoted=false};continue}
      if(ch==='"'){quoted=true;continue}
      if(ch==='{'){depth++}else if(ch==='}'){
        depth--
        if(depth===0){
          const candidate=text.substring(start,index+1)
          try{JSON.parse(candidate);candidates.push(candidate);start=index}catch(_){ }
          break
        }
      }
    }
  }
  if(candidates.length>1){throw new Error('资料选择返回了多份结果')}
  if(candidates.length===1){return candidates[0]}
  return text
}

/** Mechanical JSON punctuation repair, preserving quoted values verbatim. */
function selectionPunctuation(text:string):string {
  let result='';let quoted=false;let escaped=false
  for(let i=0;i<text.length;i++){
    const ch=text[i]
    if(quoted){result+=ch;if(escaped){escaped=false}else if(ch==='\\'){escaped=true}else if(ch==='"'){quoted=false};continue}
    if(ch==='"'){quoted=true;result+=ch;continue}
    const next=ch==='：'?':':ch==='，'?',':ch==='｛'?'{':ch==='｝'?'}':ch==='［'?'[':ch==='］'?']':ch
    if(next===','){
      let j=i+1;while(j<text.length && /\s/.test(text[j])){j++}
      if([']','}','］','｝'].indexOf(text[j])>=0){continue}
    }
    result+=next
  }
  return result
}

export interface SelectionFields {
  version?:string
  task?:string
  passageIds?:Array<number|string>
  objectIds?:Array<number|string>
  query?:string
  reason?:string
  data?:SelectionFields
  result?:SelectionFields
  selection?:SelectionFields
}

/** Accept only explicit ID lists, including common wrappers. Prose numbers are never IDs. */
export function selectionFields(raw:string,kind:'passageIds'|'objectIds'):SelectionFields {
  const text=selectionJsonText(raw)
  const parsed=JSON.parse(text) as SelectionFields
  if(Array.isArray(parsed)){
    return kind==='passageIds'?{passageIds:parsed as Array<number|string>}:{objectIds:parsed as Array<number|string>}
  }
  let value=parsed
  for(let depth=0;depth<4;depth++){
    if(value===null || typeof value!=='object'){break}
    if(Array.isArray(kind==='passageIds'?value.passageIds:value.objectIds)){return value}
    const wrappers=[value.data,value.result,value.selection].filter((item)=>item!==undefined && item!==null)
    if(wrappers.length!==1){break}
    value=wrappers[0] as SelectionFields
  }
  throw new Error('未找到明确的资料编号列表')
}

export function selectionExistingIds(ids:Array<number|string>,available:number[]):number[] {
  const valid:number[]=[]
  for(const raw of ids){
    const id=typeof raw==='string' && /^\d+$/.test(raw.trim())?Number(raw.trim()):raw
    if(typeof id==='number' && Number.isSafeInteger(id) && available.indexOf(id)>=0 && valid.indexOf(id)<0){valid.push(id)}
  }
  return valid
}
