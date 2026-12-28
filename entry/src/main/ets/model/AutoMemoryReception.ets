import { AutoMemoryPlan, AutoMemoryTurn, AutoMemoryChange, AutoMemoryMessage, AutoMemoryEntity, AutoMemoryIssue, parseAutoMemory } from './AutomaticNarrativeMemory'
import { analysisIsLabeled } from './LabeledAnalysis'
import { autoMemoryTextResponse, AutoMemoryTextChange } from './AutoMemoryTextResponse'

/** Normalize only JSON separators outside strings; evidence and property values remain byte-for-byte text. */
function jsonSeparators(text:string):string {
  const chars:string[]=[];let quoted=false;let escaped=false
  for(let i=0;i<text.length;i++){
    const ch=text[i]
    if(quoted){
      chars.push(ch)
      if(escaped){escaped=false}else if(ch==='\\'){escaped=true}else if(ch==='"'){quoted=false}
    }else{
      if(ch==='"'){quoted=true}
      chars.push(ch==='，'?',':ch==='：'?':':ch)
    }
  }
  return chars.join('')
}

// Aliases describe protocol keys only. Never translate values, evidence, or enum values.
const ENVELOPE_FIELDS:string[][]=[['version','版本'],['turns','回合']]
const TURN_FIELDS:string[][]=[
  ['messageId','消息ID','消息Id','消息id','消息编号'],['mode','模式'],
  ['timeQuote','时间原句','时间引用'],['anchorPassageId','原作锚点','原作锚点ID'],
  ['changes','变更','变化','属性变化'],['time','时间','时间节点']
]
const CHANGE_FIELDS:string[][]=[
  ['subjectId','对象ID','主体ID','对象编号','主体编号'],['attribute','属性'],
  ['value','值','当前值'],['quote','出处','原句','引用'],['mode','模式','状态模式'],
  ['knowerId','知情人ID','知情人编号'],['readOriginal','阅读原作'],['basis','依据'],
  ['relatedIds','关联对象','关联对象ID'],['effectiveNodeId','生效节点ID','生效时间节点'],
  ['relatedLabels','关联名称','关联词'],
  ['targetId','目标ID','目标对象ID'],['facet','维度'],['start','起始位置'],['end','结束位置']
]
const TIME_FIELDS:string[][]=[['nodeId','节点ID','节点编号'],['relation','关系'],['label','标签','名称']]

function protocolFields(source:Object,fields:string[][]):Record<string,Object>{
  const value=source as Record<string,Object>
  const result:Record<string,Object>={}
  const seen=new Map<string,string>()
  for(const key of Object.keys(value)){
    const aliases=fields.find((names:string[])=>names.includes(key))
    const name=aliases===undefined?key:aliases[0]
    if(seen.has(name)&&JSON.stringify(result[name])!==JSON.stringify(value[key])){
      throw new Error(`整理协议字段冲突：${seen.get(name)}、${key}，原始返回已保留供核对`)
    }
    result[name]=value[key];seen.set(name,key)
  }
  return result
}

function protocolObject(value:Object):boolean{
  return value!==null&&typeof value==='object'&&!Array.isArray(value)
}

/** Work only on parsed protocol objects, never on arbitrary strings or unknown nested data. */
function normalizedEnvelope(text:string):AutoMemoryPlan{
  const input=JSON.parse(text) as Object
  if(!protocolObject(input)){throw new Error('自动记忆提取协议或消息覆盖不完整')}
  const root=protocolFields(input,ENVELOPE_FIELDS)
  const turns=root['turns']
  if(Array.isArray(turns)){
    const normalizedTurns:Object[]=[]
    for(const item of turns as Object[]){
      if(!protocolObject(item)){normalizedTurns.push(item);continue}
      const turn=protocolFields(item,TURN_FIELDS)
      const time=turn['time']
      if(time!==undefined&&protocolObject(time)){turn['time']=protocolFields(time,TIME_FIELDS)}
      const changes=turn['changes']
      if(Array.isArray(changes)){
        turn['changes']=(changes as Object[]).map((change:Object)=>protocolObject(change)?protocolFields(change,CHANGE_FIELDS):change)
      }
      normalizedTurns.push(turn)
    }
    root['turns']=normalizedTurns
  }
  return JSON.parse(JSON.stringify(root)) as AutoMemoryPlan
}

/** Parse the final response, never a JSON example inside a closed or unfinished reasoning block. */
function structuredJsonText(raw:string):string {
  let text=raw.trim().replace(/^\uFEFF/,'')
  if(text.startsWith('<think>')){
    const end=text.indexOf('</think>')
    if(end<0){throw new Error('整理模型仅返回未结束的思考区，没有可确认的结构化结果')}
    text=text.substring(end+8).trim()
  }
  const normalized=jsonSeparators(text)
  try { JSON.parse(normalized); return normalized } catch (_) { }
  // Find an envelope, not arbitrary nested objects or braces from explanatory prose.
  const headers=/\{\s*"(?:version|turns|版本|回合)"\s*:/g
  let found='';let match=headers.exec(normalized)
  while(match!==null){
    const start=match.index;let depth=0;let quoted=false;let escaped=false
    for(let index=start;index<normalized.length;index++){
      const ch=normalized[index]
      if(quoted){
        if(escaped){escaped=false}else if(ch==='\\'){escaped=true}else if(ch==='"'){quoted=false}
        continue
      }
      if(ch==='"'){quoted=true;continue}
      if(ch==='{'){depth++}else if(ch==='}'){
        depth--
        if(depth===0){
          const candidate=normalized.substring(start,index+1)
          let valid=false
          try{
            const value=JSON.parse(candidate) as Record<string,Object>
            valid=[value['version'],value['版本']].some((version:Object)=>['auto-memory-v1','auto-memory-v2'].includes(version as string))&&
              (Array.isArray(value['turns'])||Array.isArray(value['回合']))
          }catch(_){ }
          if(valid){
            if(found){throw new Error('整理返回包含多个完整结果，需核对采用哪一份')}
            found=candidate;headers.lastIndex=index+1
          }
          break
        }
      }
    }
    match=headers.exec(normalized)
  }
  return found||normalized
}

/** Only deterministic spelling/shape conversion; facts and quoted text stay unchanged. */
function normalizeChange(source: AutoMemoryChange): AutoMemoryChange {
  const change = JSON.parse(JSON.stringify(source)) as AutoMemoryChange
  if(typeof change.attribute!=='string'){return change}
  change.attribute=change.attribute.trim()
  if(change.knowerId===undefined){change.knowerId=0}
  if(change.readOriginal===undefined){change.readOriginal=false}
  if(change.basis===undefined){change.basis='explicit'}
  if(change.attribute==='生死'){change.attribute='状态/生死'}
  const parts=change.attribute.split('/')
  const root=parts[0]
  if(root==='关系'){
    if(change.relatedIds!==undefined&&!Array.isArray(change.relatedIds)){throw new Error('关联对象列表格式无效')}
    const targets=Array.from(new Set<number>((change.relatedIds??[]).filter((id:number)=>id!==change.subjectId)))
    const named=parts.length>1&&/^\d+$/.test(parts[1])?Number(parts[1]):undefined
    const target=change.targetId??named??(targets.length===1?targets[0]:undefined)
    if(named!==undefined&&change.targetId!==undefined&&named!==change.targetId){throw new Error('关系对象字段互相冲突')}
    let facet=change.facet??parts.slice(2).join('/')
    // These are labels for explicit relationship words, not new relationship facts.
    if(!facet&&typeof change.value==='string'){
      const kin=/亲姐弟|亲兄妹|兄弟|姐妹|姐弟|兄妹|父子|父女|母子|母女|亲属/.test(change.value)
      const partner=/恋人|伴侣|夫妻|夫妇|配偶/.test(change.value)
      if(kin&&!partner){facet='亲属'}
      else if(partner&&!kin){facet='伴侣'}
    }
    if(target!==undefined){change.targetId=target;change.relatedIds=Array.from(new Set<number>([...(change.relatedIds??[]),target]))}
    if(target!==undefined&&facet){change.facet=facet;change.attribute=`关系/${target}/${facet}`}
    else if(parts.length===1){throw new Error('关系缺少可确定的对象或维度')}
  }
  if(root==='知情'&&parts.length===1&&typeof change.value==='string'){
    const topic=change.facet??change.value.replace(/^(?:并不|尚不|仍不|不|尚未|还未|未|已经|已|这才)?(?:知道|知晓|得知|听说|了解)/,'').trim()
    if(!topic){throw new Error('知情缺少可确定的事项')}
    change.facet=topic
    const linked=Array.from(new Set<number>(change.relatedIds??[])).sort((a:number,b:number)=>a-b)
    change.attribute=`知情/${linked.length?linked.join(',')+'/':''}${topic}`
  }
  if(['经历','事件'].includes(root)&&(parts.length===1||parts[1]==='事件名')){
    change.facet=change.facet??change.value;change.attribute=`${root}/${change.facet}`
  }
  if(root==='持有物'&&parts.length===1&&typeof change.value==='string'){
    const labels=(change.relatedLabels??[]).filter((label)=>change.value.includes(label))
    change.facet=change.facet??(labels.length===1?labels[0]:change.value);change.attribute=`持有物/${change.facet}`
  }
  return change
}

/** Formatting only; locate the unique original span and retain its exact text. */
function evidenceQuote(value:string,text:string):string {
  if(typeof value!=='string'||text.includes(value)){return value}
  const fold=(s:string):string=>s.replace(/[“”]/g,'"').replace(/[‘’]/g,"'")
  const needle=fold(value);const haystack=fold(text);const at=haystack.indexOf(needle)
  if(needle&&at>=0&&at===haystack.lastIndexOf(needle)){return text.substring(at,at+value.length)}
  // Models commonly join paragraphs in quotations. Map a unique whitespace-
  // normalized match back to the original UTF-16 span; never save the rewrite.
  const compact=needle.replace(/\s/g,'')
  if(compact){
    const chars:string[]=[];const offsets:number[]=[]
    for(let i=0;i<haystack.length;i++){
      if(!/\s/.test(haystack[i])){chars.push(haystack[i]);offsets.push(i)}
    }
    const normalized=chars.join('');const start=normalized.indexOf(compact)
    if(start>=0&&start===normalized.lastIndexOf(compact)){
      return text.substring(offsets[start],offsets[start+compact.length-1]+1)
    }
  }
  // Recover an abbreviated quotation only when every fragment uniquely occurs
  // in the same message, in order. Save the entire original span, including omissions.
  const parts=needle.split(/……|…|\.{3,}/).map((s:string)=>s.trim())
  if(parts.length<2||parts.some((s:string)=>!s)){return value}
  let first=-1;let end=0
  for(const part of parts){const position=haystack.indexOf(part)
    if(position<end||position<0||position!==haystack.lastIndexOf(part)){return value}
    if(first<0){first=position};end=position+part.length
  }
  return text.substring(first,end)
}

/** Receive per item; unresolved entries are archived, never silently accepted as current facts. */
export function readAutoMemoryEnvelope(raw:string,messages:AutoMemoryMessage[]=[],entities:AutoMemoryEntity[]=[]):AutoMemoryPlan{
  if(analysisIsLabeled(raw)){return autoMemoryTextResponse(raw,messages,entities)}
  const text=structuredJsonText(raw)
  const input=normalizedEnvelope(text)
  if(input===null||!['auto-memory-v1','auto-memory-v2'].includes(input.version)||!Array.isArray(input.turns)){
    throw new Error('自动记忆提取协议或消息覆盖不完整')
  }
  return input
}

/** Receive per item; unresolved entries are archived, never silently accepted as current facts. */
export function receiveAutoMemory(raw:string,messages:AutoMemoryMessage[],entities:AutoMemoryEntity[],passageIds:number[],timeNodeIds:number[]=[]):AutoMemoryPlan{
  const input=readAutoMemoryEnvelope(raw,messages,entities)
  const result=new AutoMemoryPlan();result.issues=[]
  for(const message of messages){
    const matching=input.turns.filter((turn:AutoMemoryTurn)=>turn!==null&&turn.messageId===message.id)
    const issue=(ordinal:number,value:string,reason:string):void=>{const item=new AutoMemoryIssue();item.messageId=message.id;item.ordinal=ordinal;item.raw=value;item.reason=reason;result.issues!.push(item)}
    const source=matching[0]
    const turn=new AutoMemoryTurn();turn.messageId=message.id
    if(matching.length!==1||!Array.isArray(source?.changes)){
      issue(-1,JSON.stringify(matching),'消息条目缺失、重复或结构不完整');result.turns.push(turn);continue
    }
    turn.mode=source.mode;turn.timeQuote=evidenceQuote(source.timeQuote??'',message.text);turn.anchorPassageId=source.anchorPassageId??0;turn.time=source.time
    if(turn.time!==undefined&&turn.time!==null&&turn.timeQuote===turn.time.label&&!message.text.includes(turn.timeQuote)){turn.timeQuote=''}
    const shell=new AutoMemoryPlan();shell.turns=[turn]
    try{parseAutoMemory(JSON.stringify(shell),[message],entities,passageIds,timeNodeIds)}catch(_){
      issue(-1,JSON.stringify(source),'时间、消息类型或原作锚点需核对');const pending=new AutoMemoryTurn();pending.messageId=message.id;result.turns.push(pending);continue
    }
    const groups=new Map<string,AutoMemoryChange[]>();const originals=new Map<string,string[]>();const positions=new Map<string,number[]>()
    for(let ordinal=0;ordinal<source.changes.length;ordinal++){
      const original=source.changes[ordinal]
      try{
        if(original===null||typeof original!=='object'){throw new Error('属性条目结构不完整')}
        const change=normalizeChange(original)
        change.quote=evidenceQuote(change.quote,message.text)
        if(turn.mode==='uncertain'&&change.mode==='current'){change.mode='uncertain'}
        const itemTurn=new AutoMemoryTurn();itemTurn.messageId=message.id;itemTurn.mode=turn.mode;itemTurn.timeQuote=turn.timeQuote;itemTurn.anchorPassageId=turn.anchorPassageId;itemTurn.time=turn.time;itemTurn.changes=[change]
        const itemPlan=new AutoMemoryPlan();itemPlan.turns=[itemTurn]
        const validated=parseAutoMemory(JSON.stringify(itemPlan),[message],entities,passageIds,timeNodeIds).turns[0].changes[0]
        const key=JSON.stringify([validated.subjectId,validated.attribute,validated.knowerId,validated.mode,validated.effectiveNodeId??0])
        const items=groups.get(key)??[];items.push(validated);groups.set(key,items)
        const raws=originals.get(key)??[];raws.push(JSON.stringify(original));originals.set(key,raws)
        const indices=positions.get(key)??[];indices.push(ordinal);positions.set(key,indices)
      }catch(error){issue(ordinal,JSON.stringify(original),(original as AutoMemoryTextChange)?.formatIssue??(error instanceof Error?error.message:'条目格式需核对'))}
    }
    groups.forEach((items:AutoMemoryChange[],key:string)=>{
      if(items.some((item:AutoMemoryChange)=>item.value!==items[0].value||item.basis!==items[0].basis)){
        // Descriptive details of the same quoted observation may complement one another. Preserve all values
        // under the same property, with the original containing quotation. Scalar states and unrelated spans
        // still require a resolved time/value rather than silently selecting one result.
        const scalar=['姓名','别名','修为','状态','身体状态','关系','知情','能力','持有物','原作阅读'].includes(items[0].attribute.split('/')[0])
        const containing=items.find((candidate)=>items.every((item)=>candidate.quote.includes(item.quote)))
        const complementary=containing!==undefined&&items.some((item)=>item.quote!==containing.quote)&&containing.quote.includes(containing.value)
        if(!scalar&&containing!==undefined&&complementary&&items.every((item)=>item.basis===items[0].basis&&!item.readOriginal)){
          const merged=JSON.parse(JSON.stringify(containing)) as AutoMemoryChange
          merged.value=Array.from(new Set<string>(items.map((item)=>item.value))).join('\n')
          merged.relatedIds=Array.from(new Set<number>(items.flatMap((item)=>item.relatedIds??[])))
          merged.relatedLabels=Array.from(new Set<string>(items.flatMap((item)=>item.relatedLabels??[])))
          turn.changes.push(merged);return
        }
        const raws=originals.get(key)!;const indices=positions.get(key)!
        for(let i=0;i<items.length;i++){issue(indices[i],raws[i],'同一属性时点存在多个值，已保留待核对')}
      }else{turn.changes.push(items[0])}
    })
    result.turns.push(turn)
  }
  return result
}
