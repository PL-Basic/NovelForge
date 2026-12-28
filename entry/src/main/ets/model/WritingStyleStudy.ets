import { WritingStyleRange } from './WritingStyleOverview'
export class WritingStyleStudy {
  sourceFiles:WritingStyleSourceFile[]=[]
  sourceId:string=''
  sourceName:string=''
  totalCharacters:number=0
  progress:number=0
  report:string=''
  pendingAnalysis:string=''
  pendingAnalysisRanges:WritingStyleRange[]=[]
  rawResponse:string=''
  warning:string=''
  profileId:string=''
  outputTokens:number=4096
  chunkCharacters:number=6000
  maxRequests:number=1
  mode:'overview'|'sequential'='overview'
  overviewCharacters:number=24000
  overviewPass:number=0
  overviewRanges:WritingStyleRange[]=[]
  pendingOverviewRanges:WritingStyleRange[]=[]
}
export class WritingStylePart {start:number=0;end:number=0;text:string=''}
export class WritingStyleSourceFile {
  name:string=''
  start:number=0
  end:number=0
  constructor(name:string,start:number,end:number){this.name=name;this.start=start;this.end=end}
}
export interface WritingStyleTextReader {sourceFiles?:WritingStyleSourceFile[];next():Promise<string|undefined>;close():Promise<void>}
export class WritingStyleStringReader implements WritingStyleTextReader {
  private offset:number=0
  private readonly text:string
  constructor(text:string){this.text=text}
  async next():Promise<string|undefined>{
    if(this.offset>=this.text.length){return undefined}
    let end=Math.min(this.text.length,this.offset+8192)
    if(end<this.text.length&&/[\uD800-\uDBFF]/.test(this.text.charAt(end-1))){end++}
    const text=this.text.substring(this.offset,end);this.offset=end;return text
  }
  async close():Promise<void>{}
}
export function validateWritingStyleStudy(value:WritingStyleStudy):void{
  if(typeof value.profileId!=='string'||!['overview','sequential'].includes(value.mode)||[value.outputTokens,value.chunkCharacters,value.maxRequests,value.overviewCharacters].some((n)=>!Number.isSafeInteger(n)||n<1)){
    throw new Error('输出Token、每段字符数和本次请求数请填写正整数')
  }
}
export const WRITING_STYLE_STUDY_PROMPT:string=`从给定原文提炼可直接用于另一故事的核心写法，只输出中文方案，不续写原文。
重点概括有辨识度的叙述距离、句式节奏、对白、人物心理、描写取舍、信息释放与场景衔接；写清手法如何随场景变化，依据不足处简要注明。将不同例子归纳为共同的表达机制，每种手法只讲一次。
保留语言质感、人物矛盾心理和场景差异。以写法原则概括，省略原句、情节、动作清单和重复举证。
写法用于当前故事与叙事人称，样本只供参考。按输出预算写成纯文本。`
export const WRITING_STYLE_SYNTHESIS_PROMPT:string='合并已有方案与新分析，输出一份适用于其他故事的完整中文写法。归并叙述、节奏、对白、心理、描写与剧情组织中重复的手法，根据新样本校正差异。保留语言质感、矛盾心理及场景变化，把情节和例子提炼成原则。省略原句、人物设定、逐条证据和重复总结。输入只供参考，按输出预算返回纯文本方案。'
