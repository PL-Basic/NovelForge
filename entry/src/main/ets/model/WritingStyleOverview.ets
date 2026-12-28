/** Source offsets are UTF-16 indices, matching the persisted reference text. */
export class WritingStyleRange {
  start:number=0
  end:number=0
  constructor(start:number=0,end:number=0){this.start=start;this.end=end}
}

export function mergeWritingStyleRanges(ranges:WritingStyleRange[]):WritingStyleRange[]{
  const sorted=ranges.filter((r)=>r.end>r.start).map((r)=>new WritingStyleRange(r.start,r.end)).sort((a,b)=>a.start-b.start)
  const merged:WritingStyleRange[]=[]
  for(const range of sorted){const last=merged[merged.length-1];if(last&&range.start<=last.end){last.end=Math.max(last.end,range.end)}else{merged.push(range)}}
  return merged
}
export function writingStyleRangeCharacters(ranges:WritingStyleRange[]):number{return mergeWritingStyleRanges(ranges).reduce((n,r)=>n+r.end-r.start,0)}

function unused(range:WritingStyleRange,used:WritingStyleRange[]):WritingStyleRange[]{
  const out:WritingStyleRange[]=[];let start=range.start
  for(const prior of used){
    if(prior.end<=start){continue};if(prior.start>=range.end){break}
    if(prior.start>start){out.push(new WritingStyleRange(start,Math.min(prior.start,range.end)))}
    start=Math.max(start,prior.end);if(start>=range.end){break}
  }
  if(start<range.end){out.push(new WritingStyleRange(start,range.end))};return out
}
function phase(pass:number):number{let n=pass,value=0,unit=0.5;while(n>0){value+=(n%2)*unit;n=Math.floor(n/2);unit/=2};return value}

/** A bounded number of excerpts span the full book, rather than exhausting its opening.
 * Later rounds shift within the same geographic bands and omit previously delivered ranges. */
export function writingStyleOverviewRanges(total:number,budget:number,pass:number,previous:WritingStyleRange[]=[]):WritingStyleRange[]{
  if(!Number.isSafeInteger(total)||total<0||!Number.isSafeInteger(budget)||budget<1||!Number.isSafeInteger(pass)||pass<0){throw new Error('文风取样参数无效')}
  if(!total){return []}
  const used=mergeWritingStyleRanges(previous),amount=Math.min(total,budget)
  if(total<=budget){return unused(new WritingStyleRange(0,total),used)}
  const count=Math.min(24,amount,Math.max(2,Math.floor(amount/800))),out:WritingStyleRange[]=[]
  for(let i=0;i<count;i++){
    const size=Math.floor(amount/count)+(i<amount%count?1:0)
    const at=pass===0?(count===1?0:i*(total-size)/(count-1)):((i+phase(pass))/count)*total-size/2
    const start=Math.max(0,Math.min(total-size,Math.floor(at)))
    out.push(...unused(new WritingStyleRange(start,start+size),used))
  }
  return mergeWritingStyleRanges(out)
}

export const WRITING_STYLE_OVERVIEW_NOTE:string='本次是从整份参考的不同位置分布取样，不是逐字阅读全文；各片段彼此不连续，不拼接成一段故事。概括跨片段稳定的写法，区分对白、动作、描写、心理和场景衔接中的变化。只在样本能支持时总结长线结构或伏笔，依据不足就明确说明。不要把开头的特殊叙法套给全书。'
