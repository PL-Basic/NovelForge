import { dialogueProseText } from './DialogueProseScope'

/** Read-only techniques. These entries are never facts or character knowledge. */
export class DialogueWritingReference {
  id:number
  title:string
  tags:string
  guidance:string
  constructor(id:number,title:string,tags:string,guidance:string){this.id=id;this.title=title;this.tags=tags;this.guidance=guidance}
}
export function dialogueWritingReferences():DialogueWritingReference[]{
  return [
    new DialogueWritingReference(1,'对白回应具体事情','对白 对话 回应 承诺 记住 表态 认账 承认 重复 套话',
      '接住对方实际提出的问题、条件或动作，按人物当下目的作答、反问、回避或行动。承诺应有具体对象和后续做法，承认应说清承认哪件事及其影响；普通应答可以很短，不把每次互动写成郑重表态。话已说清就接着做事，不为收尾再评价一次这句话的分量。'),
    new DialogueWritingReference(2,'不同人物有不同口吻','人物 性格 关系 口吻 陌生 亲近 敌意 友善 强势 教训',
      '结合人物此刻性格、身份、关系、利益和所知确定关注点、称谓与措辞。陌生人先按自己的事情和理解作反应，亲近者可以省略解释；强硬、温柔或寡言各有具体缘由。不要让所有角色都以训话、审问、认可对方或霸道护持作回应；不掌握的信息不能靠口吻装作知道。'),
    new DialogueWritingReference(3,'情绪变化有可见落点','情绪 声音 轻 重 稳 平 沉 真 比较 动作 修辞',
      '情绪变化落在与当前动作相关的语速、措辞、距离、注意力或实际选择上，需要时直说感受。比较应交代具体对象和变化依据，不用无所指的轻重稳平给每句对白评级；重复用目光、指向或神态垫对白时，删去没有新作用的动作，保留实际指示、发现或反应。'),
    new DialogueWritingReference(4,'承接进展而非重复宣言','继续 推进 场景 日常 重复 宣言 收尾 停顿',
      '从上一轮已经完成的动作、答复和结果之后接写。人物该办事就办事，该等待或沉默也可以留白；新一轮增加实际变化，不重复确认同一立场或再演一次开场。回忆是回忆，人物的承诺不是已经完成的事实。')
  ]
}
/** Query returns only relevant entries; no source novel or unrelated style library is read. */
export function findDialogueWritingReferences(query:string,id:number=0):DialogueWritingReference[]{
  const words=query.trim().split(/[\s，,、;；/]+/).filter((word)=>word.length>0)
  return dialogueWritingReferences().filter((entry)=>id>0?entry.id===id:!words.length||words.some((word)=>
    (entry.title+' '+entry.tags).includes(word)||entry.tags.split(' ').some((tag)=>word.includes(tag))))
}
export interface DialogueWritingMessage {role:string;content:string}
export class DialogueHabit {
  referenceId:number
  replies:number
  patternKey:string
  constructor(referenceId:number,replies:number,patternKey:string=''){this.referenceId=referenceId;this.replies=replies;this.patternKey=patternKey}
}
class DialogueHabitPattern {
  id:number
  pattern:RegExp
  key:string
  constructor(id:number,key:string,pattern:RegExp){this.id=id;this.key=key;this.pattern=pattern}
}
export class DialogueWritingFocus {habits:DialogueHabit[]=[];referenceIds:number[]=[];recentReplies:number=0}
export class DialogueWritingFinding {
  referenceId:number
  start:number
  end:number
  text:string
  patternKey:string
  constructor(id:number,start:number,text:string,patternKey:string=''){
    this.referenceId=id;this.start=start;this.end=start+text.length;this.text=text;this.patternKey=patternKey
  }
}
function dialoguePatterns():DialogueHabitPattern[]{return [
  new DialogueHabitPattern(1,'remember',/(?:这(?:句)?话|这[个笔]账|这事)[^\r\n。！？“”「」"]{0,8}记[下住着得]|我(?:记下了|记住了|记着)/),
  new DialogueHabitPattern(1,'accept',/(?:这(?:句)?话|这[个笔]账|这事)[^\r\n。！？“”「」"]{0,8}(?:收[下着]|认了|认下|不接)|我认了/),
  new DialogueHabitPattern(1,'grade',/(?:这句话|这话)(?:很稳|稳|接[得的]漂亮|说得好)/),
  new DialogueHabitPattern(2,'guard',/睡吧[，,]?我守着/),
  new DialogueHabitPattern(2,'follow',/你去[，,]?我跟|我跟[。！？，,\s”"」]/),
  new DialogueHabitPattern(2,'pressure',/我不催你|我不拦|认你|问别人还是问自己|(?:你|自己)掂量/),
  new DialogueHabitPattern(3,'compare',/比(?:刚才|之前|先前|方才)[^\r\n。！？“”「」"]{0,5}[轻重稳平沉真]|声音[^\r\n。！？“”「」"]{0,6}(?:[稳平]|没抖)|这句话[^\r\n。！？“”「」"]{0,5}[轻重稳平沉真]/)
]}
function recentWriterProse(messages:DialogueWritingMessage[]):string[]{
  const recent:string[]=[]
  for(let i=messages.length-1;i>=0&&recent.length<6;i--){if(messages[i].role==='assistant'){recent.unshift(dialogueProseText(messages[i].content))}}
  return recent
}
/** Scan only writer-visible replies, never system evidence, user prose, another branch or stored reasoning. */
export function dialogueWritingFocus(messages:DialogueWritingMessage[]):DialogueWritingFocus{
  return focusFromProse(recentWriterProse(messages))
}
function focusFromProse(recent:string[]):DialogueWritingFocus{
  const focus=new DialogueWritingFocus()
  focus.recentReplies=recent.length
  const patterns=dialoguePatterns()
  for(const entry of patterns){const replies=recent.filter((text)=>entry.pattern.test(text)).length
    if(replies>=2){focus.habits.push(new DialogueHabit(entry.id,replies,entry.key))}
  }
  focus.habits.sort((a,b)=>b.replies-a.replies||a.referenceId-b.referenceId)
  focus.referenceIds=Array.from(new Set(focus.habits.map((habit)=>habit.referenceId))).slice(0,2)
  return focus
}
/** Linear sentence matching: long recurring prose is a review candidate, never a banned word or deleted reply. */
function visitProseSentences(text:string,visit:(start:number,value:string)=>void):void{
  const regex=/[^。！？!?；;\r\n]+[。！？!?；;]?/g;let match=regex.exec(text)
  while(match!==null){
    const value=match[0].replace(/^[\s“”「」『』"'*#>]+/,'').replace(/[\s。！？!?；;“”「」『』"'*]+$/,'')
    if(value.length>=12&&/[\u3400-\u9fffA-Za-z]/.test(value)){visit(match.index+match[0].indexOf(value),value)}
    match=regex.exec(text)
  }
}
/** An author note for recurring constructions in this request's prose history. */
export function recurringDialogueNote(messages: DialogueWritingMessage[]): string {
  const recent = recentWriterProse(messages)
  if (recent.length < 2) { return '' }
  if (recent.filter((text) => directionalBeats(text).length > 0).length >= 2) {
    return '写一句对白时，可以直接开口；视线或手势留给实际指东西、发现情况或影响下一步的时候。'
  }
  const stagedAside = /“[^”]*”|「[^」]*」|『[^』]*』|"[^"\r\n]*"|(?:顿了顿|停了(?:停|一下|片刻)|沉默了片刻)[，, \t]*(?:才|又)?(?:接着说|补(?:了)?一句|低声(?:说|道)|开口)/g
  const repeatedAside = recent.filter((text) => (text.match(stagedAside) ?? []).some((match) => !'“「『"'.includes(match[0])))
  if (repeatedAside.length >= 2) {
    return '人物先办事，再把结果和他的拿不准之处一口气说完整。下一句可以由另一人接。'
  }
  const habit = focusFromProse(recent).habits[0]
  if (habit?.referenceId === 1) { return '接住对方讲的具体事，简短作答或动手去做；感情轻重交给话本身和后续行动。' }
  if (habit?.referenceId === 2) { return '让人物用自己的立场和眼下打算接话，需要帮忙时说清能做什么。' }
  if (habit?.referenceId === 3) { return '把口气的变化落在人物选择的用词、说了半句就停或实际反应上。' }
  return ''
}

function repeatedProse(prose:string,recent:string[],user:string):DialogueWritingFinding[]{
  const history=new Map<string,number>(),current=new Map<string,number>(),out:DialogueWritingFinding[]=[]
  for(const reply of recent){
    const seen=new Set<string>();visitProseSentences(reply,(_start:number,value:string)=>{seen.add(value)})
    for(const value of seen){history.set(value,(history.get(value)??0)+1)}
  }
  visitProseSentences(prose,(_start:number,value:string)=>{current.set(value,(current.get(value)??0)+1)})
  visitProseSentences(prose,(start:number,value:string)=>{
    if(out.length<8&&((current.get(value)??0)>=2||(history.get(value)??0)>=2)&&dialogueUserPhrasePolicy(user,value)!=='preserve'){
      out.push(new DialogueWritingFinding(4,start,value,'replayed-sentence'))
    }
  })
  return out
}
/** Look for repeated directional beats in narration, ignoring quoted speech. */
function directionalBeats(prose: string): DialogueWritingFinding[] {
  const parts = /“[^”]*”|「[^」]*」|『[^』]*』|"[^"\r\n]*"|(?:往|朝|向)[^“”「」『』"，、。：；！？\r\n]{1,14}?(?:看(?:了|去|过去|一眼)|望(?:了|去|过去|一眼)|瞥(?:了|去|过去|一眼)|抬了抬下巴|努(?:了努|努)嘴|一比|一指|指了指)/g
  const findings: DialogueWritingFinding[] = []
  let match = parts.exec(prose)
  while (match !== null && findings.length < 8) {
    const following = prose.substring(parts.lastIndex, parts.lastIndex + 44)
    const givesDirections = /^[，。；：\s]*[“「『"]?(?:从|沿着|顺着|绕过|跨过|走|踩|那里|那边|那是|就是那|你看)[^。！？\r\n]{1,30}/.test(following)
    if (!'“「『"'.includes(match[0][0]) && !givesDirections) {
      findings.push(new DialogueWritingFinding(3, match.index, match[0], 'directional-beat'))
    }
    match = parts.exec(prose)
  }
  return findings
}

/** Match the staging together with the generic question, so a natural question alone is not a hit. */
function closingQuestionBeats(prose: string): DialogueWritingFinding[] {
  const patterns: DialogueHabitPattern[] = [
    new DialogueHabitPattern(1, 'staged-question', /“[^”]*”|「[^」]*」|『[^』]*』|"[^"\r\n]*"|(?:隔(?:了)?(?:一下|一会儿?|片刻)|顿了顿|停了(?:一下|片刻)|沉默了片刻)(?:才)?(?:(?:像|仿佛)(?:是)?想起(?:来|了)?(?:什么|似的)?|想起(?:来|了)?(?:什么|似的)|开口|(?:转而)?问(?:道|了句)?|反问(?:道|了句)?)?[，,：:\s]*[“「『"](?:你)?(?:(?:打听|问)这个(?:做什么|干什么|干嘛)|怎么突然问这个|为什么问这个)[？?][”」』"]/g),
    new DialogueHabitPattern(1, 'forced-motive-choice', /(?:[“「『"]|[。！；]\s*)你是(?:担心|在意)[^“”「」『』"。！？\r\n]{1,12}[，,]?[ \t]*还是(?:在)?问我[^“”「」『』"。！？\r\n]{1,12}[？?][”」』"](?=[\s]*$)/g)
  ]
  const findings: DialogueWritingFinding[] = []
  for (const entry of patterns) {
    let match = entry.pattern.exec(prose)
    while (match !== null && findings.length < 8) {
      if (entry.key !== 'staged-question' || !'“「『"'.includes(match[0][0])) {
        findings.push(new DialogueWritingFinding(entry.id, match.index, match[0], entry.key))
      }
      match = entry.pattern.exec(prose)
    }
  }
  return findings
}

/** A repeated construction is a candidate, not a forbidden word. User-supplied literal text is preserved. */
export function inspectDialogueWriting(text:string,messages:DialogueWritingMessage[]):DialogueWritingFinding[]{
  const recent=recentWriterProse(messages),history=focusFromProse(recent),latestUser=latestUserText(messages)
  const prose=dialogueProseText(text)
  const out:DialogueWritingFinding[]=[]
  for(const entry of dialoguePatterns()){
    const regex=new RegExp(entry.pattern.source,'g'),matches:DialogueWritingFinding[]=[];let match=regex.exec(prose),explicitAvoid=false
    while(match!==null){const policy=dialogueUserPhrasePolicy(latestUser,match[0]);if(policy!=='preserve'){
      matches.push(new DialogueWritingFinding(entry.id,match.index,match[0],entry.key));explicitAvoid=explicitAvoid||policy==='avoid'
    };match=regex.exec(prose)}
    if(matches.length>=2||matches.length>0&&(explicitAvoid||history.habits.some((habit)=>habit.patternKey===entry.key))){out.push(...matches)}
  }
  const direction = directionalBeats(prose).filter((finding) => dialogueUserPhrasePolicy(latestUser, finding.text) !== 'preserve')
  const previous = recent[recent.length - 1] ?? ''
  if (direction.length >= 2 || (direction.length > 0 && directionalBeats(previous).length > 0)) {
    out.push(...direction)
  }
  const closing = closingQuestionBeats(prose).filter((finding) => {
    const quote = /[“「『"]([^”」』"]+)[”」』"]/.exec(finding.text)?.[1] ??
      finding.text.replace(/^[。！；\s]+|[”」』"]$/g, '')
    // A user may supply the spoken words without the surrounding narration.
    return dialogueUserPhrasePolicy(latestUser, quote) !== 'preserve' &&
      dialogueUserPhrasePolicy(latestUser, quote.replace(/[？?]$/, '')) !== 'preserve'
  })
  out.push(...closing, ...repeatedProse(prose,recent,latestUser))
  return out
}
function latestUserText(messages: DialogueWritingMessage[]): string {
  for (let index = messages.length - 1; index >= 0; index--) {
    if (messages[index].role === 'user') { return messages[index].content }
  }
  return ''
}

/** Finish a local edit only when the model kept the same filler at the end of a completed action. */
export function finishStagedClosingQuestion(text: string, original: DialogueWritingFinding[], remaining: DialogueWritingFinding[],
  messages: DialogueWritingMessage[]): string {
  const user = latestUserText(messages)
  if (!original.some((item) => item.patternKey === 'staged-question') ||
    /(?:反问|追问|回问|继续问|好奇|试探|盘问|接着问|开口问|(?:他|她|让|请|叫)[^。！？\n]{0,8}(?:问我|询问|打听))/.test(user)) { return text }
  const prose = dialogueProseText(text)
  const tail = remaining.find((item) => item.patternKey === 'staged-question' && !prose.substring(item.end).trim().length)
  if (tail === undefined || text.substring(tail.start, tail.end) !== tail.text) { return text }
  const before = prose.substring(Math.max(0, tail.start - 48), tail.start)
  if (!/(?:^|[。！？\r\n])说完[^。！？“「『”」』\r\n]{0,12}(?:接着|继续|又)[^。！？“「『”」』\r\n]{1,12}[，,][ \t]*$/.test(before)) { return text }
  const comma = tail.start - before.length + before.search(/[，,][ \t]*$/)
  return text.substring(0, comma) + '。' + text.substring(tail.end)
}

function dialogueUserPhrasePolicy(user:string,phrase:string):'none'|'preserve'|'avoid'{
  const index=user.lastIndexOf(phrase);if(index<0){return 'none'}
  const before=user.substring(Math.max(0,index-36),index),after=user.substring(index+phrase.length,index+phrase.length+24)
  if(/(?:不要(?:再)?(?:说|写|用|出现)|别(?:再)?(?:说|写|用)|避免|禁止|删掉|去掉|改掉)[^。！？\n]{0,20}$/.test(before)||
    /^[”"'」』\s，,：:]*(?:不要再(?:写|说|用)|别再(?:写|说|用)|禁用)/.test(after)){return 'avoid'}
  return 'preserve'
}
/** Unmarked paragraphs must still appear in order. Whitespace changes do not count as edits. */
export function preservesUnmarkedParagraphs(original: string, revisedProse: string, findings: DialogueWritingFinding[]): boolean {
  const prose = dialogueProseText(original)
  const paragraphs = prose.split(/(\r?\n[ \t]*\r?\n(?:[ \t]*\r?\n)*)/)
  const candidate = revisedProse.replace(/\s+/g, '')
  const ordered = findings.slice().sort((left, right) => left.start - right.start)
  let offset = 0
  let findingIndex = 0
  let searchFrom = 0
  for (let index = 0; index < paragraphs.length; index += 2) {
    const paragraph = paragraphs[index]
    const end = offset + paragraph.length
    while (findingIndex < ordered.length && ordered[findingIndex].end <= offset) { findingIndex++ }
    const finding = ordered[findingIndex]
    const unmarked = finding === undefined || finding.start >= end
    if (unmarked) {
      const anchor = paragraph.replace(/\s+/g, '')
      if (anchor.length) {
        const found = candidate.indexOf(anchor, searchFrom)
        if (found < 0) { return false }
        searchFrom = found + anchor.length
      }
    }
    offset = end + (paragraphs[index + 1]?.length ?? 0)
  }
  return true
}

/** Compare the constructions, since renaming their objects can leave the same habit intact. */
export function dialogueRevisionImproves(before: DialogueWritingFinding[], after: DialogueWritingFinding[]): boolean {
  const counts = new Map<string, number>()
  for (const finding of before) {
    counts.set(finding.patternKey, (counts.get(finding.patternKey) ?? 0) + 1)
  }
  for (const finding of after) {
    const remaining = (counts.get(finding.patternKey) ?? 0) - 1
    if (remaining < 0) { return false }
    counts.set(finding.patternKey, remaining)
  }
  return after.length < before.length
}

export function dialogueRewritePrompt(findings:DialogueWritingFinding[]):string{
  const advice = new Map<string, string>()
  advice.set('directional-beat', '删掉只用来垫对白的指向和视线，把有用的指示接进当前动作或对白。换个物件或换一种手势仍是同一套写法。')
  advice.set('staged-question', '删掉假停顿和没有新信息的问尾。人物确实需要追问时，直接问眼下具体的事。')
  advice.set('forced-motive-choice', '结尾用人物眼下会做的事，或接住上一句的具体疑问，避免替对方列两个动机让他选。')
  const order = findings.filter((finding) => advice.has(finding.patternKey)).concat(
    findings.filter((finding) => !advice.has(finding.patternKey)))
  const selected = order.slice(0, 6)
  const ids = Array.from(new Set(selected.filter((finding) => !advice.has(finding.patternKey)).map((finding) => finding.referenceId)))
  const guidance = dialogueWritingReferences().filter((entry) => ids.includes(entry.id)).map((entry) => entry.title+'：'+entry.guidance)
  for (const key of Array.from(new Set(selected.map((finding) => finding.patternKey)))) {
    const technique = advice.get(key)
    if (technique !== undefined) { guidance.push(technique) }
  }
  const excerpts = selected.map((finding) => JSON.stringify(finding.text.slice(0, 60))).join('、')
  return '本次仅修订上一稿中标出的套式及相邻衔接。沿用本轮选中文风、角色口吻和视角。保留本轮事实、动作、道具、用户台词和面板。未标出的段落原样保留。只返回正文。' +
    '\n候选片段：' + excerpts + '。\n' + guidance.join('\n')
}
