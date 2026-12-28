import { CanonInput,CanonJobOptions,CanonSavedResponse,CanonRepairProblem,validateCanonJobOptions,receiveCanonPlan,parseCanonPlan } from './CanonKnowledge'
import { CanonFormatRule,CanonResponseError,readCanonResponse } from './CanonResponse'
import { analysisList,analysisReferenceList } from './LabeledAnalysis'

export type CanonRecoverySection='entity'|'event'|'fact'
export class CanonRecoveryRow {
  section:CanonRecoverySection='fact';fields:Record<string,string>={}
}
export class CanonRecoveryDraft {
  rows:CanonRecoveryRow[]=[];issue:string=''
}
/** 一次列出所有字段问题；实际值完整保留，期望值不臆造事实或身份。 */
export function canonRepairProblems(raw:string,input:CanonInput,issues:CanonResponseError[],rules:CanonFormatRule[]=[]):CanonRepairProblem[]{
  if(issues.length===0){return []}
  let root:Record<string,Object>|undefined
  try{root=readCanonResponse(raw,rules,input.known,input)}catch(_){ }
  return issues.map((issue:CanonResponseError):CanonRepairProblem=>{
    const problem=new CanonRepairProblem();problem.section=issue.section;problem.index=issue.recordIndex
    problem.field=issue.field;problem.reason=issue.message
    const key=issue.section==='entity'?'entities':issue.section==='event'?'events':'facts'
    const row=issue.section==='root'?root:(root?.[key] as Record<string,Object>[]|undefined)?.[issue.recordIndex]
    const value=row?.[issue.field]
    const line=issue.field==='text'?/^返回第 (\d+) 行：/.exec(issue.message)?.[1]:undefined
    problem.value=issue.field==='text'?(line===undefined?'':raw.split(/\r?\n/)[Number(line)-1]??''):
      value===undefined?'（缺少字段）':JSON.stringify(value)
    const definition=issue.section==='root'?undefined:canonRecoveryFields(issue.section==='entity'?'entity':issue.section==='event'?'event':'fact').find((f)=>f.key===issue.field)
    problem.expected=issue.field==='text'?'打开“修改回复文本”，对照原回复修改对应行，再执行本地入库。':
      issue.field==='reuse'?`复用仅可引用本次目录中的 K1～K${input.known.facts.length}；也可不复用，直接填写这条资料的完整字段。`:
      issue.field==='valueSource'?`填写本次原文编号（如 2-4）；可用：${input.spans.map((s)=>s.id).join('、')}。也可在逐项编辑中直接填写完整资料内容，不再依赖引用。`:
      issue.field==='evidence'?'使用本次 source.spans 中实际支持该资料的编号；说明、known 和旧段编号不属于出处。':
      issue.field==='complete'?'完成表示本段原文已整理，未揭晓的故事结局无需猜测；确有本段遗漏才标未完成。':
      definition!==undefined&&definition.choices.length>0?`可用分类：${definition.choices.join('、')}`:
      ['event','until','after'].includes(issue.field)?'按本段及 known 事件引用；保留有依据的时间关系，不能猜造编号或先后。':
      ['subject','object','knower','participants','location'].includes(issue.field)?'用本段或 known 中实际对应的名称或编号；同名多解时保持区分。':
      '对照本段原文保留完整内容，以字段文字或对应引用表达。'
    return problem
  })
}
/** An explicit player confirmation changes only the coverage marker, never missing records or citations. */
export function canonCompletionReviewRaw(raw:string,input:CanonInput,rules:CanonFormatRule[]=[]):string {
  const received=receiveCanonPlan(raw,input,rules)
  if(received.complete||received.issues.length!==1||received.issues[0].section!=='root'||received.issues[0].field!=='complete'||
    received.plan.entities.length+received.plan.events.length+received.plan.facts.length===0){
    throw new CanonResponseError('本段还有具体资料需要修改，请打开逐项编辑；确认完成不能替代资料修正')
  }
  const root=readCanonResponse(raw,rules,input.known,input);root['complete']=true
  const reviewed=JSON.stringify(root);parseCanonPlan(reviewed,input,rules);return reviewed
}
export class CanonRecoveryField {
  key:string;label:string;multiline:boolean;choices:string[]
  constructor(key:string,label:string,multiline:boolean=false,choices:string[]=[]){this.key=key;this.label=label;this.multiline=multiline;this.choices=choices}
}
export function canonRecoveryFields(section:CanonRecoverySection):CanonRecoveryField[] {
  if(section==='entity'){return [new CanonRecoveryField('ref','引用编号'),new CanonRecoveryField('name','名称'),
    new CanonRecoveryField('type','类别',false,['character','location','organization','item','ability','world']),
    new CanonRecoveryField('aliases','别名（多个用顿号分开）'),new CanonRecoveryField('evidence','原文出处编号（如 2、3）')]}
  if(section==='event'){return [new CanonRecoveryField('ref','引用编号'),new CanonRecoveryField('title','事件名称'),
    new CanonRecoveryField('timeline','时间线'),new CanonRecoveryField('mode','本段时态',false,['current','past','future','unknown']),
    new CanonRecoveryField('after','前置事件（填写名称或编号）'),new CanonRecoveryField('participants','参与对象（填写名称或编号）'),
    new CanonRecoveryField('location','地点（填写名称或编号）'),new CanonRecoveryField('evidence','原文出处编号（如 2、3）')]}
  return [new CanonRecoveryField('subject','主体（填写名称或编号）'),new CanonRecoveryField('predicate','属性或关系名称'),
    new CanonRecoveryField('value','资料内容',true),new CanonRecoveryField('object','关联对象（可填写多个名称或编号）'),
    new CanonRecoveryField('event','发生或生效事件（可留空）'),new CanonRecoveryField('until','结束事件（可留空）'),
    new CanonRecoveryField('kind','资料类别',false,['attribute','relation','experience','knowledge','world']),
    new CanonRecoveryField('basis','依据',false,['explicit','inferred','belief']),new CanonRecoveryField('knower','知情人（可留空）'),
    new CanonRecoveryField('evidence','原文出处编号（可留空，按本段范围保存）')]
}
export function canonRecoveryLabel(value:string):string {
  const keys=['character','location','organization','item','ability','world','current','past','future','unknown','attribute','relation','experience','knowledge','explicit','inferred','belief']
  const labels=['人物','地点','组织','物品','能力','世界规则','当前','过去','未来','未定位','属性','关系','经历','知情','明确','推断','观点']
  return labels[keys.indexOf(value)]??value
}
/** Actionable diagnostics use the received value and this exact source scope, never a guessed replacement fact. */
export function canonRecoveryHelp(saved:CanonSavedResponse):string {
  const section=saved.issueSection,field=saved.issueField
  if(field==='text'){
    const originalLine=saved.problems.find((problem)=>problem.field==='text')?.value
    return `${saved.issue}${originalLine?'\n原句 '+originalLine:''}\n打开“修改回复文本”修正对应位置，然后保存并本地入库。`
  }
  if(!field){return `原因：${saved.issue}\n处理：打开“逐项编辑本段资料”，对照原回复填写对象、事件和属性。软件生成存储格式；原回复继续保留。`}
  const label=section==='root'?'整体结果':section==='entity'?'对象':section==='event'?'事件':'属性与关系'
  const definition=section==='root'?undefined:canonRecoveryFields(section==='entity'?'entity':section==='event'?'event':'fact').find((v)=>v.key===field)
  const name=definition?.label??(field==='valueSource'?'资料原文编号':field),current=saved.issueValue||'（缺少字段）'
  const place=`${label}${saved.issueIndex>=0?'第 '+(saved.issueIndex+1)+' 条':''} · ${name}（${field}）`
  let reason='',expected='',action='在“逐项编辑本段资料”修改此项后确认入库；也可先保存草稿。'
  let received:Object|undefined;try{received=JSON.parse(current) as Object}catch(_){ }
  if(definition!==undefined&&definition.choices.length>0){
    reason=saved.issue.includes('已有对象')?saved.issue:'当前分类不在软件可识别的分类中。'
    expected=definition.choices.map((v)=>`${canonRecoveryLabel(v)}（${v}）`).join('、')
    action='在条目表单的下拉菜单选择符合原文的分类；仅是另一种写法时，也可保存为本背景的格式规则。'
  }else if(field==='reuse'){
    reason='复用编号未能在这次请求保存的资料目录中找到；没有从其他背景或后续请求猜选资料。'
    expected=saved.input.known.facts.length>0?`本次可用 K1～K${saved.input.known.facts.length}；编号对应本次原始请求的 known.facts 或其中的单个版本。`:'本次没有可复用的已有资料。'
    action='可在问题字段中改为本次正确的复用编号；也可打开逐项编辑，填写主体、属性和完整内容后直接入库，不需要请求 AI。'
  }else if(field==='valueSource'){
    reason='原文取值未能对应这次请求保存的具体段落，不能从旧段或其他背景猜取内容。'
    expected=`填写本次原文编号或范围，例如 2、3 或 2-4；本次可用：${saved.input.spans.map((s)=>s.id).join('、')}。`
    action='可直接修改问题字段的编号；也可打开逐项编辑，在“资料内容”填入完整文字后入库，不需要请求 AI。'
  }else if(field==='versions'){
    reason='时间版本不是可识别的资料对象列表；其他有效版本和资料可先保存。'
    expected='填写对象列表，例如 [{"value":"实际内容","event":"已有事件编号","evidence":[2]}]；每个版本独立填写内容、起止事件和出处。'
    action='在当前问题字段中修正时间版本列表后保存并本地重试；也可对照原始回复逐项补录，不需要重新请求模型。'
  }else if(field==='evidence'){
    const allowed=saved.input.spans.map((s)=>s.id)
    const invalid=Array.isArray(received)?(received as Object[]).filter((v:Object)=>typeof v!=='number'||!Number.isSafeInteger(Number(v))||!allowed.includes(Number(v))):[]
    reason=invalid.length>0?`引用了本段不存在或不是整数的出处编号：${JSON.stringify(invalid)}。`:'出处需要对应本段原文的编号；当前值不是有效的编号列表。'
    expected=`本段可用编号：${allowed.join('、')}。必须选择实际支持这条资料的原文。`
    action='打开条目内“原文出处”的“选择”，直接点选展示的原文；不用手写编号列表。'
  }else if(['subject','object','event','until','knower','participants','after','location'].includes(field)){
    const entity=['object','knower','participants','location'].includes(field),event=['event','until','after'].includes(field)
    reason=received!==undefined&&typeof received!=='string'&&!Array.isArray(received)?'当前引用不是名称、编号或引用列表。':
      '当前引用未能在本段及当前背景的对象或事件中唯一匹配。'
    if(saved.issue.includes('循环')||saved.issue.includes('前后')||saved.issue.includes('先后')){reason=saved.issue}
    expected=entity?'选择本段或当前背景中明确的对象。':event?'选择有依据的事件；前置事件不能引用自身，也不能形成循环。':'选择这条资料实际所属的对象或事件。'
    if(['object','event','until','knower','location'].includes(field)){expected+='不适用或原文没有说明时可留空。'}
    action='点该字段旁的“选择”，按名称选择对应条目；列表中没有的真实对象或事件可先添加。不要猜一个编号。'
  }else if(field==='ref'){
    reason='引用编号为空、格式无法识别，或与本段其他条目重复。';expected='每个新对象和新事件使用不同编号；沿用旧条目时选择其已有编号。'
    action='使用“添加对象／事件”由软件分配编号；修改已有条目时保留其编号。'
  }else if(field==='complete'){
    reason='返回标记了“尚未完成”，这本身不是格式错误；已保存的有效资料可以使用。'
    expected='对照原文检查是否还有要补充的资料；若现有结果足够，点击“确认本段整理完成”。'
    action='重复本地检查不会改变模型的完成标记。可以直接确认，或进入逐项编辑补充；均不重新请求 AI。'
  }else if(field==='timeline'){
    reason=saved.issue.includes('已有')?saved.issue:'当前时间线没有填写有效名称。';expected='填写事件实际所属的时间线；沿用已有事件时保持它原本的时间线。另一个时间线上的不同事件应另建条目。'
  }else if(['name','title','predicate','value'].includes(field)){
    reason=received===undefined||received===null||typeof received==='string'&&!received.trim()?'此项为空或缺少内容。':'当前字段不是文字，无法作为此项内容保存。'
    expected=field==='predicate'?'用文字填写这条资料表达的属性或关系名称。':field==='value'?'填写实际资料内容，长度不设固定上限；有明确关联对象的纯关系可不另填说明。':'填写原文中的实际名称。'
  }else if(field==='aliases'){
    reason='别名不是可识别的文字列表。';expected='在别名输入框填写别名，多个用顿号分开；没有别名可留空。'
  }else{
    reason=saved.issue;expected='在普通表单中填写实际资料，软件负责生成这一层存储结构。'
  }
  return `问题位置：${place}\n当前值：${current}\n原因：${reason}\n正确填写：${expected}\n处理：${action}`
}
export function canonRecoveryDraft(raw:string,input:CanonInput,rules:CanonFormatRule[]=[]):CanonRecoveryDraft {
  const draft=new CanonRecoveryDraft()
  try{
    const root=readCanonResponse(raw,rules,input.known,input)
    for(const section of ['entity','event','fact'] as CanonRecoverySection[]){
      const key=section==='entity'?'entities':section==='event'?'events':'facts'
      for(const item of root[key] as Record<string,Object>[]){
        if(item===null||typeof item!=='object'||Array.isArray(item)){throw new CanonResponseError('部分条目无法转为表单，请对照原回复补充')}
        if(item['versions']!==undefined){throw new CanonResponseError('时间版本格式需要先在问题字段中修正，原始回复已保留；有效版本已展开为独立资料')}
        const row=new CanonRecoveryRow();row.section=section
        for(const field of canonRecoveryFields(section)){
          const value=item[field.key]
          row.fields[field.key]=value===undefined||value===null?'':typeof value==='string'?value:typeof value==='object'?JSON.stringify(value):String(value)
        }
        draft.rows.push(row)
      }
    }
  }catch(error){draft.issue=error instanceof Error?error.message:'返回无法自动转为表单，可对照原回复手动添加条目'}
  return draft
}
export function newCanonRecoveryRow(section:CanonRecoverySection,rows:CanonRecoveryRow[],input:CanonInput):CanonRecoveryRow {
  const row=new CanonRecoveryRow();row.section=section
  for(const field of canonRecoveryFields(section)){row.fields[field.key]=''}
  if(section!=='fact'){
    const used=[...input.known.entities.map((e)=>e.ref),...input.known.events.map((e)=>e.ref),...rows.map((r)=>r.fields['ref'])]
    const prefix=section==='entity'?'e':'t';let n=1;while(used.includes(`${prefix}${n}`)){n++};row.fields['ref']=`${prefix}${n}`
  }
  if(section==='entity'){row.fields['type']='character'}
  if(section==='event'){row.fields['timeline']='未定位';row.fields['mode']='unknown'}
  if(section==='fact'){row.fields['kind']='attribute';row.fields['basis']='explicit'}
  return row
}
/** Forms manufacture the storage envelope; the user only edits semantic fields. */
export function canonRecoveryRaw(rows:CanonRecoveryRow[],input:CanonInput,complete:boolean):string {
  const entities:Record<string,Object>[]=[],events:Record<string,Object>[]=[],facts:Record<string,Object>[]=[]
  const entityNames=[...input.known.entities.map((e)=>e.name),...rows.filter((r)=>r.section==='entity').map((r)=>r.fields['name'])]
  for(const e of input.known.entities){entityNames.push(...e.aliases)}
  for(const row of rows){if(row.section==='entity'){entityNames.push(...analysisList(row.fields['aliases']??''))}}
  const eventNames=[...input.known.events.map((e)=>e.title),...rows.filter((r)=>r.section==='event').map((r)=>r.fields['title'])]
  for(const row of rows){
    const item:Record<string,Object>={}
    for(const field of canonRecoveryFields(row.section)){
      const value=row.fields[field.key]??''
      if(field.key==='evidence'){
        // Use the same citation gateway as automatic reception. Converting a
        // range/comment with Number() here would make the manual escape path fail too.
        if(value.trim()){item[field.key]=value};continue
      }
      if(field.key==='aliases'){item[field.key]=analysisList(value);continue}
      if(field.key==='after'||field.key==='participants'){
        item[field.key]=analysisReferenceList(value,field.key==='after'?eventNames:entityNames);continue
      }
      item[field.key]=value
    }
    if(row.section==='entity'){entities.push(item)}else if(row.section==='event'){events.push(item)}else{facts.push(item)}
  }
  const root:Record<string,Object>={};root['version']='canon-v1';root['complete']=complete;root['entities']=entities;root['events']=events;root['facts']=facts
  return JSON.stringify(root)
}
/** An explicit one-range retry does not depend on a full-book estimate or unrelated batch fields. */
export function canonReplacementOptions(tokens:string,timeout:string,characters:number):CanonJobOptions {
  if(!/^\d+$/.test(tokens)||!/^\d+$/.test(timeout)){throw new Error('请填写有效的整理输出预算和等待时间')}
  const options=new CanonJobOptions();options.tokens=Number(tokens);options.timeout=Number(timeout)
  options.characters=Math.max(256,Math.min(48000,characters));options.batches=1;options.maxRequests=1
  validateCanonJobOptions(options);return options
}
