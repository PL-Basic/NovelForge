/** Optional local examples. The caller supplies the authorized library for this turn. */
export type DialogueExampleIntent = 'ask-contents' | 'ask-arrangement' | 'ask-purpose'

export class DialogueExample {
  intent:DialogueExampleIntent
  source:string
  line:string
  response:string
  constructor(intent:DialogueExampleIntent,source:string,line:string,response:string) {
    this.intent=intent;this.source=source;this.line=line;this.response=response
  }
}

function dialogueIntent(lastLine:string):DialogueExampleIntent|undefined {
  // Prefer the last question in dialogue; a following attribution is not part of the question.
  const questions=lastLine.match(/[“「『][^“”「」『』\r\n]{1,110}[？?][”」』]/g)
  const line=questions?.[questions.length-1]??lastLine.trim().slice(-110)
  if (/(?:放着什么|装了什么|装着什么|里面是什么|里有什么)[？?][”」』]?$/u.test(line)) {return 'ask-contents'}
  if (/(?:可要|要不要|用不用|需要不需要|不用)[^？?。！]{1,32}[？?][”」』]?$/u.test(line)) {return 'ask-arrangement'}
  if (/(?:有什么事情吗|有什么事吗|来做什么|问这个做什么|怎么突然问我)[？?][”」』]?$/u.test(line)) {return 'ask-purpose'}
  return undefined
}

/** One short pair at most. An unmatched turn keeps the original prompt. */
export function dialogueExamplePrompt(lastLine:string,library:DialogueExample[]):string {
  const intent=dialogueIntent(lastLine)
  if (intent===undefined) {return ''}
  const example=library.find((row)=>row.intent===intent&&row.line.trim().length>0&&row.line.length<=80&&
    row.response.trim().length>0&&row.response.length<=120&&row.source.trim().length>0&&row.source.length<=90)
  if (example===undefined) {return ''}
  return `\n\n同类对白参考（另一场戏，只参考说法；人物、事实和答复以本轮为准）：${JSON.stringify(example)}`
}