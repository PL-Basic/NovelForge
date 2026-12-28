import { AnalysisEntry,AnalysisReadError,analysisField,analysisList,analysisReferenceList,analysisBoolean,analysisEnum,labeledAnalysis } from './LabeledAnalysis'
import { canonDistinctAlias } from './CanonContext'

export interface CanonTextEntity { ref:string;name:string;type:string;aliases:string[] }
export interface CanonTextEvent { ref:string;title:string;timeline:string }
export interface CanonTextKnownFact {
  subject:string;predicate:string;value:string;object:string;event:string;until:string;kind:string;basis:string;knower:string
}
export interface CanonTextReferences { entities:CanonTextEntity[];events:CanonTextEvent[];facts?:CanonTextKnownFact[] }
export interface CanonTextFieldRule { section:string;kind:string;fromValue:string;toValue:string }
/** Canonical names outrank aliases; a broad title must not steal another identity. */
export function canonNamedEntities(name:string,entities:CanonTextEntity[],type:string='',aliases:string[]=[]):CanonTextEntity[] {
  const exact=entities.filter((e:CanonTextEntity)=>e.name===name)
  if(exact.length){
    const typed=exact.filter((e:CanonTextEntity)=>e.type===type)
    return exact.length>1&&typed.length>0?typed:exact
  }
  const compatible=(e:CanonTextEntity):boolean=>!type||e.type===type||(['location','organization'].includes(type)&&['location','organization'].includes(e.type))
  const canonicalAlias=entities.filter((e:CanonTextEntity)=>compatible(e)&&aliases.includes(e.name)&&canonDistinctAlias(e.name))
  if(canonicalAlias.length){return canonicalAlias}
  if(!canonDistinctAlias(name)){return []}
  return entities.filter((e:CanonTextEntity)=>compatible(e)&&e.aliases.includes(name))
}

/** Assign storage fields and local IDs here, never ask the analysis model to manufacture a database envelope. */
export function canonTextResponse(raw:string,known?:CanonTextReferences,rules:CanonTextFieldRule[]=[],problems?:AnalysisReadError[]):Record<string,Object>|undefined {
  // 附注是独立元数据，不能黏在前一行的出处、完成标志或引用中。
  const annotations=['known','Known','说明','备注','注释','note','notes','description']
  const contentLabels:Record<string,string[]>={'属性':['内识'],'关系':['内识'],
    '经历':['内识','经历'],'知情':['内识','知情'],'事实':['内识']}
  const entries=labeledAnalysis(raw,[...annotations,'复用','reuse','原文内容','valueSource',...rules.filter((r:CanonTextFieldRule)=>r.kind==='field').map((r:CanonTextFieldRule)=>r.fromValue)],true,problems!==undefined,contentLabels)
  if(!entries.length){return undefined}
  const entities:Record<string,Object>[]=[],events:Record<string,Object>[]=[],facts:Record<string,Object>[]=[]
  const notes:string[]=entries.flatMap((item:AnalysisEntry)=>item.adjustments)
  let complete=true
  for(const item of entries){for(const key of Object.keys(item.fields)){
    if(annotations.includes(key)||item.annotationKeys.includes(key)){notes.push(`第 ${item.line} 行条目的附注（${key}）：${item.fields[key]}`)}
  }}
  const get=(e:AnalysisEntry,names:string[],fallback:string=''):string=>{
    const section=['对象','人物','地点','组织','物品','能力','世界'].includes(e.kind)?'entity':e.kind==='事件'?'event':e.kind==='整理'?'root':'fact'
    const contentAliases=names[0]==='value'?(contentLabels[e.kind]??[]):[]
    const aliases=rules.filter((r:CanonTextFieldRule)=>r.kind==='field'&&r.section===section&&names.includes(r.toValue)).map((r:CanonTextFieldRule)=>r.fromValue)
    const value=analysisField(e,[...names,...aliases],'\u0000')
    return value==='\u0000'?analysisField(e,contentAliases,fallback):value
  }
  const reserved=new Set<string>([...(known?.entities.map((e:CanonTextEntity)=>e.ref)??[]),...(known?.events.map((e:CanonTextEvent)=>e.ref)??[])])
  const hintedRef=(item:AnalysisEntry):string=>/^[eEtT]\d+$/.test(item.hint)?item.hint:''
  const recordProblem=(error:Error,item:AnalysisEntry):void=>{
    if(problems===undefined||!(error instanceof AnalysisReadError)){throw error}
    problems.push(error.line>0?error:new AnalysisReadError(error.message,item.line))
  }
  for(const item of entries){
    if(item.problem!==undefined){continue}
    try{const ref=get(item,['编号','ref','ID','id'],hintedRef(item));if(ref){reserved.add(ref)}}
    catch(error){if(!(error instanceof AnalysisReadError)){throw error as Error};item.problem=error}
  }
  const allocate=(prefix:string):string=>{let n=1;while(reserved.has(`${prefix}${n}`)){n++};const ref=`${prefix}${n}`;reserved.add(ref);return ref}
  for(const item of entries){
    const entityCount=entities.length,eventCount=events.length,factCount=facts.length
    try{
      if(item.problem!==undefined){throw item.problem}
      const done=get(item,['完成','complete']);const itemComplete=done?analysisBoolean(done):true
      if(item.kind==='整理'){complete=complete&&itemComplete;continue}
      if(['回合','消息','资料'].includes(item.kind)){throw new AnalysisReadError('这段使用了游玩线标题；可改成原作对象、事件或属性，或使用逐项编辑',item.line)}
      const row:Record<string,Object>={}
      const evidence=get(item,['出处','引用','evidence'])
      const valueSource=get(item,['原文内容','valueSource'],'\u0000')
      // Citation ranges and comments are decoded with the actual source paragraph
      // directory later. Number('1-16') would irreversibly produce NaN here.
      if(evidence){row['evidence']=evidence}
      if(['对象','人物','地点','组织','物品','能力','世界'].includes(item.kind)){
        const name=get(item,['名称','姓名','name'],hintedRef(item)?'':item.hint).trim(),type=get(item,['类型','type'],item.kind==='对象'?'':item.kind).trim()
        const entityType=analysisEnum(type,[['character','人物','角色'],['location','地点'],['organization','组织'],['item','物品'],['ability','能力'],['world','世界','世界规则']])
        const aliases=analysisList(get(item,['别名','aliases']))
        const matching=canonNamedEntities(name,known?.entities??[],entityType,aliases)
        const explicit=get(item,['编号','ref','ID','id'],hintedRef(item)).trim()
        if(!explicit&&matching.length>1){notes.push(`对象“${name}”存在多个同名身份，已保留本段独立对象，未猜选已有身份`)}
        row['ref']=explicit||(matching.length===1?matching[0].ref:allocate('e'))
        row['name']=name;row['type']=type;row['aliases']=aliases
        // A campus/organization heading is another description of the same
        // uniquely matched directory identity. It does not redefine its category.
        const previous=matching.length===1?matching[0]:undefined
        if(!explicit&&previous!==undefined&&previous.name!==name&&aliases.includes(previous.name)){
          row['name']=previous.name
          notes.push(`对象“${name}”已按本条明确给出的既有名称“${previous.name}”关联，原称谓保留在原回复中`)
        }
        if(!explicit&&previous!==undefined&&(previous.name===name||(['location','organization'].includes(previous.type)&&['location','organization'].includes(entityType)))){
          row['type']=previous.type
          if(type!==previous.type){notes.push(`沿用已有对象 ${previous.ref} 的类别，保留本段出处与内容`)}
        }
        // Some readable replies put a rule/description directly beneath its
        // object heading. Keep that prose as a sourced fact, not just its title.
        const content=get(item,['内容','值','value'])
        if(content.trim()||valueSource!=='\u0000'){
          const detail:Record<string,Object>={}
          detail['subject']=row['ref'];detail['predicate']=get(item,['属性','predicate'],'描述');detail['value']=content
          if(valueSource!=='\u0000'){detail['valueSource']=valueSource}
          detail['object']=get(item,['客体','目标','object']);detail['event']=get(item,['事件','event']);detail['until']=get(item,['结束事件','until'])
          detail['kind']=item.kind==='世界'||type==='world'?'world':'attribute'
          detail['basis']=get(item,['依据','basis'],'explicit');detail['knower']=get(item,['知情人','knower'])
          if(row['evidence']!==undefined){detail['evidence']=row['evidence']}
          facts.push(detail)
        }
        const duplicate=!explicit?entities.find((e:Record<string,Object>)=>e['ref']===row['ref']&&e['name']===name&&e['type']===row['type']):undefined
        if(duplicate!==undefined){
          duplicate['aliases']=Array.from(new Set<string>([...(duplicate['aliases'] as string[]),...(row['aliases'] as string[])]))
          if(evidence){duplicate['evidence']=[duplicate['evidence'],evidence].filter((v:Object)=>v!==undefined).join('、')}
          notes.push(`同一对象 ${String(row['ref'])} 的重复声明已合并，出处和别名均保留`)
        }else{entities.push(row)}
      }else if(item.kind==='事件'){
        const title=get(item,['标题','名称','title'],hintedRef(item)?'':item.hint).trim(),timeline=get(item,['时间线','timeline']).trim()
        const matching=known?.events.filter((e:CanonTextEvent)=>e.title===title&&(!timeline||e.timeline===timeline))??[]
        const explicit=get(item,['编号','ref','ID','id'],hintedRef(item)).trim()
        if(!explicit&&matching.length>1){throw new AnalysisReadError('同名事件有多个候选，请选择已有编号并核对时间线',item.line)}
        const ref=explicit||(matching.length===1?matching[0].ref:allocate('t'))
        const previous=known?.events.find((e:CanonTextEvent)=>e.ref===ref)
        row['ref']=ref;row['title']=title||(previous?.title??'');row['timeline']=get(item,['时间线','timeline'],previous?.timeline??'未定位')
        row['mode']=get(item,['时态','模式','mode'],'unknown');row['after']=get(item,['前置事件','after'])
        row['participants']=get(item,['参与者','参与','participants']);row['location']=get(item,['地点','location'])
        events.push(row)
      }else if(get(item,['复用','reuse']).trim()){
        // An explicit reference supplies unchanged semantic fields locally. Only
        // fields actually returned by the model override it; absent text is not an
        // empty value and a readable heading is not a new classification.
        row['reuse']=get(item,['复用','reuse']).trim()
        if(valueSource!=='\u0000'){row['valueSource']=valueSource}
        const fields:string[][]=[['subject','主体','人物'],['predicate','属性'],['value','内容','值'],['object','客体','目标'],
          ['event','事件'],['until','结束事件'],['kind','分类','类型'],['basis','依据'],['knower','知情人']]
        for(const names of fields){const value=get(item,names,'\u0000');if(value!=='\u0000'){row[names[0]]=value}}
        facts.push(row)
      }else{
        row['subject']=get(item,['主体','人物','subject']);row['predicate']=get(item,['属性','predicate'],['经历','知情','关系'].includes(item.kind)?item.kind:'')
        const content = get(item,['内容','值','value'])
        const category = item.kind==='经历'||item.kind==='知情'?item.kind:''
        const categoryText = category?get(item,[category]):''
        row['value']=content||get(item,['value','内容','值'])
        // The category label supplies the prose only when there is no body. If
        // both are present, keep the label as a title instead of part of the name.
        if (content&&categoryText&&!get(item,['属性','predicate'])) { row['predicate']=categoryText }
        row['object']=get(item,['客体','目标','object'])
        if(valueSource!=='\u0000'){row['valueSource']=valueSource}
        row['event']=get(item,['事件','event']);row['until']=get(item,['结束事件','until'])
        row['kind']=get(item,['分类','类型','kind'],item.kind==='关系'?'relation':item.kind==='经历'?'experience':item.kind==='知情'?'knowledge':'attribute')
        row['basis']=get(item,['依据','basis'],'explicit');row['knower']=get(item,['知情人','knower'])
        // Some models put an entire experience in the event field and omit content.
        // Keep that exact prose as the experience, rather than requiring regeneration.
        if(item.kind==='经历'&&valueSource==='\u0000'&&!String(row['value']).trim()&&String(row['event']).trim()&&!/^[eEtT](?:\d|[-_:])/.test(String(row['event']))){
          row['value']=row['event'];notes.push('经历条目中的事件描述已同时保留为资料正文')
        }
        const combined=/^(明确|明示|explicit|推断|inferred|观点|猜测|belief)[,，;；]\s*(?:知情人|knower)[：:]\s*(.+)$/.exec(row['basis'] as string)
        if(combined!==null&&(!row['knower']||row['knower']===combined[2].trim())){row['basis']=combined[1];row['knower']=combined[2].trim()}
        facts.push(row)
      }
      // Citation metadata can end up under basis. Keep the submitted summary
      // and pass all supplied references through ordinary source validation.
      const basis = row['basis']
      if (typeof basis === 'string') {
        const misplaced = /^原文内容\s*[:：]\s*(\d+(?:[\s,，、;；~～–—至到-]+\d+)*)\s*$/u.exec(basis)
        if (misplaced !== null) {
          row['evidence'] = evidence ? `${evidence}、${misplaced[1]}` : misplaced[1]
          row['basis'] = 'inferred'
          notes.push(`第 ${item.line} 行的“依据”中填写的原文编号已作为引用保存，资料的确定性暂按推断记录`)
        }
      }
      complete=complete&&itemComplete
    }catch(error){
      entities.length=entityCount;events.length=eventCount;facts.length=factCount
      recordProblem(error as Error,item)
    }
  }
  // Within a response, a unique declared name refers to that declaration. This
  // distinguishes the same event title on two timelines without guessing an older one.
  const reference=(value:Object,rows:Record<string,Object>[],field:string):Object=>{
    if(typeof value!=='string'||!value||rows.some((r:Record<string,Object>)=>r['ref']===value)){return value}
    const matched=rows.filter((r:Record<string,Object>)=>r[field]===value||(canonDistinctAlias(value)&&Array.isArray(r['aliases'])&&(r['aliases'] as string[]).includes(value)))
    return matched.length===1?matched[0]['ref']:value
  }
  const eventNames=[...events.map((r:Record<string,Object>)=>r['title'] as string),...(known?.events.map((e:CanonTextEvent)=>e.title)??[])]
  const entityNames=[...entities.map((r:Record<string,Object>)=>r['name'] as string),...(known?.entities.map((e:CanonTextEntity)=>e.name)??[])]
  for(const entity of entities){entityNames.push(...(entity['aliases'] as string[]))}
  for(const entity of known?.entities??[]){entityNames.push(...entity.aliases)}
  for(const event of events){
    event['after']=analysisReferenceList(event['after'] as string,eventNames).map((v:string)=>reference(v,events,'title'))
    event['participants']=analysisReferenceList(event['participants'] as string,entityNames).map((v:string)=>reference(v,entities,'name'))
    event['location']=reference(event['location'],entities,'name')
  }
  for(const fact of facts){
    fact['subject']=reference(reference(fact['subject'],entities,'name'),events,'title')
    for(const field of ['object','knower']){fact[field]=reference(fact[field],entities,'name')}
    for(const field of ['event','until']){fact[field]=reference(fact[field],events,'title')}
  }
  const root:Record<string,Object>={};root['version']='canon-v1';root['complete']=complete
  root['entities']=entities;root['events']=events;root['facts']=facts
  root['adjustments']=notes
  return root
}
