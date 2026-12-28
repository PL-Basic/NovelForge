import { AnalysisEntry, analysisField, analysisList, analysisEnum, analysisBoolean, labeledAnalysis } from './LabeledAnalysis'
import { AutoMemoryPlan, AutoMemoryTurn, AutoMemoryChange, AutoMemoryTime, AutoMemoryMessage, AutoMemoryEntity, NarrativeTurnMode } from './AutomaticNarrativeMemory'

/** The diagnostic stays with the archived entry; a valid manual correction is still accepted. */
export class AutoMemoryTextChange extends AutoMemoryChange { formatIssue?:string }
const TURN_MODES:string[][]=[['advance','推进','实际推进'],['recall','回忆'],['forecast','未来','预测','假设'],['question','提问','讨论','问句'],['correction','更正','纠正'],['uncertain','不确定','未知']]
const FACT_MODES:string[][]=[['current','当前'],['past','过去','回忆'],['future','未来'],['uncertain','不确定','未知']]
const BASES:string[][]=[['explicit','明确','明示'],['inferred','推断'],['belief','观点','猜测','认知','传闻']]

/** Read semantic entries, allocate protocol defaults locally, and resolve only scoped unique names. */
export function autoMemoryTextResponse(raw:string,messages:AutoMemoryMessage[],entities:AutoMemoryEntity[]):AutoMemoryPlan {
  const entries=labeledAnalysis(raw),plan=new AutoMemoryPlan()
  let turn:AutoMemoryTurn|undefined
  const get=(e:AnalysisEntry,names:string[],fallback:string=''):string=>analysisField(e,names,fallback)
  const identity=(value:string):number=>{
    const text=value.trim()
    if(/^\d+$/.test(text)){return Number(text)}
    const found=entities.filter((e:AutoMemoryEntity)=>e.name===text)
    if(found.length===1){return found[0].id}
    throw new Error(found.length>1?`“${text}”对应多个本会话对象，需要选择编号`:`“${text}”未匹配本会话对象，请核对人物或编号`)
  }
  for(const entry of entries){
    if(['消息','回合'].includes(entry.kind)){
      turn=new AutoMemoryTurn()
      const id=get(entry,['消息ID','消息编号','messageId','消息','编号','ID','id'],entry.hint)
      turn.messageId=id?Number(id):(messages.length===1?messages[0].id:0)
      turn.mode=analysisEnum(get(entry,['模式','mode'],'uncertain'),TURN_MODES) as NarrativeTurnMode
      turn.timeQuote=get(entry,['时间原句','timeQuote'])
      turn.anchorPassageId=Number(get(entry,['原作锚点','anchorPassageId'],'0'))
      const label=get(entry,['时点名称','时点标签','标签','label']),node=get(entry,['时点ID','nodeId']),relation=get(entry,['时点关系','relation'])
      if(label||node||relation){
        const time=new AutoMemoryTime();time.label=label;time.nodeId=Number(node||'0')
        time.relation=analysisEnum(relation||'after',[['at','位于','当前节点','同一事件'],['after','之后'],['before','之前'],['unplaced','未定位']]) as 'at'|'after'|'before'|'unplaced'
        turn.time=time
      }
      plan.turns.push(turn);continue
    }
    if(!['资料','属性','关系','经历','知情','事实'].includes(entry.kind)){throw new Error(`“${entry.kind}”不属于游玩线资料，原返回已保留`)}
    if(turn===undefined){
      if(messages.length!==1){throw new Error('多条消息的资料需要注明所属消息，原返回已保留')}
      turn=new AutoMemoryTurn();turn.messageId=messages[0].id;plan.turns.push(turn)
    }
    const subjects=get(entry,['人物','主体','对象','对象ID','主体ID','subjectId','subject'])
    // Exact names take precedence; otherwise an explicitly enumerated subject list is one observation per named subject.
    const names=entities.some((e)=>e.name===subjects.trim())?[subjects]:analysisList(subjects)
    for(const name of names.length?names:['']){
    const change=new AutoMemoryTextChange()
    // Keep other readable fields even when an identity needs manual clarification.
    change.attribute=get(entry,['属性','attribute','predicate'],entry.kind==='关系'?'关系':entry.kind==='经历'?'经历':entry.kind==='知情'?'知情':'')
    change.value=get(entry,['内容','值','当前值','value']);change.quote=get(entry,['原句','quote','出处','引用'])
    const facet=get(entry,['维度','facet']);if(facet){change.facet=facet}
    try{
      change.subjectId=identity(name)
      change.mode=analysisEnum(get(entry,['时态','状态模式','mode'],'uncertain'),FACT_MODES) as 'current'|'past'|'future'|'uncertain'
      change.basis=analysisEnum(get(entry,['依据','basis'],'explicit'),BASES) as 'explicit'|'inferred'|'belief'
      const knower=get(entry,['知情人','knower','knowerId']);change.knowerId=knower?identity(knower):0
      const target=get(entry,['目标人物','目标ID','目标','客体','targetId','object']);if(target){change.targetId=identity(target)}
      const related=get(entry,['关联人物','关联对象','relatedIds'])
      if(related){
        change.relatedIds=[];change.relatedLabels=[]
        for(const label of analysisList(related)){
          // Optional named associations are useful search labels even before they have an object ID.
          // Numeric IDs still go through identity validation; never grant access or invent an object from a label.
          if(/^\d+$/.test(label)||entities.filter((e)=>e.name===label).length===1){change.relatedIds.push(identity(label))}
          else{change.relatedLabels.push(label)}
        }
        change.relatedIds=Array.from(new Set<number>(change.relatedIds));change.relatedLabels=Array.from(new Set<string>(change.relatedLabels))
      }
      const effective=get(entry,['生效节点','effectiveNodeId']);if(effective){change.effectiveNodeId=Number(effective)}
      const read=get(entry,['阅读原作','readOriginal']);if(read){change.readOriginal=analysisBoolean(read)}
      const start=get(entry,['位置','start']);if(start){change.start=Number(start)}
    }catch(error){
      change.subjectId=-1;change.formatIssue=error instanceof Error?error.message:'资料对象需要核对'
    }
    turn.changes.push(change)
    }
  }
  if(!plan.turns.length){throw new Error('未识别到消息或资料条目，原返回已保留供本地修改')}
  return plan
}
