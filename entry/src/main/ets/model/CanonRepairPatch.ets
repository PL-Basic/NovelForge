import { CanonSavedResponse,CanonRepairProblem,receiveCanonPlan } from './CanonKnowledge'
import { CanonFormatRule,CanonRuleSection,readCanonResponse,canonRepairFields } from './CanonResponse'
import { analysisBody,analysisBoolean,analysisField,labeledAnalysis,AnalysisEntry } from './LabeledAnalysis'
import { canonTextResponse,CanonTextEntity,CanonTextEvent,CanonTextReferences } from './CanonTextResponse'
import { canonRepairProblems } from './CanonRecovery'

export class CanonPatchTarget {
  id:string='';section:CanonRuleSection='fact';index:number=0;fields:string[]=[]
  row:Record<string,Object>={};problems:CanonRepairProblem[]=[]
}
export class CanonPatchTask {
  mode:'patch'|'supplement'|'rebuild'='rebuild';targets:CanonPatchTarget[]=[]
  root:Record<string,Object>|undefined=undefined
}
export class CanonPatchResult {
  raw:string='';changed:number=0;notes:string[]=[];mode:string='patch'
}
interface PatchEdit { target:string;fields:Record<string,Object> }
interface PatchSpan { id:number;text:string }
interface PatchEntityRef { ref:string;name:string;type:string;aliases:string[] }
interface PatchEventRef { ref:string;title:string;timeline:string;after:string[] }
function key(section:string):string{return section==='entity'?'entities':section==='event'?'events':'facts'}
function rows(root:Record<string,Object>,section:string):Record<string,Object>[] {return root[key(section)] as Record<string,Object>[]}
function copy(value:Record<string,Object>):Record<string,Object>{return JSON.parse(JSON.stringify(value)) as Record<string,Object>}

export function canonPatchTask(saved:CanonSavedResponse,rules:CanonFormatRule[]=saved.formatRules):CanonPatchTask {
  const task=new CanonPatchTask()
  try{task.root=readCanonResponse(saved.raw,rules,saved.input.known,saved.input)}catch(_){return task}
  let problems=saved.problems
  if(problems.length===0){
    try{problems=canonRepairProblems(saved.raw,saved.input,receiveCanonPlan(saved.raw,saved.input,rules).issues,rules)}catch(_){return task}
  }
  task.mode=task.root['complete']===true?'patch':'supplement'
  for(const problem of problems){
    if(problem.section==='root'){if(problem.field==='complete'){task.mode='supplement'};continue}
    const row=rows(task.root,problem.section)?.[problem.index]
    if(row===undefined){task.mode='rebuild';return task}
    const id=`${problem.section}:${problem.index}`;let target=task.targets.find((v)=>v.id===id)
    if(target===undefined){target=new CanonPatchTarget();target.id=id;target.section=problem.section as CanonRuleSection
      target.index=problem.index;target.row=row;task.targets.push(target)}
    if(!target.fields.includes(problem.field)){target.fields.push(problem.field)};target.problems.push(problem)
    // A complete value is also a valid repair for a source-copy reference. No regeneration of other fields is needed.
    if(problem.section==='fact'&&problem.field==='valueSource'&&!target.fields.includes('value')){target.fields.push('value')}
  }
  return task
}

/** 仅给修复所需的本段、身份目录和问题条目；不再重发无关历史属性正文。 */
export function canonPatchPayload(saved:CanonSavedResponse,task:CanonPatchTask):Record<string,Object> {
  const payload:Record<string,Object>={},root=task.root!
  const source:Record<string,Object>={};source['spans']=saved.input.spans.map((s):PatchSpan=>({id:s.id,text:s.text}));source['previous']=saved.input.previous.text
  const linked=rows(root,'fact').map((row)=>['subject','object','event','until','knower'].map((field)=>row[field]))
  const localEntities=rows(root,'entity'),localEvents=rows(root,'event')
  const probe=JSON.stringify(task.targets.map((v)=>v.row))+JSON.stringify(linked)+JSON.stringify(localEntities)+JSON.stringify(localEvents)+saved.input.text+saved.input.previous.text
  const entities=saved.input.known.entities.filter((e)=>probe.includes(e.ref)||probe.includes(e.name)||e.aliases.some((name)=>!!name&&probe.includes(name)))
  const events=saved.input.known.events.filter((e)=>probe.includes(e.ref)||probe.includes(e.title))
  // 补正里出现的已有起止事件与前置链一并提供，避免目录裁剪造成悬空引用。
  const needed=new Set<string>(events.flatMap((e)=>e.after));let again=true
  while(again){again=false;for(const event of saved.input.known.events){if(needed.has(event.ref)&&!events.includes(event)){events.push(event);event.after.forEach((ref)=>needed.add(ref));again=true}}}
  for(const event of events){for(const ref of [...event.participants,event.location]){
    const entity=saved.input.known.entities.find((e)=>e.ref===ref);if(entity!==undefined&&!entities.includes(entity)){entities.push(entity)}
  }}
  const references:Record<string,Object>={}
  references['entities']=[...entities.map((e):PatchEntityRef=>({ref:e.ref,name:e.name,type:e.type,aliases:e.aliases})),...localEntities]
  references['events']=[...events.map((e):PatchEventRef=>({ref:e.ref,title:e.title,timeline:e.timeline,after:e.after})),...localEvents]
  payload['source']=source;payload['references']=references;payload['targets']=task.targets
  payload['mode']=task.mode;payload['index_base']=0
  const diagnostic:Record<string,Object>={};diagnostic['reason']=saved.issue;diagnostic['field']=saved.issueField
  diagnostic['value']=saved.issueValue;diagnostic['remaining']=saved.remainingIssues;diagnostic['problems']=saved.problems
  diagnostic['available_evidence']=saved.input.spans.map((s)=>s.id);diagnostic['index_base']=0;payload['diagnostic']=diagnostic
  if(task.mode==='supplement'){payload['already_saved']=root}
  return payload
}

function sectionOf(entry:AnalysisEntry):CanonRuleSection {
  return entry.kind==='事件'?'event':['对象','人物','地点','组织','物品','能力','世界'].includes(entry.kind)?'entity':'fact'
}
function entryText(entry:AnalysisEntry):string {
  return `【${entry.kind}】\n`+Object.keys(entry.fields).map((field)=>`${field}：\n\`\`\`text\n${entry.fields[field]}\n\`\`\``).join('\n')
}
function equivalent(a:Object|undefined,b:Object|undefined,field:string):boolean {
  if(a===undefined||a===null||a===''){a=['aliases','after','participants','evidence'].includes(field)?[]:''}
  if(b===undefined||b===null||b===''){b=['aliases','after','participants','evidence'].includes(field)?[]:''}
  return JSON.stringify(a)===JSON.stringify(b)
}
function sameFact(a:Record<string,Object>,b:Record<string,Object>):boolean {
  return ['subject','predicate','object','event','until','kind','basis','knower'].every((f)=>equivalent(a[f],b[f],f))
}
function sameEntry(section:string,a:Record<string,Object>,b:Record<string,Object>):boolean {
  if(section==='fact'){return sameFact(a,b)}
  if(a['ref']===b['ref']){return true}
  return section==='entity'?a['name']===b['name']&&a['type']===b['type']:a['title']===b['title']&&a['timeline']===b['timeline']
}

/** 完整旧式回复也只取其对应错误字段，不能借补正重写正确条目。 */
export function mergeCanonRepair(saved:CanonSavedResponse,reply:string,rules:CanonFormatRule[]=saved.formatRules):CanonPatchResult {
  const task=canonPatchTask(saved,rules),result=new CanonPatchResult();result.mode=task.mode
  if(task.mode==='rebuild'||task.root===undefined){result.raw=reply;return result}
  const base=copy(task.root),edits:PatchEdit[]=[],additions:Record<string,Object>={}
  additions['entities']=[];additions['events']=[];additions['facts']=[]
  let completed:boolean|undefined=undefined,full:Record<string,Object>|undefined=undefined
  const text=analysisBody(reply);let envelope:Record<string,Object>|undefined=undefined
  try{const first=text.indexOf('{'),last=text.lastIndexOf('}');if(first>=0&&last>=first){envelope=JSON.parse(text.substring(first,last+1)) as Record<string,Object>}}catch(_){ }
  const changes=envelope?.['repairs']??envelope?.['修复']
  if(Array.isArray(changes)){
    for(const value of changes as Record<string,Object>[]){
      const id=value['target']??value['条目'],fields=value['fields']??value['字段']
      if(typeof id==='string'&&fields!==null&&typeof fields==='object'&&!Array.isArray(fields)){edits.push({target:id,fields:fields as Record<string,Object>})}
    }
    const extra=envelope?.['additions'] as Record<string,Object>|undefined
    for(const section of ['entity','event','fact']){const value=extra?.[key(section)];if(Array.isArray(value)){additions[key(section)]=value}}
    if(typeof envelope?.['complete']==='boolean'){completed=envelope['complete'] as boolean}
  }else{
    const entries=labeledAnalysis(reply,['target','条目','说明','备注','known','Known','note','notes','原文内容','valueSource','复用','reuse'],true),extra:AnalysisEntry[]=[]
    for(const entry of entries){
      if(entry.kind==='整理'){const value=analysisField(entry,['完成','complete']);if(value){completed=analysisBoolean(value)};continue}
      const section=sectionOf(entry),hint=analysisField(entry,['target','条目'],entry.hint).trim()
      if(/^(?:entity|event|fact):\d+$/.test(hint)){edits.push({target:hint,fields:entry.fields as Record<string,Object>})}
      else if(hint==='新增'||hint==='new'){extra.push(entry)}
    }
    if(extra.length>0){
      const known:CanonTextReferences={entities:[...saved.input.known.entities,...localEntities(base)],events:[...saved.input.known.events,...localEvents(base)]}
      const parsed=canonTextResponse(extra.map((e)=>entryText(e)).join('\n'),known,rules)
      if(parsed!==undefined){for(const section of ['entity','event','fact']){additions[key(section)]=parsed[key(section)]}}
    }
    if(edits.length===0&&extra.length===0){
      try{full=readCanonResponse(reply,rules,saved.input.known,saved.input)}catch(_){ }
      if(full!==undefined){
        for(const target of task.targets){
          const candidates=rows(full,target.section),identity=target.section==='fact'?['subject','predicate','value','object','event','until','kind','basis','knower']:['ref','name','title','type','timeline']
          let matches=candidates.filter((row)=>identity.filter((f)=>!target.fields.includes(f)).every((f)=>equivalent(row[f],target.row[f],f)))
          if(matches.length===0&&candidates.length===1&&rows(base,target.section).length===1){matches=[candidates[0]]}
          if(matches.length===1){edits.push({target:target.id,fields:matches[0]})}
        }
        if(task.mode==='supplement'){
          for(const section of ['entity','event','fact']){additions[key(section)]=rows(full,section).filter((row)=>!rows(base,section).some((old)=>sameEntry(section,row,old)))}
          completed=full['complete']===true
        }
      }
    }
  }
  const seen=new Set<string>()
  for(const edit of edits){
    const target=task.targets.find((v)=>v.id===edit.target)
    if(target===undefined){result.notes.push(`未改动非问题条目 ${edit.target}`);continue}
    if(seen.has(edit.target)){throw new Error(`条目 ${edit.target} 有多份修订，请在待补页核对已归档返回`)};seen.add(edit.target)
    const fields=canonRepairFields(target.section,edit.fields,rules),row=rows(base,target.section)[target.index]
    for(const field of target.fields){if(Object.keys(fields).includes(field)&&!equivalent(row[field],fields[field],field)){row[field]=fields[field];result.changed++}}
    const ignored=Object.keys(fields).filter((field)=>!target.fields.includes(field)&&!['target','条目'].includes(field))
    if(ignored.length){result.notes.push(`条目 ${target.id} 的其他字段保持原值：${ignored.join('、')}`)}
  }
  for(const section of ['entity','event','fact']){
    for(const row of rows(additions,section)){
      const current=rows(base,section)
      if(current.some((old)=>section==='fact'?sameFact(old,row)&&equivalent(old['value'],row['value'],'value'):old['ref']===row['ref'])){continue}
      current.push(row);result.changed++
    }
  }
  if(task.mode==='supplement'&&completed!==undefined&&base['complete']!==completed){base['complete']=completed;result.changed++}
  if(result.changed===0){result.notes.push('本次返回未修改指定问题，已保留原资料与模型原始返回')}
  result.raw=JSON.stringify(base);return result
}
// 这些结构由同一接收器生成，类型转换不改写身份及正文。
function localEntities(root:Record<string,Object>):CanonTextEntity[]{return rows(root,'entity').map((e):CanonTextEntity=>({ref:e['ref'] as string,name:e['name'] as string,type:e['type'] as string,aliases:(e['aliases']??[]) as string[]}))}
function localEvents(root:Record<string,Object>):CanonTextEvent[]{return rows(root,'event').map((e):CanonTextEvent=>({ref:e['ref'] as string,title:e['title'] as string,timeline:e['timeline'] as string}))}
