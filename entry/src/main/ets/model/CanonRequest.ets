import { CanonInput,CanonKnownFact } from './CanonKnowledge'
import { canonDistinctAlias } from './CanonContext'

const CANON_REUSE_INSTRUCTION:string='本段再次证明某条known.facts的资料且内容、归属、起止未变时，可用【属性】条目只写“复用：该版本的K编号”和本段出处，工具还原全文；不因旧资料存在就复用，有变化仍写普通条目。K编号不是出处。'

/** A shortcut is optional metadata, never a size limit on the saved fact. */
function canonReusableValue(value:string):boolean{return value.length>CANON_REUSE_INSTRUCTION.length+32}
export function canonReuseInstruction(input:CanonInput):string{
  return input.known.facts.some((fact)=>canonReusableValue(fact.value))?CANON_REUSE_INSTRUCTION:''
}

function canonBareRelation(fact:CanonKnownFact):boolean{
  return fact.kind==='relation'&&fact.basis==='explicit'&&fact.evidenceScope==='direct'&&
    fact.value===''&&fact.event===''&&fact.until===''&&fact.knower===''
}

function canonFactGroupKey(fact:CanonKnownFact):string {
  return JSON.stringify([fact.subject,fact.predicate,fact.object,fact.kind,fact.basis,fact.knower])
}

function canonRelationKey(subject:string,predicate:string,object:string):string{return JSON.stringify([subject,predicate,object])}

class CanonRequestVersion {
  fact:CanonKnownFact;reference:string
  constructor(fact:CanonKnownFact,reference:string){this.fact=fact;this.reference=reference}
}

function canonFactWire(fact:CanonKnownFact,reference:string,grouped:boolean=false):Record<string,Object> {
  const row:Record<string,Object>={};row['subject']=fact.subject;row['predicate']=fact.predicate;row['kind']=fact.kind;row['basis']=fact.basis
  if(reference&&canonReusableValue(fact.value)){row['ref']=reference}
  if(fact.object){row['object']=fact.object};if(fact.knower){row['knower']=fact.knower}
  if(!grouped){
    row['value']=fact.value;if(fact.event){row['event']=fact.event};if(fact.until){row['until']=fact.until}
    if(fact.evidenceScope!=='direct'){row['evidenceScope']=fact.evidenceScope}
  }
  return row
}

function canonFactVersion(fact:CanonKnownFact,reference:string):Record<string,Object> {
  const row:Record<string,Object>={};if(fact.value){row['value']=fact.value};if(fact.event){row['event']=fact.event};if(fact.until){row['until']=fact.until}
  if(canonReusableValue(fact.value)){row['ref']=reference}
  if(fact.evidenceScope!=='direct'){row['evidenceScope']=fact.evidenceScope};return row
}

/** Local-only accounting for the layered request. Never serialized into the AI payload. */
export class CanonRequestBreakdown {
  sourceCharacters:number=0;previousCharacters:number=0;entityCharacters:number=0;eventCharacters:number=0
  factCharacters:number=0;linkCharacters:number=0;knownCharacters:number=0;totalCharacters:number=0
  entityCount:number=0;eventCount:number=0;factCount:number=0;linkCount:number=0
}

export function canonRequestBreakdown(input:CanonInput):CanonRequestBreakdown {
  const result=new CanonRequestBreakdown()
  const payload=JSON.parse(canonRequestText(input)) as Record<string,Object>
  const known=payload['known'] as Record<string,Object>
  const entities=known['entities'] as Object[],events=known['events'] as Object[],facts=known['facts'] as Object[],links=known['links'] as Object[]
  result.sourceCharacters=input.text.length;result.previousCharacters=input.previous.text.length
  result.entityCount=entities.length;result.eventCount=events.length;result.factCount=facts.length;result.linkCount=links.length
  result.entityCharacters=JSON.stringify(entities).length;result.eventCharacters=JSON.stringify(events).length
  result.factCharacters=JSON.stringify(facts).length;result.linkCharacters=JSON.stringify(links).length
  result.knownCharacters=JSON.stringify(known).length;result.totalCharacters=JSON.stringify(payload).length
  return result
}

/** Preserve selected identities, time versions and full values; avoid duplicate representations. */
export function canonRequestText(input:CanonInput):string{
  const context=(input.previous.text+'\n'+input.text).toLowerCase()
  const entities:Record<string,Object>[]=input.known.entities.map((e)=>{
    const row:Record<string,Object>={};row['ref']=e.ref;row['type']=e.type;row['name']=e.name
    // Only aliases actually used in this source context help identify a name.
    // Kinship titles/pronouns are contextual roles, never global identity keys.
    // Old paragraph numbers belong to another batch and cannot cite these spans.
    const aliases=Array.from(new Set<string>(e.aliases.filter((alias:string)=>alias!==e.name&&canonDistinctAlias(alias)&&context.includes(alias.toLowerCase()))))
    if(aliases.length){row['aliases']=aliases};return row
  })
  const events:Record<string,Object>[]=input.known.events.map((e)=>{
    const row:Record<string,Object>={};row['ref']=e.ref;row['title']=e.title;row['timeline']=e.timeline;row['sourceMode']=e.mode
    if(e.after.length){row['after']=e.after};if(e.participants.length){row['participants']=e.participants}
    if(e.location){row['location']=e.location};if(e.locations?.length){row['locations']=e.locations}
    return row
  })
  // A static, empty-body explicit relation is already fully represented by its
  // directed link. Temporal relations and every nonempty value stay in facts.
  const linkKeys=new Set<string>(input.known.links.map((link)=>canonRelationKey(link.subject,link.predicate,link.object)))
  const bareKeys=new Set<string>(),describedKeys=new Set<string>(),groups=new Map<string,CanonRequestVersion[]>()
  input.known.facts.forEach((fact,index)=>{
    const relation=canonRelationKey(fact.subject,fact.predicate,fact.object),bare=canonBareRelation(fact)
    if(bare){bareKeys.add(relation)}
    else if(fact.kind==='relation'&&fact.basis==='explicit'&&fact.evidenceScope==='direct'){describedKeys.add(relation)}
    if(bare&&linkKeys.has(relation)){return}
    const key=canonFactGroupKey(fact),rows=groups.get(key)??[]
    rows.push(new CanonRequestVersion(fact,`K${index+1}`));groups.set(key,rows)
  })
  const facts:Record<string,Object>[]=Array.from(groups.values()).map((rows:CanonRequestVersion[])=>{
    const grouped=rows.length>1,row=canonFactWire(rows[0].fact,grouped?'':rows[0].reference,grouped)
    // Common fields occur once. Every complete version, including the first,
    // occurs exactly once in versions; never resend a display copy above it.
    if(grouped){row['versions']=rows.map((version:CanonRequestVersion)=>canonFactVersion(version.fact,version.reference))}
    return row
  })
  // A full explicit relation already contains this direction/predicate/object,
  // along with its time scope. Keep links for relations absent from the fact selection.
  const links=input.known.links.filter((link)=>{
    const key=canonRelationKey(link.subject,link.predicate,link.object);return bareKeys.has(key)||!describedKeys.has(key)
  })
  const known:Record<string,Object>={};known['entities']=entities;known['events']=events;known['facts']=facts;known['links']=links
  if(links.length){known['linkTimeScope']='unlocated'}
  const spans:Record<string,Object>[]=input.spans.map((s)=>{const row:Record<string,Object>={};row['id']=s.id;row['text']=s.text;return row})
  const previous:Record<string,Object>={};previous['text']=input.previous.text
  const root:Record<string,Object>={};root['spans']=spans;root['known']=known;root['previous']=previous
  return JSON.stringify(root)
}
