/** Readable analysis entries. Only field labels are normalized; prose is never rewritten. */
export class AnalysisEntry {
  kind:string=''; hint:string=''; fields:Record<string,string>={};line:number=0
  adjustments:string[]=[]
  annotationKeys:string[]=[]
  problem:AnalysisReadError|undefined=undefined
}
export class AnalysisReadError extends Error {
  line:number
  constructor(message:string,line:number=0){super(line>0?`返回第 ${line} 行：${message}`:message);this.line=line}
}
export function analysisBody(raw:string):string {
  let text=raw.trim().replace(/^\uFEFF/,'')
  if(text.startsWith('<think>')){
    const end=text.indexOf('</think>')
    if(end<0){throw new AnalysisReadError('返回只有未结束的分析，原始内容已保留')}
    text=text.substring(end+8).trim()
  }
  return text
}
export function analysisField(entry:AnalysisEntry,names:string[],fallback:string=''):string {
  let result:string|undefined
  for(const name of names){if(entry.fields[name]!==undefined){
    if(result!==undefined&&result!==entry.fields[name]){throw new AnalysisReadError(`“${names[0]}”的不同写法含有冲突值，请核对已保存返回`,entry.line)}
    result=entry.fields[name]
  }}
  return result??fallback
}
export function analysisList(value:string):string[] {
  if(!value.trim()){return []}
  if(value.trim().startsWith('[')){
    try{const list=JSON.parse(value) as Object[];if(Array.isArray(list)){return list.map((v:Object)=>String(v))}}catch(_){ }
  }
  return value.split(/[,，、;；\n|]/).map((v:string)=>v.trim()).filter((v:string)=>v!=='')
}
/** Citation notation is syntax, not prose. Expand only explicit, bounded paragraph ranges. */
export function analysisEvidence(value:string,available:number[]):Object[] {
  let text=value.trim()
  // Keep explanatory parentheses in the archived response, outside the numeric list.
  const comment=/^([^（(]*)[（(][\s\S]*[）)]\s*$/.exec(text)
  if(comment!==null){text=comment[1].trim()}
  const parts=/^\d+(?:\s+\d+)+$/.test(text)?text.split(/\s+/):analysisList(text),result:Object[]=[]
  for(const part of parts){
    const range=/^(\d+)\s*(?:-|–|—|~|～|至|到)\s*(\d+)$/.exec(part)
    if(range!==null){
      const start=Number(range[1]),end=Number(range[2])
      // Check the supplied directory first; never allocate an arbitrary model-sized array.
      if(!Number.isSafeInteger(start)||!Number.isSafeInteger(end)||start>end||end-start+1>available.length||
        !available.includes(start)||!available.includes(end)) {result.push(part);continue}
      const ids=available.filter((id:number)=>id>=start&&id<=end).sort((a:number,b:number)=>a-b)
      if(ids.length!==end-start+1){result.push(part);continue}
      result.push(...ids)
    }else{result.push(/^\d+$/.test(part)?Number(part):part)}
  }
  return Array.from(new Set<Object>(result))
}
export class AnalysisCitation {
  values:Object[]=[];notes:string[]=[];previous:boolean=false
}
/** Interpret citation metadata separately from the supplied paragraph directory. */
export function analysisCitation(value:string,available:number[]):AnalysisCitation {
  const result=new AnalysisCitation()
  // Comments belong to metadata, never to the numbered source text. Leave an
  // unclosed comment untouched so its digits cannot become fabricated citations.
  const text=value.replace(/[（(]([^（）()]*)[）)]/g,(_all:string,note:string):string=>{
    result.notes.push(note);return ''
  })
  const parts=analysisList(text),numeric:string[]=[]
  for(const part of parts){
    if(/^(?:前文|上文|前段|前一段|previous|本段|全文|上下文|语境|context)[^\d]*$/i.test(part)){
      result.notes.push(part)
    }else{numeric.push(part)}
  }
  result.previous=result.notes.some((note:string)=>/previous|前一段|前段/i.test(note))
  result.values=analysisEvidence(numeric.join('、'),available)
  return result
}
/** Reference names can contain list punctuation. Match complete scoped names before splitting. */
export function analysisReferenceList(value:string,names:string[]):string[] {
  const text=value.trim()
  if(!text){return []}
  if(text.startsWith('[')){
    try{const list=JSON.parse(text) as Object[];if(Array.isArray(list)){return list.map((v:Object)=>String(v).trim())}}catch(_){ }
  }
  const separator=/[,，、;；\n|]/,result:string[]=[]
  const candidates=Array.from(new Set<string>(names.filter((name:string)=>name!==''))).sort((a:string,b:string)=>b.length-a.length)
  let offset=0
  while(offset<text.length){
    while(offset<text.length&&(separator.test(text[offset])||/\s/.test(text[offset]))){offset++}
    if(offset>=text.length){break}
    const matched=candidates.find((name:string)=>{
      if(!text.startsWith(name,offset)){return false}
      let end=offset+name.length;while(end<text.length&&/[ \t\r]/.test(text[end])){end++}
      return end===text.length||separator.test(text[end])
    })
    if(matched!==undefined){result.push(matched);offset+=matched.length;continue}
    let end=offset;while(end<text.length&&!separator.test(text[end])){end++}
    const item=text.substring(offset,end).trim();if(item){result.push(item)};offset=end
  }
  return result
}
export function analysisEnum(value:string,groups:string[][]):string {
  const text=value.trim()
  return groups.find((g:string[])=>g.includes(text.toLowerCase()))?.[0]??text
}
export function analysisBoolean(value:string):boolean {
  const text=value.trim().toLowerCase()
  if(['是','完成','已完成','true','yes','1'].includes(text)){return true}
  if(['否','未完成','false','no','0',''].includes(text)){return false}
  throw new AnalysisReadError('是否字段的含义需核对，原始返回已保留')
}
const KINDS='对象|人物|角色|地点|地名|组织|物品|道具|能力|世界|世界规则|事件|属性|关系|经历|知情|事实|资料|回合|消息|整理'
function analysisKind(value:string):string {
  return value==='角色'?'人物':value==='地名'?'地点':value==='道具'?'物品':value==='世界规则'?'世界':value
}
export function analysisIsLabeled(raw:string):boolean {
  const text=analysisBody(raw)
  const header=new RegExp(`^(?:[ \\t]*)(?:(?:【|\\[)(?:${KINDS})(?:[：:\\s]+[^】\\]]+)?(?:】|\\])|#{1,6}\\s+(?:${KINDS})(?:[：:\\s]+[^\\n]+)?)[ \\t]*$|^[ \\t]*(?:【整理】|\\[整理\\])[ \\t]*(?:完成|complete)[ \\t]*[：:=][^\\n]*$`,'m').exec(text)
  if(header===null){return false}
  // A heading inside a JSON string is data, not a new result format.
  const json=/\{\s*"(?:version|版本|entities|对象|turns|回合|data|result|output)"\s*:/.exec(text)
  return json===null||header.index<json.index
}
/** Entries may use brackets or Markdown headings, either colon, and multiline/fenced values. */
export function labeledAnalysis(raw:string,additionalLabels:string[]=[],groupedRecords:boolean=false,recoverRecords:boolean=false,
  scopedLabels:Record<string,string[]>={}):AnalysisEntry[] {
  const text=analysisBody(raw),entries:AnalysisEntry[]=[]
  const reject=(item:AnalysisEntry,error:AnalysisReadError):void=>{
    if(!recoverRecords){throw error}
    if(item.problem===undefined){item.problem=error}
  }
  let entry:AnalysisEntry|undefined,key='',fence='',outerFence=''
  let fenceLines:string[]=[]
  const literalFields=new Set<string>()
  const kinds=KINDS
  const bracket=new RegExp(`^(?:【|\\[)(${kinds})(?:[：:\\s]+([^】\\]]+))?(?:】|\\])$`)
  const heading=new RegExp(`^#{1,6}\\s+(${kinds})(?:[：:\\s]+(.+))?$`)
  const labels=['编号','ref','ID','id','名称','姓名','name','类型','type','别名','aliases','出处','引用','evidence',
    '标题','title','时间线','timeline','时态','mode','前置事件','after','参与者','参与','participants','地点','location',
    '主体','人物','subject','属性','predicate','内容','值','value','客体','目标','object','事件','event','结束事件','until',
    '分类','kind','依据','basis','知情人','knower','消息','消息ID','messageId','模式','时间原句','timeQuote',
    '原作锚点','anchorPassageId','对象','对象ID','subjectId','关联对象','relatedIds','目标ID','targetId',
    '维度','facet','生效节点','effectiveNodeId','时点','时点ID','nodeId','时点关系','relation','时点名称','label',
    '原句','quote','阅读原作','readOriginal','位置','start','完成','complete','attribute','knowerId',
    '时点标签','标签','时间','时间节点','消息编号','主体ID','关联人物','目标人物','状态模式','当前值','结束位置','end']
  const bodyStart=recoverRecords&&text?raw.indexOf(text):0
  let lineNumber=bodyStart>0?raw.substring(0,bodyStart).split('\n').length-1:0
  for(const line of text.split(/\r?\n/)){
    lineNumber++
    const trimmed=line.trim()
    if(fence){
      if(trimmed===fence){
        fence=''
        if(entry!==undefined){entry.fields[key]+=(entry.fields[key]?'\n':'')+fenceLines.join('\n');literalFields.add(`${entries.length}:${key}`)}
      }else{fenceLines.push(line)}
      continue
    }
    const marker=/^(`{3,}|~{3,})([^`~]*)$/.exec(trimmed)
    if(marker!==null){
      if(outerFence&&trimmed===outerFence){outerFence=''}
      else if(entry!==undefined&&key){fence=marker[1];fenceLines=[]}
      else{outerFence=marker[1]};continue
    }
    // A compact completion footer is metadata, never another line of the
    // preceding citation/value. Fenced content has already been handled above.
    const completion=/^(?:【整理】|\[整理\])[ \t]*(完成|complete)[ \t]*[：:=][ \t]*(.*)$/.exec(trimmed)
    if(completion!==null){
      entry=new AnalysisEntry();entry.kind='整理';entry.line=lineNumber
      key=completion[1];entry.fields[key]=completion[2];entries.push(entry);continue
    }
    const header=bracket.exec(trimmed)??heading.exec(trimmed)
    if(header!==null){
      entry=new AnalysisEntry();entry.kind=analysisKind(header[1]);entry.hint=header[2]?.trim()??'';entry.line=lineNumber;entries.push(entry);key='';continue
    }
    if(entry===undefined){continue}
    const field=/^\s*(?:[-*]\s+)?(?:\*\*)?([^：:=\n]+?)(?:\*\*)?\s*[：:=][ \t]?(.*)$/.exec(line)
    const name=field?.[1].trim().replace(/\*\*$/,'')??''
    // 编号、出处及完成标志后的附加字段不属于这些单行值；正文中的冒号仍保持正文。
    const separateAnnotation=groupedRecords&&key!==''&&(entry.annotationKeys.includes(key)||
      ['出处','引用','evidence','完成','complete','编号','ref','ID','id'].includes(key))
    const knownLabel=labels.includes(name)||additionalLabels.includes(name)||(scopedLabels[entry.kind]?.includes(name)??false)
    if(field!==null&&(knownLabel||separateAnnotation)){
      if(separateAnnotation&&!knownLabel&&!entry.annotationKeys.includes(name)){entry.annotationKeys.push(name)}
      // A completed record followed by its next primary field is a category list.
      // Before evidence, a repeated field remains a genuine conflicting edit.
      const primary=['对象','人物','地点','组织','物品','能力','世界'].includes(entry.kind)?['名称','姓名','name']:
        entry.kind==='事件'?['名称','标题','title']:['主体','subject']
      if(groupedRecords&&primary.includes(name)&&primary.some((v:string)=>entry!.fields[v]!==undefined)&&
        ['出处','引用','evidence'].some((v:string)=>entry!.fields[v]?.trim())){
        const next=new AnalysisEntry();next.kind=entry.kind;next.line=lineNumber;entries.push(next);entry=next;key=''
      }
      if(entry.fields[name]!==undefined&&entry.fields[name]!==field[2]){
        // Conflicting certainty metadata must not upgrade inference into fact or
        // prevent receiving every other record. The original two lines stay archived.
        const bases=[['explicit','明确','明示'],['inferred','推断','inference'],['belief','观点','猜测']]
        const before=bases.findIndex((v:string[])=>v.includes(entry!.fields[name].trim().toLowerCase()))
        const after=bases.findIndex((v:string[])=>v.includes(field[2].trim().toLowerCase()))
        if(groupedRecords&&['依据','basis'].includes(name)&&before>=0&&after>=0){
          key=name;entry.fields[key]=bases[Math.max(before,after)][0]
          entry.adjustments.push('同条资料的重复依据按较低确定性保存，原始写法保留在归档中');continue
        }
        reject(entry,new AnalysisReadError(`“${name}”有两个不同值，请保留需要的值或拆成不同条目`,lineNumber))
        continue
      }
      key=name;entry.fields[key]=field[2]
    }else if(key){if(trimmed||!literalFields.has(`${entries.length}:${key}`)){entry.fields[key]+='\n'+line}}
    else if(trimmed){reject(entry,new AnalysisReadError('资料条目缺少字段名称，可在此行补上“名称：”等字段',lineNumber))}
  }
  if(fence&&entry!==undefined){reject(entry,new AnalysisReadError('多行内容的代码围栏尚未结束，可补齐围栏',lineNumber))}
  for(let index=0;index<entries.length;index++){
    const item=entries[index]
    for(const name of Object.keys(item.fields)){if(!literalFields.has(`${index+1}:${name}`)){item.fields[name]=item.fields[name].replace(/\n+$/,'')}}
  }
  return entries
}
