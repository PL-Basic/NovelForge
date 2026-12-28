import { analysisCitation } from './LabeledAnalysis'
import { CanonSourceSpan, CanonSourceText } from './CanonSourceValue'
import { CanonTextEntity, CanonTextReferences } from './CanonTextResponse'

/** Expand a merged attribute only when the response and cited source agree on the transition. */
export function splitCanonAttributeVersions(root:Record<string,Object>,source:CanonSourceText|undefined,known:CanonTextReferences|undefined,notes:string[]):void {
  if(source===undefined){return}
  const passages=new Map<number,CanonSourceSpan>()
  for(const span of source.spans){passages.set(span.id,span)}
  const ids=Array.from(passages.keys())
  const citations=(raw:Object|undefined):number[]=>{
    if(typeof raw!=='string'&&!Array.isArray(raw)){return []}
    const notation=typeof raw==='string'?raw:JSON.stringify(raw)
    if(/前文|上文|前一段|前段|previous/i.test(notation)){return []}
    const refs=analysisCitation(notation,ids).values
    return refs.every((id)=>typeof id==='number'&&passages.has(id))?refs as number[]:[]
  }
  const names=new Map<string,Set<string>>()
  const directory=[...(known?.entities??[]),...(root['entities'] as CanonTextEntity[])]
  for(const entry of directory){
    if(!entry||typeof entry.name!=='string'||typeof entry.ref!=='string'){continue}
    const refs=names.get(entry.name)??new Set<string>()
    refs.add(entry.ref)
    names.set(entry.name,refs)
  }
  const belongs=(event:Record<string,Object>,subject:string):boolean=>{
    if(!Array.isArray(event['participants'])){return false}
    return (event['participants'] as string[]).some((participant)=>{
      if(participant===subject){return true}
      const refs=names.get(participant)
      return refs!==undefined&&refs.size===1&&refs.has(subject)
    })
  }
  const positions=new Map<string,Record<string,Object>>()
  const successors=new Map<string,Record<string,Object>[]>()
  for(const event of root['events'] as Record<string,Object>[]){
    if(!event||typeof event['ref']!=='string'||!Array.isArray(event['after'])){continue}
    positions.set(event['ref'] as string,event)
    for(const parent of event['after'] as string[]){
      const following=successors.get(parent)??[]
      following.push(event)
      successors.set(parent,following)
    }
  }
  root['facts']=(root['facts'] as Record<string,Object>[]).flatMap((fact:Record<string,Object>):Record<string,Object>[]=>{
    if(!fact||fact['kind']!=='attribute'||fact['basis']!=='explicit'||(fact['until']!==undefined&&fact['until']!=='')||
      typeof fact['event']!=='string'||typeof fact['subject']!=='string'||typeof fact['value']!=='string'){return [fact]}
    const value=fact['value'] as string
    const transition=/；\s*(?:事后|后来|此后|随后|之后)(?=[\s，、：:]|[\u3400-\u9fff])/gu
    const first=transition.exec(value)
    if(first===null||transition.exec(value)!==null){return [fact]}
    const separator=first.index
    const earlier=value.substring(0,separator),later=value.substring(separator+1)
    if(!earlier.trim()||earlier.lastIndexOf('“')>earlier.lastIndexOf('”')||earlier.lastIndexOf('「')>earlier.lastIndexOf('」')){return [fact]}
    const start=positions.get(fact['event'] as string)
    if(start===undefined||!belongs(start,fact['subject'] as string)){return [fact]}
    const evidence=citations(fact['evidence']),initial=new Set<number>(citations(start['evidence']))
    const split:Record<string,Object>[][]=[]
    for(const next of successors.get(fact['event'] as string)??[]){
      if(next['timeline']!==start['timeline']||next['mode']!==start['mode']||!belongs(next,fact['subject'] as string)){continue}
      const nextEvidence=citations(next['evidence'])
      if(nextEvidence.length===0){continue}
      const nextStart=Math.min(...nextEvidence.map((id)=>passages.get(id)!.start))
      const before=evidence.filter((id)=>passages.get(id)!.start<nextStart)
      const after=evidence.filter((id)=>passages.get(id)!.start>=nextStart)
      if(!before.some((id)=>initial.has(id))||before.some((id)=>supportsLaterText(later,passages.get(id)!.text))||
        !after.some((id)=>nextEvidence.includes(id)&&supportsLaterText(later,passages.get(id)!.text))){continue}
      const earlyFact:Record<string,Object>={}
      const lateFact:Record<string,Object>={}
      for(const key of Object.keys(fact)){
        earlyFact[key]=fact[key]
        lateFact[key]=fact[key]
      }
      earlyFact['value']=earlier
      earlyFact['evidence']=before
      lateFact['value']=later
      lateFact['evidence']=after
      lateFact['event']=next['ref']
      split.push([earlyFact,lateFact])
    }
    if(split.length!==1){return [fact]}
    notes.push(`资料“${fact['predicate']}”按照明确的前后变化、关联事件及原文分为两个时间版本`)
    return split[0]
  })
}

/** Require two separate literal phrases in one cited passage to corroborate the later clause. */
function supportsLaterText(value:string,passage:string):boolean {
  const phrases=new Set<string>()
  for(const group of passage.match(/[\u3400-\u9fff]{4,}/gu)??[]){
    for(let start=0;start+4<=group.length;start++){phrases.add(group.substring(start,start+4))}
  }
  const matches=new Set<string>()
  for(const group of value.match(/[\u3400-\u9fff]{4,}/gu)??[]){
    for(let start=0;start+4<=group.length;start++){
      const phrase=group.substring(start,start+4)
      if(!phrases.has(phrase)){continue}
      matches.add(phrase)
      if(matches.size>=2){return true}
      start+=3
    }
  }
  return false
}
