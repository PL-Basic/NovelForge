import { AnalysisReadError,analysisIsLabeled,analysisReferenceList } from './LabeledAnalysis'
import { canonTextResponse, CanonTextReferences,CanonTextEntity,canonNamedEntities } from './CanonTextResponse'
import { canonDistinctAlias } from './CanonContext'
import { CanonSourceText,canonSourceValues } from './CanonSourceValue'
import { splitCanonAttributeVersions } from './CanonAttributeVersions'

/** Representation recovery only. Never completes a truncated result or invents source facts. */
export type CanonRuleSection='root'|'entity'|'event'|'fact'
export class CanonFormatRule {
  id:number=0;kind:'field'|'enum'='field';section:CanonRuleSection='fact';field:string='';fromValue:string='';toValue:string=''
}
export class CanonResponseError extends Error {
  section:CanonRuleSection;recordIndex:number;field:string
  constructor(message:string,section:CanonRuleSection='root',recordIndex:number=-1,field:string=''){
    super(message);this.section=section;this.recordIndex=recordIndex;this.field=field
  }
}

function objectValue(value:Object):boolean {
  return value!==null&&typeof value==='object'&&!Array.isArray(value)
}

function fields(value:Object,names:string[][],section:CanonRuleSection,rules:CanonFormatRule[],notes:string[],index:number=-1):Record<string,Object> {
  const source=value as Record<string,Object>,result:Record<string,Object>={}
  for(const key of Object.keys(source)){
    const rule=rules.find((r)=>r.kind==='field'&&r.section===section&&r.fromValue===key)
    const name=names.find((aliases:string[])=>aliases.includes(key))?.[0]??rule?.toValue??key
    if(Object.keys(result).includes(name)&&JSON.stringify(result[name])!==JSON.stringify(source[key])){
      throw new CanonResponseError(`原作回复的 ${name} 字段存在冲突，请核对已保存回复`,section,index,name)
    }
    result[name]=source[key]
    if(rule!==undefined&&name!==key){notes.push(`已使用本背景的格式规则：${key} → ${name}`)}
  }
  return result
}

const ROOT:string[][]=[['version','版本'],['complete','完成','已完成'],['entities','对象','实体'],['events','事件'],['facts','属性','事实']]
const ENTITY:string[][]=[['ref','id','编号'],['type','类型'],['name','名称','姓名'],['aliases','别名'],['evidence','出处','引用']]
const EVENT:string[][]=[['ref','id','编号'],['title','标题','名称'],['timeline','时间线'],['mode','模式','时态'],['after','前置事件'],['participants','参与者','参与'],['location','地点'],['evidence','出处','引用']]
const FACT:string[][]=[['subject','主体'],['predicate','属性','关系'],['value','值','内容'],['valueSource','原文内容'],['object','客体','目标'],['event','事件'],['until','结束事件'],['kind','类型','分类'],['basis','依据'],['knower','知情人'],['evidence','出处','引用'],['versions','历史版本','时间版本'],['reuse','复用']]
const TYPES:string[][]=[['character','人物','角色'],['location','地点'],['organization','组织'],['item','物品'],['ability','能力'],['world','世界','世界规则']]
const MODES:string[][]=[['current','当前'],['past','过去'],['future','未来'],['unknown','未知']]
const KINDS:string[][]=[['attribute','属性','trait','property'],['relation','关系','relationship'],['world','世界规则'],['experience','经历'],['knowledge','知情','认知']]
const BASES:string[][]=[['explicit','明确','明示'],['inferred','推断','inference'],['belief','观点','猜测']]

function enumField(row:Record<string,Object>,key:string,groups:string[][],notes:string[],section:CanonRuleSection,rules:CanonFormatRule[]):void {
  const value=row[key]
  if(typeof value!=='string'){return}
  const rule=rules.find((r)=>r.kind==='enum'&&r.section===section&&r.field===key&&r.fromValue===value.trim())
  if(rule!==undefined){row[key]=rule.toValue;notes.push(`已使用本背景的格式规则：${key} 中 ${value} → ${rule.toValue}`);return}
  const bare=value.trim().replace(/\s*[（(][\s\S]*[）)]\s*$/,'').trim().toLowerCase()
  const match=groups.find((names:string[])=>names.includes(bare))
  if(match!==undefined&&match[0]!==value){row[key]=match[0];notes.push(`本地网关已兼容 ${key} 分类的等价写法`)}
  if(match===undefined&&key==='basis'){
    // A single prose item may combine explicit observation with inference.
    // Preserve the whole value and use the less certain classification, rather
    // than paying for another request to change a separator or discarding it.
    const parts=bare.split(/[,，、;；/|+]/).map((part:string)=>part.trim()).filter((part:string)=>part!=='')
    const bases=parts.map((part:string)=>groups.find((names:string[])=>names.includes(part))?.[0]??'')
    if(parts.length>1&&bases.every((basis:string)=>basis!=='')){
      row[key]=bases.includes('belief')?'belief':bases.includes('inferred')?'inferred':'explicit'
      notes.push(`依据“${value}”包含多个已识别分类，按 ${String(row[key])} 保守保存；完整依据写法保留在原回复`)
    }
  }
}

/** 局部补正只转换实际提供的字段，不补默认值，也不要求模型制造完整存储结构。 */
export function canonRepairFields(section:CanonRuleSection,row:Record<string,Object>,rules:CanonFormatRule[]=[]):Record<string,Object>{
  const notes:string[]=[],result=fields(row,section==='entity'?ENTITY:section==='event'?EVENT:FACT,section,rules,notes)
  if(section==='entity'){enumField(result,'type',TYPES,notes,section,rules)}
  if(section==='event'){enumField(result,'mode',MODES,notes,section,rules)}
  if(section==='fact'){enumField(result,'kind',KINDS,notes,section,rules);enumField(result,'basis',BASES,notes,section,rules)}
  return result
}

function envelope(value:Object,rules:CanonFormatRule[],notes:string[]):Record<string,Object>|undefined {
  if(!objectValue(value)){return undefined}
  const root=fields(value,ROOT,'root',rules,notes)
  const sections=['entities','events','facts'],supplied=sections.filter((key)=>root[key]!==undefined)
  if(supplied.length){
    for(const key of supplied){
      if(!Array.isArray(root[key])){
        throw new CanonResponseError('原作回复的 '+key+' 字段应为列表；收到的值已保留，可在软件内修改','root',-1,key)
      }
    }
    // Sparse, fully parsed objects describe only the sections that are present.
    // Empty collections and the envelope are local work, as with readable entries.
    for(const key of sections){if(root[key]===undefined){root[key]=[];notes.push('本地网关已补齐省略的空分类 '+key)}}
    if(root['complete']===undefined){root['complete']=true;notes.push('完整返回未声明未完成，按可读条目相同方式接收') }
    return root
  }
  const found:Record<string,Object>[]=[]
  for(const key of ['data','result','output']){
    if(root[key]!==undefined){const child=envelope(root[key],rules,notes);if(child!==undefined){found.push(child)}}
  }
  if(found.length>1){throw new CanonResponseError('原作回复包含多份整理结果，请选择一份核对后保存','root',-1,'text')}
  return found[0]
}

/** Normalize separators outside strings. Quoted property values are never rewritten. */
function separators(raw:string):string {
  const chars:string[]=[];let quoted=false,escaped=false
  for(let i=0;i<raw.length;i++){
    const ch=raw[i]
    if(quoted){chars.push(ch);if(escaped){escaped=false}else if(ch==='\\'){escaped=true}else if(ch==='"'){quoted=false};continue}
    if(ch==='"'){quoted=true}
    if(ch===','||ch==='，'){
      let next=i+1;while(next<raw.length&&/\s/.test(raw[next])){next++}
      if(raw[next]===']'||raw[next]==='}'){continue}
    }
    chars.push(ch==='，'?',':ch==='：'?':':ch)
  }
  return chars.join('')
}

/** A group's display copy is not an extra fact or a default for another version's boundaries. */
function factVersions(root:Record<string,Object>,rules:CanonFormatRule[],notes:string[]):void {
  const result:Record<string,Object>[]=[]
  for(const item of root['facts'] as Record<string,Object>[]){
    if(!objectValue(item)||item['versions']===undefined){result.push(item);continue}
    const versions=item['versions']
    const rows:Object[]=Array.isArray(versions)?versions as Object[]:objectValue(versions)?[versions]:[]
    // An empty list adds no versions. Keep the supplied ordinary fact as-is.
    if(Array.isArray(versions)&&rows.length===0){
      const row:Record<string,Object>={};for(const key of Object.keys(item)){if(key!=='versions'){row[key]=item[key]}}
      result.push(row);continue
    }
    if(rows.length===0){result.push(item);continue} // Record-level diagnostic; unrelated facts can still be saved.
    for(const version of rows){
      const row:Record<string,Object>={}
      for(const key of Object.keys(item)){
        if(!['versions','value','valueSource','event','until','evidence','evidenceScope'].includes(key)){row[key]=item[key]}
      }
      if(!objectValue(version)){
        row['versions']=version;result.push(row);continue
      }
      const own=fields(version,FACT,'fact',rules,notes,result.length)
      for(const key of Object.keys(own)){row[key]=own[key]}
      row['evidenceScope']='direct' // Only local citation resolution may establish a broader scope.
      enumField(row,'kind',KINDS,notes,'fact',rules);enumField(row,'basis',BASES,notes,'fact',rules)
      result.push(row)
    }
    notes.push(`本地网关已展开 ${rows.length} 个历史版本，分别保留内容、时间和出处；顶层展示未重复入库`)
  }
  root['facts']=result
}

/** A list of already known people is a group reference, never a new shared identity. */
function knownEntityGroups(root:Record<string,Object>,known:CanonTextReferences|undefined,notes:string[]):void {
  if(known===undefined){return}
  const rows=root['entities'] as Record<string,Object>[],result:Record<string,Object>[]=[],replacements=new Map<string,string>()
  for(const row of rows){
    if(!objectValue(row)||row['type']!=='character'||typeof row['name']!=='string'||typeof row['ref']!=='string'){
      result.push(row);continue
    }
    const name=row['name'] as string
    if(known.entities.some((entity)=>entity.name===name)){result.push(row);continue}
    const names=analysisReferenceList(name,known.entities.map((entity)=>entity.name))
    const matches=names.map((part)=>known.entities.filter((entity)=>entity.name===part&&entity.type==='character'))
    if(names.length<2||matches.some((items)=>items.length!==1)){result.push(row);continue}
    const people=matches.map((items)=>items[0])
    replacements.set(row['ref'] as string,people.map((person)=>person.ref).join('、'))
    for(const person of people){
      const own:Record<string,Object>={};for(const key of Object.keys(row)){own[key]=row[key]}
      own['ref']=person.ref;own['name']=person.name;own['aliases']=[] // Collective labels cannot become personal aliases.
      result.push(own)
    }
    notes.push(`并列人物“${name}”已分别关联到本背景中身份唯一的 ${people.length} 人，未创建合并人物或分配集体别名`)
  }
  const combined:Record<string,Object>[]=[],grouped=new Set<string>(Array.from(replacements.values()).flatMap((value)=>value.split('、')))
  for(const row of result){
    const previous=grouped.has(row['ref'] as string)?combined.find((item)=>item['ref']===row['ref']&&item['name']===row['name']&&item['type']===row['type']):undefined
    if(previous===undefined){combined.push(row);continue}
    const citations:Object[]=[]
    for(const value of [previous['evidence'],row['evidence']]){if(value!==undefined){citations.push(...(Array.isArray(value)?value as Object[]:[value]))}}
    previous['evidence']=citations;previous['aliases']=Array.from(new Set<string>([...previous['aliases'] as string[],...row['aliases'] as string[]]))
  }
  root['entities']=combined
  const replace=(value:Object):Object=>typeof value==='string'?(replacements.get(value)??value):
    Array.isArray(value)?(value as Object[]).map((item)=>typeof item==='string'?(replacements.get(item)??item):item):value
  for(const fact of root['facts'] as Record<string,Object>[]){if(objectValue(fact)){
    for(const field of ['subject','object','knower']){if(fact[field]!==undefined){fact[field]=replace(fact[field])}}
  }}
  for(const event of root['events'] as Record<string,Object>[]){if(objectValue(event)){
    for(const field of ['participants','location']){if(event[field]!==undefined){event[field]=replace(event[field])}}
  }}
}

/** Store one association per target while preserving the complete fact, time and evidence. */
function factTargets(root:Record<string,Object>,known:CanonTextReferences|undefined,notes:string[]):void {
  const rows=root['entities'] as Record<string,Object>[],names:string[]=[],refs=new Map<string,string[]>()
  const add=(name:string,ref:string):void=>{
    if(!name){return};names.push(name);const ids=refs.get(name)??[]
    if(!ids.includes(ref)){ids.push(ref)};refs.set(name,ids)
  }
  for(const entity of known?.entities??[]){
    add(entity.ref,entity.ref);add(entity.name,entity.ref);for(const alias of entity.aliases){if(canonDistinctAlias(alias)){add(alias,entity.ref)}}
  }
  for(const event of known?.events??[]){add(event.ref,event.ref);add(event.title,event.ref)}
  for(const event of root['events'] as Record<string,Object>[]){
    if(objectValue(event)&&typeof event['ref']==='string'&&typeof event['title']==='string'){
      add(event['ref'] as string,event['ref'] as string);add(event['title'] as string,event['ref'] as string)
    }
  }
  for(const entity of rows){
    if(!objectValue(entity)||typeof entity['ref']!=='string'){continue}
    const ref=entity['ref'] as string;add(ref,ref)
    if(typeof entity['name']==='string'){add(entity['name'] as string,ref)}
    if(Array.isArray(entity['aliases'])){for(const alias of entity['aliases'] as Object[]){if(typeof alias==='string'&&canonDistinctAlias(alias)){add(alias,ref)}}}
  }
  const directory:CanonTextEntity[]=[...(known?.entities??[]),...rows.filter((e:Record<string,Object>)=>objectValue(e)&&typeof e['ref']==='string'&&typeof e['name']==='string').map((e:Record<string,Object>):CanonTextEntity=>({
    ref:e['ref'] as string,name:e['name'] as string,type:e['type'] as string,aliases:Array.isArray(e['aliases'])?e['aliases'] as string[]:[]
  }))]
  for(const name of names){
    const exact=canonNamedEntities(name,directory).filter((e)=>e.name===name)
    if(exact.length){refs.set(name,Array.from(new Set<string>(exact.map((e)=>e.ref))))}
  }
  let facts=root['facts'] as Record<string,Object>[]
  for(const field of ['subject','object','knower']){
  const expanded:Record<string,Object>[]=[]
  for(const item of facts){
    if(!objectValue(item)){expanded.push(item);continue}
    const value=item[field]
    const list:Object[]=typeof value==='string'?analysisReferenceList(value,names):Array.isArray(value)?value as Object[]:[]
    // Never guess a missing/ambiguous target or discard an unrecognized list member.
    if(!list.length||!list.every((v:Object)=>typeof v==='string')){expanded.push(item);continue}
    const targets=Array.from(new Set<string>((list as string[]).map((v:string)=>refs.get(v.trim())?.length===1?refs.get(v.trim())![0]:v.trim())))
    for(const target of targets){
      const fact:Record<string,Object>={};for(const key of Object.keys(item)){fact[key]=item[key]}
      fact[field]=target;expanded.push(fact)
    }
    if(targets.length>1){notes.push(`本地网关已为 ${targets.length} 个${field==='subject'?'主体':field==='knower'?'知情人':'关联对象'}分别保存完整资料与出处；未匹配的称谓保留原描述`)}
  }
  facts=expanded
  }
  root['facts']=facts
}

export function canonRuleFields(section:CanonRuleSection):string[] {
  return (section==='root'?ROOT:section==='entity'?ENTITY:section==='event'?EVENT:FACT).map((names)=>names[0])
}
export function canonRuleEnumFields(section:CanonRuleSection):string[] {
  return section==='entity'?['type']:section==='event'?['mode']:section==='fact'?['kind','basis']:[]
}
function enumGroups(section:CanonRuleSection,field:string):string[][] {
  return section==='entity'&&field==='type'?TYPES:section==='event'&&field==='mode'?MODES:section==='fact'&&field==='kind'?KINDS:section==='fact'&&field==='basis'?BASES:[]
}
export function canonRuleEnumValues(section:CanonRuleSection,field:string):string[] {return enumGroups(section,field).map((names)=>names[0])}
export function validateCanonFormatRule(rule:CanonFormatRule):void {
  if(!['root','entity','event','fact'].includes(rule.section)||!['field','enum'].includes(rule.kind)||!rule.fromValue.trim()||!rule.toValue.trim()){
    throw new CanonResponseError('请选择处理位置，并填写原写法和目标写法')
  }
  if(rule.kind==='field'){
    const names=rule.section==='root'?ROOT:rule.section==='entity'?ENTITY:rule.section==='event'?EVENT:FACT
    const known=names.find((aliases)=>aliases.includes(rule.fromValue))
    if(!canonRuleFields(rule.section).includes(rule.toValue)||known!==undefined&&known[0]!==rule.toValue){
      throw new CanonResponseError('请选择正确的目标字段；已有明确含义的字段不能批量改成另一种含义')
    }
  }else{
    const groups=enumGroups(rule.section,rule.field),known=groups.find((names)=>names.includes(rule.fromValue.toLowerCase()))
    if(!canonRuleEnumValues(rule.section,rule.field).includes(rule.toValue)||known!==undefined&&known[0]!==rule.toValue){
      throw new CanonResponseError('请选择该分类支持的目标写法；资料正文和已有含义不能作为格式规则批量改写')
    }
  }
}

/** Resolve only an explicit request-local fact reference. Never copy an old citation. */
function factReuse(root:Record<string,Object>,known:CanonTextReferences|undefined,notes:string[]):void {
  root['facts']=(root['facts'] as Record<string,Object>[]).map((row:Record<string,Object>)=>{
    if(!objectValue(row)||row['reuse']===undefined){return row}
    const reference=typeof row['reuse']==='string'?/^K([1-9]\d*)$/i.exec((row['reuse'] as string).trim()):null
    const index=reference===null?-1:Number(reference[1])-1
    const fact=Number.isSafeInteger(index)&&index>=0?known?.facts?.[index]:undefined
    if(fact===undefined){
      // A self-contained ordinary fact remains usable even if an unnecessary
      // reference was mistyped. Missing semantics are diagnosed per record later.
      if(['subject','predicate','value','kind','basis'].every((key)=>row[key]!==undefined)){
        const complete:Record<string,Object>={};for(const key of Object.keys(row)){if(key!=='reuse'){complete[key]=row[key]}}
        notes.push('资料已给出完整字段，未使用无法匹配的复用编号；原编号保留在原回复中');return complete
      }
      return row
    }
    const restored:Record<string,Object>={};restored['subject']=fact.subject;restored['predicate']=fact.predicate;restored['value']=fact.value
    restored['object']=fact.object;restored['event']=fact.event;restored['until']=fact.until
    restored['kind']=fact.kind;restored['basis']=fact.basis;restored['knower']=fact.knower
    for(const key of Object.keys(row)){if(key!=='reuse'){restored[key]=row[key]}}
    notes.push(`已从本次请求目录还原 K${index+1} 的完整资料；本段出处独立处理，未复制旧出处`)
    return restored
  })
}

export function readCanonResponse(raw:string,rules:CanonFormatRule[]=[],known?:CanonTextReferences,source?:CanonSourceText,textIssues?:CanonResponseError[]):Record<string,Object> {
  for(const rule of rules){validateCanonFormatRule(rule)}
  // Only the representation is local. Provenance and chronology still pass the same checks.
  let readable:Record<string,Object>|undefined
  const problems:AnalysisReadError[]|undefined=textIssues===undefined?undefined:[]
  try{readable=analysisIsLabeled(raw)?canonTextResponse(raw,known,rules,problems):undefined}
  catch(error){if(error instanceof AnalysisReadError){throw new CanonResponseError(error.message,'root',-1,'text')};throw error as Error}
  for(const problem of problems??[]){textIssues?.push(new CanonResponseError(problem.message,'root',-1,'text'))}
  if(readable!==undefined){raw=JSON.stringify(readable)}
  let text=raw.trim().replace(/^\uFEFF/,'')
  if(text.startsWith('<think>')){
    const end=text.indexOf('</think>')
    if(end<0){throw new CanonResponseError('原作回复只有未结束的思考区，没有完整整理结果','root',-1,'text')}
    text=text.substring(end+8).trim()
  }
  text=separators(text)
  const found:Record<string,Object>[]=[],notes:string[]=readable!==undefined?(readable['adjustments'] as string[]):[]
  // Parse outer objects only, never a valid-looking fragment within a broken/truncated envelope.
  let start=-1,depth=0,quoted=false,escaped=false
  for(let i=0;i<text.length;i++){
    const ch=text[i]
    if(quoted){if(escaped){escaped=false}else if(ch==='\\'){escaped=true}else if(ch==='"'){quoted=false};continue}
    if(ch==='"'&&depth>0){quoted=true;continue}
    if(ch==='{'){if(depth===0){start=i};depth++}
    else if(ch==='}'&&depth>0){
      depth--
      if(depth===0){
        let parsed:Object|undefined=undefined
        try{parsed=JSON.parse(text.substring(start,i+1)) as Object}catch(_){/* Keep the entire source for manual correction. */}
        if(parsed!==undefined){const value=envelope(parsed,rules,notes);if(value!==undefined){found.push(value)}}
      }
    }
  }
  if(depth!==0||quoted){throw new CanonResponseError('原作回复的 JSON 未完整结束，可查看并修改已保存回复','root',-1,'text')}
  if(found.length===0){throw new CanonResponseError('已保存回复中没有可识别的完整原作整理结果','root',-1,'text')}
  if(found.length>1){throw new CanonResponseError('原作回复包含多份整理结果，请选择一份核对后保存')}
  const root=found[0]
  if(text!==JSON.stringify(root)){notes.push('本地网关已读取完整结果，兼容外围说明、围栏及 JSON 分隔符差异')}
  if(root['version']===undefined){root['version']='canon-v1'}
  if(root['complete']==='true'){root['complete']=true}
  for(const key of ['entities','events','facts']){
    const aliases=key==='entities'?ENTITY:key==='events'?EVENT:FACT
    root[key]=(root[key] as Object[]).map((item:Object,index:number)=>{
      if(!objectValue(item)){return item}
      const section:CanonRuleSection=key==='entities'?'entity':key==='events'?'event':'fact'
      const row=fields(item,aliases,section,rules,notes,index)
      // Citation scope is derived from the supplied source locally.
      if(key==='facts'){row['evidenceScope']='direct'}
      if(key==='entities'){enumField(row,'type',TYPES,notes,section,rules)}
      if(key==='events'){enumField(row,'mode',MODES,notes,section,rules)}
      if(key==='facts'){enumField(row,'kind',KINDS,notes,section,rules);enumField(row,'basis',BASES,notes,section,rules)}
      return row
    })
  }
  factVersions(root,rules,notes)
  canonSourceValues(root,source,notes)
  factReuse(root,known,notes)
  knownEntityGroups(root,known,notes)
  factTargets(root,known,notes)
  splitCanonAttributeVersions(root,source,known,notes)
  // These notes originate locally, never from a model-supplied adjustment claim.
  root['adjustments']=notes
  return root
}
