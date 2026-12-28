export class CanonEventBrief {
  id:number=0;title:string='';timeline:string='';mode:string='';participants:string='';location:string=''
}
export class CanonEventCandidate {
  first:CanonEventBrief=new CanonEventBrief();second:CanonEventBrief=new CanonEventBrief();sharedEvidence:number=0;similarity:number=0;evidenceMatch:boolean=false
}
export class CanonEventQuote { start:number=0;end:number=0;text:string='' }
export class CanonEventDetail { event:CanonEventBrief=new CanonEventBrief();quotes:CanonEventQuote[]=[];facts:number=0;more:boolean=false }
export class CanonEventMerge { id:number=0;keep:number=0;removed:number=0;title:string='';undone:boolean=false }
/** 相似度只用来列出候选，不据此合并身份或判断剧情。 */
export function canonEventTitleSimilarity(a:string,b:string):number{
  const clean=(v:string):string=>v.replace(/[\s，。！？、；：,.!?;:"'“”‘’（）()【】\[\]—-]/g,'')
  a=clean(a);b=clean(b);if(a===b){return 1};if(a.length<2||b.length<2){return 0}
  const pairs=(v:string):Set<string>=>{const result=new Set<string>();for(let i=0;i<v.length-1;i++){result.add(v.substring(i,i+2))};return result}
  const left=pairs(a),right=pairs(b);let common=0;for(const part of left){if(right.has(part)){common++}}
  return 2*common/(left.size+right.size)
}
