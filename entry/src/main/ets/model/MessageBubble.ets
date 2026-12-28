import { MessageRenderBlock,parseMessageRendering,renderPlainText } from './MessageRendering'

export class MessageChoice { label:string='';text:string='' }
export class MessageBubblePresentation {
  body:MessageRenderBlock[]=[]
  system:MessageRenderBlock[]=[]
  choices:MessageChoice[]=[]
  optionNotes:string=''
}
class ChoiceSection {before:string='';choices:MessageChoice[]=[];notes:string=''}

function sectionTitle(value:string):string {
  return renderPlainText(value).replace(/^#{1,6}\s*/,'').trim().replace(/[：:]$/,'').trim()
}
function systemTitle(value:string):boolean {return /^(系统面板|状态面板|人物状态|角色状态)$/.test(sectionTitle(value))}
function optionsTitle(value:string):boolean {return /^(选项|行动选项|可选行动|行动选择|下一步选项)$/.test(sectionTitle(value))}
function choiceMarker(line:string):RegExpExecArray|null {
  return /^\s*(?:[-*+]\s+)?(?:\*\*)?([a-zA-ZＡ-Ｚａ-ｚ]|\d+)[.．、)）:：]\s*(.+)$/.exec(line)
}
function choicesFromText(text:string):ChoiceSection {
  const result=new ChoiceSection();const notes:string[]=[];let active:MessageChoice|undefined;let blank=false;let finished=false;let fenced=false
  for(const line of text.split('\n')){
    if(/^\s*(`{3,}|~{3,})/.test(line)){fenced=!fenced;finished=true;notes.push(line);continue}
    if(fenced){notes.push(line);continue}
    const marker=choiceMarker(line)
    if(marker!==null && !finished){
      active=new MessageChoice();active.label=marker[1];active.text=bubbleDisplayText(renderPlainText(marker[2])).replace(/\*\*$/,'').trim()
      result.choices.push(active);blank=false;continue
    }
    if(!line.trim()){blank=true;continue}
    if(/^\s*---+\s*$/.test(line)){active=undefined;finished=result.choices.length>0;continue}
    if(active!==undefined && !finished && (!blank || /^\s{2,}\S/.test(line)) && !/^(你(?:也)?可以|玩家(?:也)?可以|也可以|以上选项|或者自行|可自由)/.test(line.trim())){
      active.text+='\n'+bubbleDisplayText(renderPlainText(line)).trim();blank=false
    }else{notes.push(line);active=undefined;if(result.choices.length>0){finished=true}}
  }
  result.notes=notes.join('\n').trim();return result
}
function splitChoiceSection(text:string,allowUnheaded:boolean):ChoiceSection {
  const lines=text.split('\n');let fenced=false;let start=-1;let headed=false
  for(let i=0;i<lines.length;i++){
    if(/^\s*(`{3,}|~{3,})/.test(lines[i])){fenced=!fenced;continue}
    if(fenced){continue}
    if(optionsTitle(lines[i])){start=i;headed=true;break}
    const marker=choiceMarker(lines[i])
    if(allowUnheaded && marker!==null && /^[aAａＡ]$/.test(marker[1]) &&
      lines.slice(i+1).some((line)=>/^\s*(?:[-*+]\s+)?(?:\*\*)?[bBｂＢ][.．、)）:：]\s*\S/.test(line))){start=i;break}
  }
  if(start<0){const unchanged=new ChoiceSection();unchanged.before=text;return unchanged}
  const parsed=choicesFromText(lines.slice(start+(headed?1:0)).join('\n'))
  if(parsed.choices.length===0){parsed.before=text;parsed.notes='';return parsed}
  parsed.before=lines.slice(0,start).join('\n');return parsed
}

/** Hide unsupported layout syntax but retain its readable data. Never alters stored text. */
export function bubbleDisplayText(content:string):string {
  return content.replace(/<(style|script)\b[^>]*>[\s\S]*?<\/\1\s*>/gi,'')
    .replace(/<\/?(?:details|summary|div|section|article|aside|header|footer|main|span|p|table|thead|tbody|tr|td|th|button)\b[^>]*>/gi,(tag:string)=>
      /^<\//.test(tag)?'\n':'')
    .replace(/<\/?(?:details|summary|div|section|article|aside|header|footer|main|span|p|table|thead|tbody|tr|td|th|button)\b[^>]*$/gi,'')
    .replace(/\n{3,}/g,'\n\n')
}

function prepareDisplay(content:string):string {
  // A model sometimes wraps the whole panel in an HTML fence. It is still panel data.
  let display=content.replace(/```(?:html|xml)\s*\n(\s*<details\b[\s\S]*?<\/details\s*>\s*)```/gi,'$1')
  // Closing tags can be missing in an interrupted response; recover its existing data locally.
  if(/<details\b/i.test(display) && /<summary\b/i.test(display)){
    const tokens=display.match(/<\/?details\b[^>]*>/gi)??[];let depth=0
    for(const token of tokens){depth+=/^<\//.test(token)?-1:1}
    if(depth>0){display+='\n'+'</details>\n'.repeat(Math.min(depth,32))}
  }
  return display
}

/** Display projection only. Original messages and memory input remain untouched. */
export function buildMessageBubble(content:string):MessageBubblePresentation {
  const result=new MessageBubblePresentation();const blocks=parseMessageRendering(prepareDisplay(content))
  const hasSystem=blocks.some((block)=>block.kind==='panel' && systemTitle(block.title))
  for(const block of blocks){
    if(block.kind==='panel' && systemTitle(block.title)){result.system.push(...block.children);continue}
    if(block.kind==='panel' && optionsTitle(block.title)){
      const parsed=choicesFromText(block.text);result.choices.push(...parsed.choices)
      if(parsed.notes){result.optionNotes+=(result.optionNotes?'\n\n':'')+parsed.notes}continue
    }
    if(block.kind==='markdown'){
      const parsed=splitChoiceSection(bubbleDisplayText(block.text),hasSystem);result.choices.push(...parsed.choices)
      if(parsed.notes){result.optionNotes+=(result.optionNotes?'\n\n':'')+parsed.notes}
      if(parsed.before.trim() && !/^\s*(?:---+\s*)+$/.test(parsed.before)){
        const body=new MessageRenderBlock();body.id=block.id;body.text=parsed.before;result.body.push(body)
      }
    }else{result.body.push(block)}
  }
  return result
}

/** Replace only an untouched selected prefix; all player-written supplements survive. */
export function choiceComposerDraft(current:string,choice:string,previousChoice:string=''):string {
  const selected=choice.trim();if(!selected){return current}
  if(previousChoice && (current===previousChoice || current.startsWith(previousChoice+'\n'))){return selected+current.slice(previousChoice.length)}
  if(current===selected || current.startsWith(selected+'\n')){return current}
  return selected+(current?'\n\n'+current:'')
}
export function compactStatusRows(rows:string[][]):string[] {
  const result:string[]=[];let short:string[]=[]
  for(const row of rows.slice(1)){
    const label=bubbleDisplayText(renderPlainText(row[0]??'')).trim();const value=row.slice(1).map((cell)=>bubbleDisplayText(renderPlainText(cell)).trim()).join(' · ')
    if(/^(体质|力量|精神|修为|等级|生命|能量|生命值|精神力|速度)$/.test(label) && value.length<=12){short.push(`${label} ${value}`)}
    else{if(short.length){result.push(short.join(' · '));short=[]}result.push(`${label}：${value}`)}
  }
  if(short.length){result.push(short.join(' · '))}return result
}
