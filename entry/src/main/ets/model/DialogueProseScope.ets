/** Source ranges stay in original UTF-16 coordinates. Presentation data is not
 * dialogue, and a style-only revision must not invent replacement panel values. */
export class DialogueProtectedRange {
  start:number;end:number;kind:'panel'|'code'
  constructor(start:number,end:number,kind:'panel'|'code'){this.start=start;this.end=end;this.kind=kind}
}
class DialogueSourceLine {
  start:number;end:number;text:string
  constructor(start:number,raw:string){this.start=start;this.end=start+raw.length;this.text=raw.replace(/[\r\n]+$/,'')}
}
function linesOf(text:string):DialogueSourceLine[]{
  const lines:DialogueSourceLine[]=[],regex=/[^\r\n]*(?:\r\n|\r|\n|$)/g
  let match=regex.exec(text)
  while(match!==null&&match[0].length){lines.push(new DialogueSourceLine(match.index,match[0]));match=regex.exec(text)}
  return lines
}
function panelTitle(text:string):boolean{
  const title=text.trim().replace(/^#{1,6}\s*/,'').replace(/\*\*/g,'').replace(/[：:]$/,'').trim()
  return /^(系统面板|状态面板|人物状态|角色状态|选项|行动选项|可选行动|行动选择|下一步选项)$/.test(title)
}
function htmlPanel(text:string):boolean{
  const summary=/<summary\b[^>]*>([\s\S]*?)<\/summary\s*>/i.exec(text)
  return summary!==null&&panelTitle(summary[1].replace(/<[^>]*>/g,''))
}
function mergeRanges(ranges:DialogueProtectedRange[]):DialogueProtectedRange[]{
  ranges.sort((a,b)=>a.start-b.start||b.end-a.end)
  const merged:DialogueProtectedRange[]=[]
  for(const range of ranges){
    const last=merged[merged.length-1]
    if(last!==undefined&&(range.start<last.end||range.start===last.end&&range.kind===last.kind)){
      last.end=Math.max(last.end,range.end);if(range.kind==='panel'){last.kind='panel'}
    }else{merged.push(new DialogueProtectedRange(range.start,range.end,range.kind))}
  }
  return merged
}
function contains(ranges:DialogueProtectedRange[],offset:number):boolean{
  let start=0,end=ranges.length-1
  while(start<=end){const middle=Math.floor((start+end)/2),range=ranges[middle]
    if(offset<range.start){end=middle-1}else if(offset>=range.end){start=middle+1}else{return true}
  }
  return false
}
export function dialogueProtectedRanges(text:string):DialogueProtectedRange[]{
  const lines=linesOf(text),ranges:DialogueProtectedRange[]=[]
  for(let i=0;i<lines.length;i++){
    const fence=/^\s*(`{3,}|~{3,})([^\s]*)\s*$/.exec(lines[i].text)
    if(fence===null){continue}
    let end=i+1
    for(;end<lines.length;end++){
      const close=/^\s*(`{3,}|~{3,})\s*$/.exec(lines[end].text)
      if(close!==null&&close[1][0]===fence[1][0]&&close[1].length>=fence[1].length){break}
    }
    const to=end<lines.length?lines[end].end:text.length,label=fence[2].toLowerCase()
    const panel=['panel','system-panel','novelforge-panel'].includes(label)||
      ['html','xml'].includes(label)&&htmlPanel(text.substring(lines[i].start,to))
    ranges.push(new DialogueProtectedRange(lines[i].start,to,panel?'panel':'code'));i=end
  }
  const fences=mergeRanges(ranges),tags=/<\/?details\b[^>]*>/gi;let depth=0,start=0,tag=tags.exec(text)
  while(tag!==null){
    if(!contains(fences,tag.index)){
      if(!/^<\//.test(tag[0])){if(depth===0){start=tag.index};depth++}
      else if(depth>0){depth--;if(depth===0&&htmlPanel(text.substring(start,tags.lastIndex))){ranges.push(new DialogueProtectedRange(start,tags.lastIndex,'panel'))}}
    }
    tag=tags.exec(text)
  }
  if(depth>0&&htmlPanel(text.substring(start))){ranges.push(new DialogueProtectedRange(start,text.length,'panel'))}
  const technical=mergeRanges(ranges)
  for(let i=0;i<lines.length;i++){
    const line=lines[i]
    if(contains(technical,line.start)||!panelTitle(line.text)){continue}
    const heading=/^\s*(#{1,6})\s*/.exec(line.text),level=heading?.[1].length??2
    let end=i+1
    for(;end<lines.length;end++){
      if(contains(technical,lines[end].start)){continue}
      const next=/^\s*(#{1,6})\s+/.exec(lines[end].text)
      if(panelTitle(lines[end].text)||next!==null&&next[1].length<=level){break}
    }
    ranges.push(new DialogueProtectedRange(line.start,end<lines.length?lines[end].start:text.length,'panel'));i=end-1
  }
  const existing=mergeRanges(ranges)
  // Ordinary tables are also data, even when no system-panel title is present.
  for(let i=0;i+1<lines.length;i++){
    if(contains(existing,lines[i].start)){continue}
    if(!lines[i].text.includes('|')||!/^\s*\|?\s*:?-{3,}:?\s*(?:\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(lines[i+1].text)){continue}
    let end=i+2;while(end<lines.length&&lines[end].text.trim().includes('|')){end++}
    ranges.push(new DialogueProtectedRange(lines[i].start,end<lines.length?lines[end].start:text.length,'code'));i=end-1
  }
  return mergeRanges(ranges)
}
/** Mask, never shorten: regex findings still point to the original source. */
export function dialogueProseText(text:string):string{
  let out='',start=0
  for(const range of dialogueProtectedRanges(text)){
    out+=text.substring(start,range.start)+text.substring(range.start,range.end).replace(/[^\r\n]/g,' ');start=range.end
  }
  return out+text.substring(start)
}
/** The raw revision remains in its draft archive. Only its displayed prose is
 * combined with the original panel/choices; no new state is accepted from an edit. */
export function preserveDialoguePanels(original:string,revision:string):string{
  const originals=dialogueProtectedRanges(original).filter((range)=>range.kind==='panel')
  const proposed=dialogueProtectedRanges(revision).filter((range)=>range.kind==='panel')
  if(!originals.length&&!proposed.length){return revision}
  let body='',start=0
  for(const range of proposed){body+=revision.substring(start,range.start);start=range.end}
  body+=revision.substring(start)
  if(!body.trim()){return ''}
  return body.trimEnd()+(originals.length?'\n\n'+originals.map((range)=>original.substring(range.start,range.end)).join('\n'):'')
}
