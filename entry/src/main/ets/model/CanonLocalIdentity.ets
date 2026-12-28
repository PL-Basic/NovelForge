import { CanonInput,CanonEntity,CanonPlan,canonReferenceParts } from './CanonKnowledge'
import { canonDistinctAlias } from './CanonContext'

/** Direct mentions and reused semantic citations. No new identities, traits or role inference. */
export class CanonLocalMention {
  ref:string=''
  evidence:number[]=[]
}

export function canonIdentityTerms(input:CanonInput):string[] {
  return Array.from(new Set<string>(input.known.entities.flatMap((entity)=>[entity.name,...entity.aliases])
    .filter((name)=>canonDistinctAlias(name))))
}

function identityPattern(name:string):string {
  let result=''
  for(let i=0;i<name.length;i++){
    result+=name[i].replace(/[.*+?^\x24{}()|[\]\\]/g,'\\$&')
    // TXT line wrapping can split an explicit Chinese name. Match only whitespace,
    // retain original offsets, and never join across intervening prose.
    if(/[\u3400-\u9fff]/.test(name[i])&&i+1<name.length&&/[\u3400-\u9fff]/.test(name[i+1])){
      result+='[\\t\\r\\n ]*'
    }
  }
  return result
}

/** The store supplies current, source-scoped candidates, including conflicting names/aliases. */
export function canonKnownMentions(input:CanonInput,directory:CanonEntity[]=input.known.entities,plan?:CanonPlan):CanonLocalMention[] {
  const allowed=new Set<string>(input.known.entities.map((entity)=>entity.ref))
  const names=new Map<string,string[]>(),aliases=new Map<string,string[]>()
  const add=(map:Map<string,string[]>,name:string,ref:string):void=>{
    if(!canonDistinctAlias(name)){return}
    const refs=map.get(name)??[]
    if(!refs.includes(ref)){refs.push(ref)}
    map.set(name,refs)
  }
  for(const entity of directory){
    add(names,entity.name,entity.ref)
    for(const alias of entity.aliases){add(aliases,alias,entity.ref)}
  }
  const tokens=Array.from(new Set<string>([...Array.from(names.keys()),...Array.from(aliases.keys())])).sort((a,b)=>b.length-a.length)
  const pattern=new RegExp(tokens.length?tokens.map((token)=>identityPattern(token)).join('|'):'(?!)','g')
  // Spans must be exact parts of this input, never previous context or directory evidence.
  const spans=input.spans.filter((span)=>span.start>=input.start&&span.end<=input.end&&span.end-span.start===span.text.length&&
    input.text.substring(span.start-input.start,span.end-input.start)===span.text)
  const found=new Map<string,Set<number>>()
  let match=pattern.exec(input.text)
  while(match!==null){
    const token=match[0],left=input.text[match.index-1]??'',right=input.text[match.index+token.length]??''
    // A longer known name consumes its full match; Ann cannot match Anna, nor can
    // an ASCII name match inside an unrelated word. Chinese prose has no spaces.
    const boundary=(!/^[A-Za-z0-9_]/.test(token)||!/[A-Za-z0-9_]/.test(left))&&
      (!/[A-Za-z0-9_]$/.test(token)||!/[A-Za-z0-9_]/.test(right))
    const key=names.has(token)||aliases.has(token)?token:token.replace(/[\t\r\n ]/g,'')
    const refs=names.get(key)??aliases.get(key)??[]
    if(boundary&&refs.length===1&&allowed.has(refs[0])){
      const evidence=found.get(refs[0])??new Set<number>(),start=input.start+match.index,end=start+token.length
      for(const span of spans){if(span.start<end&&span.end>start){evidence.add(span.id)}}
      if(evidence.size){found.set(refs[0],evidence)}
    }
    match=pattern.exec(input.text)
  }
  if(plan!==undefined){
    const available=new Set<string>(directory.map((entity)=>entity.ref))
    const record=(ref:string,evidence:number[]):void=>{
      if(!allowed.has(ref)||!available.has(ref)){return}
      const ids=found.get(ref)??new Set<number>()
      for(const id of evidence){if(spans.some((span)=>span.id===id)){ids.add(id)}}
      if(ids.size){found.set(ref,ids)}
    }
    // Reuse only identities and precise citations already resolved by the semantic
    // model. This does not interpret a pronoun or manufacture a fact/time boundary.
    for(const fact of plan.facts){
      if(fact.evidenceScope!=='direct'){continue}
      for(const ref of [fact.subject,fact.object,fact.knower]){record(ref,fact.evidence)}
    }
    for(const event of plan.events){
      for(const ref of [...event.participants,...canonReferenceParts(event.location,directory),...(event.locations??[])]){
        record(ref,event.evidence)
      }
    }
  }
  return Array.from(found.entries()).map((entry)=>{
    const mention=new CanonLocalMention();mention.ref=entry[0];mention.evidence=Array.from(entry[1]);return mention
  })
}
