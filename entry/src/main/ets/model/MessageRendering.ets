export type MessageRenderKind = 'markdown' | 'panel' | 'table'

export class MessageRenderBlock {
  id:string=''
  kind:MessageRenderKind='markdown'
  text:string=''
  title:string=''
  open:boolean=false
  children:MessageRenderBlock[]=[]
  rows:string[][]=[]
}

/** Presentation only: never rewrites stored messages, story state or request content. */
export function parseMessageRendering(content:string,prefix:string='body',depth:number=0):MessageRenderBlock[] {
  const blocks:MessageRenderBlock[]=[]
  const lines=content.replace(/\r\n/g,'\n').replace(/\r/g,'\n').split('\n')
  let plain:string[]=[];let serial=0
  const flush=():void=>{
    if(plain.length===0){return}
    const block=new MessageRenderBlock();block.id=`${prefix}_${serial++}`;block.text=plain.join('\n')
    blocks.push(block);plain=[]
  }
  for(let i=0;i<lines.length;i++){
    const trimmed=lines[i].trim()
    const fence=/^(`{3,}|~{3,})([^\s]*)\s*$/.exec(trimmed)
    if(fence!==null){
      let end=i+1;while(end<lines.length && !lines[end].trim().startsWith(fence[1])){end++}
      if(['panel','system-panel','novelforge-panel'].indexOf(fence[2].toLowerCase())>=0 && end<lines.length){
        flush();const block=new MessageRenderBlock();block.kind='panel';block.id=`${prefix}_${serial++}`
        const inner=lines.slice(i+1,end);const heading=inner.findIndex((line)=>line.trim().length>0)
        block.title=heading>=0 && /^#{1,6}\s+/.test(inner[heading].trim())?inner[heading].trim().replace(/^#{1,6}\s+/,''):'系统面板'
        if(heading>=0 && /^#{1,6}\s+/.test(inner[heading].trim())){inner.splice(heading,1)}
        block.text=inner.join('\n');block.children=depth<16?parseMessageRendering(block.text,block.id,depth+1):textOnly(block.text,block.id)
        blocks.push(block);i=end;continue
      }
      // Ordinary code examples stay literal, including any details tags inside them.
      plain.push(...lines.slice(i,Math.min(end+1,lines.length)));i=Math.min(end,lines.length-1);continue
    }
    if(/^<details(?:\s[^>]*)?>/i.test(trimmed) && depth<16){
      const rest=lines.slice(i).join('\n');const finish=detailsEnd(rest)
      if(finish>=0){
        const fragment=rest.slice(0,finish);const opening=/^\s*<details\b([^>]*)>/i.exec(fragment)
        const inner=fragment.replace(/^\s*<details\b[^>]*>/i,'').replace(/<\/details\s*>$/i,'')
        const summary=/^\s*<summary\b[^>]*>([\s\S]*?)<\/summary\s*>/i.exec(inner)
        if(summary!==null){
          flush();const block=new MessageRenderBlock();block.id=`${prefix}_${serial++}`;block.kind='panel'
          block.title=renderPlainText(summary[1]).trim()||'系统面板'
          block.open=opening!==null && /(?:^|\s)open(?:\s|=|$)/i.test(opening[1])
          block.text=inner.slice(summary[0].length).trim();block.children=parseMessageRendering(block.text,block.id,depth+1)
          blocks.push(block)
          const consumed=rest.slice(0,finish).split('\n').length-1
          const tail=rest.slice(finish).split('\n')[0]
          i+=consumed
          if(tail.trim()){plain.push(tail)}
          continue
        }
      }
      // An incomplete or unfamiliar panel remains readable as its original text.
    }
    // Existing cards often already say “系统面板” and emit an ordinary table.
    // Render that directly too; tag formatting is not a condition for using chat.
    const title=renderPlainText(trimmed).replace(/^#{1,6}\s*/,'').trim()
    if(/^(系统面板|状态面板|人物状态|角色状态)\s*[:：]?$/.test(title)){
      let start=i+1;while(start<lines.length && !lines[start].trim()){start++}
      if(start+1<lines.length && lines[start].includes('|') && isTableDivider(lines[start+1])){
        let end=start+2;while(end<lines.length && lines[end].trim().includes('|') && lines[end].trim().length>0){end++}
        flush();const block=new MessageRenderBlock();block.kind='panel';block.id=`${prefix}_${serial++}`;block.title=title
        block.text=lines.slice(start,end).join('\n');block.children=parseMessageRendering(block.text,block.id,depth+1)
        blocks.push(block);i=end-1;continue
      }
    }
    if(trimmed.includes('|') && i+1<lines.length && isTableDivider(lines[i+1])){
      flush();const block=new MessageRenderBlock();block.kind='table';block.id=`${prefix}_${serial++}`
      block.rows=[tableCells(lines[i])];let end=i+2
      while(end<lines.length && lines[end].trim().includes('|') && lines[end].trim().length>0){block.rows.push(tableCells(lines[end]));end++}
      block.text=lines.slice(i,end).join('\n');blocks.push(block);i=end-1;continue
    }
    plain.push(lines[i])
  }
  flush();return blocks
}

function textOnly(content:string,prefix:string):MessageRenderBlock[] {
  const block=new MessageRenderBlock();block.id=prefix+'_text';block.text=content;return [block]
}

/** Tags shown in code examples are text, not the boundary of a live panel. */
function detailsEnd(content:string):number {
  const lines=content.split('\n');let level=0;let offset=0;let fenced='';let fenceSize=0
  for(const line of lines){
    const marker=/^\s*(`{3,}|~{3,})(.*)$/.exec(line)
    if(fenced){
      if(marker!==null && marker[1][0]===fenced && marker[1].length>=fenceSize && marker[2].trim()===''){fenced=''}
      offset+=line.length+1;continue
    }
    if(marker!==null){fenced=marker[1][0];fenceSize=marker[1].length;offset+=line.length+1;continue}
    const token=/`+[^`]*`+|<\/?details\b[^>]*>/gi;let match:RegExpExecArray|null
    while((match=token.exec(line))!==null){
      if(match[0][0]==='`'){continue}
      level+=/^<\//.test(match[0])?-1:1
      if(level===0){return offset+token.lastIndex}
    }
    offset+=line.length+1
  }
  return -1
}

function isTableDivider(line:string):boolean {
  return /^\s*\|?\s*:?-{3,}:?\s*(?:\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(line)
}

function tableCells(line:string):string[] {
  const value=line.trim().replace(/^\|/,'').replace(/\|$/,'')
  return value.split(/(?<!\\)\|/).map((cell)=>cell.trim().replace(/\\\|/g,'|'))
}

export function renderPlainText(value:string):string {
  return value.replace(/<\/?(?:b|strong|em|i|u|s|del|span|code|small|sub|sup)\b[^>]*>/gi,'').replace(/<br\s*\/?\s*>/gi,'\n')
    .replace(/&lt;/g,'<').replace(/&gt;/g,'>').replace(/&quot;/g,'"')
    .replace(/&#39;|&apos;/g,"'").replace(/&amp;/g,'&').replace(/\*\*([^*]+)\*\*/g,'$1')
}
