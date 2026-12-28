import { analysisCitation } from './LabeledAnalysis'

export interface CanonSourceSpan { id:number;start:number;end:number;text:string }
export interface CanonSourceText { start:number;end:number;text:string;spans:CanonSourceSpan[] }

/** Copy only explicitly selected text from the archived request, never from a directory or another source. */
export function canonSourceValues(root:Record<string,Object>,source:CanonSourceText|undefined,notes:string[]):void {
  const spans=new Map<number,CanonSourceSpan>()
  const ambiguous=new Set<number>()
  for(const span of source?.spans??[]){
    if(spans.has(span.id)){ambiguous.add(span.id)}
    spans.set(span.id,span)
  }
  root['facts']=(root['facts'] as Record<string,Object>[]).map((row:Record<string,Object>)=>{
    if(row===null||typeof row!=='object'||Array.isArray(row)||row['valueSource']===undefined){return row}
    const clean=():Record<string,Object>=>{
      const result:Record<string,Object>={}
      for(const key of Object.keys(row)){if(key!=='valueSource'){result[key]=row[key]}}
      return result
    }
    // A self-contained response or a manual correction does not depend on this shorthand.
    if(typeof row['value']==='string'&&(row['value'] as string).trim()){
      notes.push('资料已给出完整内容，直接保留内容；原文取值引用保留在原始回复中')
      return clean()
    }
    if(source===undefined||!Number.isSafeInteger(source.start)||!Number.isSafeInteger(source.end)||source.start<0||source.end-source.start!==source.text.length){return row}
    const raw=row['valueSource']
    if(typeof raw!=='string'&&typeof raw!=='number'&&!Array.isArray(raw)){return row}
    const notation=typeof raw==='string'?raw:JSON.stringify(raw)
    // The shorthand can only copy the current segment. Read the scope before
    // stripping parentheses or reducing the notation to a list of numbers.
    if(/previous|前文|上文|前一段|前段/i.test(notation)){return row}
    const citation=analysisCitation(notation,Array.from(spans.keys()))
    if(citation.values.length===0||
      citation.values.some((id:Object)=>typeof id!=='number'||!Number.isSafeInteger(id)||!spans.has(id)||ambiguous.has(id))){return row}
    const selected=(citation.values as number[]).map((id:number)=>spans.get(id)!).sort((a:CanonSourceSpan,b:CanonSourceSpan)=>a.start-b.start)
    const parts:string[]=[]
    let previous:CanonSourceSpan|undefined
    for(const span of selected){
      if(!Number.isSafeInteger(span.start)||!Number.isSafeInteger(span.end)||span.start<source.start||span.end>source.end||span.end<=span.start||
        source.text.substring(span.start-source.start,span.end-source.start)!==span.text||previous!==undefined&&span.start<previous.end){return row}
      if(previous!==undefined){
        const gap=source.text.substring(previous.end-source.start,span.start-source.start)
        // Preserve whitespace exactly between adjacent selected passages. Never silently include unselected prose.
        parts.push(/^\s*$/.test(gap)?gap:'\n')
      }
      parts.push(span.text);previous=span
    }
    const result=clean();result['value']=parts.join('')
    const ids=selected.map((span:CanonSourceSpan)=>span.id)
    const evidence=row['evidence']
    const supplied=evidence===undefined||evidence===null?[]:analysisCitation(typeof evidence==='string'?evidence:JSON.stringify(evidence),Array.from(spans.keys())).values
    result['evidence']=Array.from(new Set<Object>([...ids,...supplied]))
    notes.push(`已从本次归档原文 ${ids.join('、')} 取回完整资料内容，未由模型重复抄写`)
    return result
  })
}
