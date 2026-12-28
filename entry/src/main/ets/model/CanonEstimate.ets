import { CanonInput,CanonJobOptions,CanonSubjectReview,CANON_EXTRACTION_PROMPT } from './CanonKnowledge'
import { canonRequestText,canonReuseInstruction } from './CanonRequest'

export class CanonOutputSample { characters:number=0;text:string='';outputCharacters:number=0 }
export class CanonTokenRange { low:number=0;high:number=0 }
export class CanonCostEstimate {
  coveredEnd:number=0;remaining:number=0;reusable:number=0
  savedAttemptId:number=0;savedReady:boolean=false;savedIssue:string='';savedStart:number=0;savedEnd:number=0
  savedAdjustments:string[]=[]
  subjectReview:CanonSubjectReview|undefined=undefined
  fullCalls:number=0;fullCallsLow:number=0;fullCallsHigh:number=0;runCalls:number=0;runCallsHigh:number=0
  input:CanonTokenRange=new CanonTokenRange();output:CanonTokenRange=new CanonTokenRange()
  runInput:CanonTokenRange=new CanonTokenRange();runOutput:CanonTokenRange=new CanonTokenRange()
  fullOutputBudget:number=0;runOutputBudget:number=0;outputSamples:number=0;outputMayExceedBudget:boolean=false
}

/** Local planning heuristic, not a model tokenizer or a record of billed usage. */
export function approximateCanonTokens(text:string):number {
  const parts=text.match(/[A-Za-z0-9_]+|[\u3400-\u9fff]|[\uD800-\uDBFF][\uDC00-\uDFFF]|[^\s]/g)??[]
  let tokens=0
  for(const part of parts){tokens+=/^[A-Za-z0-9_]+$/.test(part)?Math.max(1,part.length/4):/^[\u3400-\u9fff]$/.test(part)?1.3:1}
  return Math.ceil(tokens)
}
function range(value:number):CanonTokenRange {
  const r=new CanonTokenRange();r.low=Math.floor(value*0.65);r.high=Math.ceil(value*1.6);return r
}
export function canonTokenText(value:number):string {
  return value>=10000?`${(value/10000).toFixed(1)}万`:String(value)
}
export function canonRangeText(value:CanonTokenRange):string{return `${canonTokenText(value.low)}～${canonTokenText(value.high)}`}

/** Extrapolates current directory overhead and completed output samples; future growth remains uncertain. */
export function estimateCanonCost(total:number,covered:number,options:CanonJobOptions,next:CanonInput|undefined,
  sourceSample:string,samples:CanonOutputSample[],reusableCharacters:number=0):CanonCostEstimate {
  const value=new CanonCostEstimate();value.coveredEnd=covered;value.remaining=Math.max(0,total-covered)
  const unpaid=Math.max(0,value.remaining-reusableCharacters);value.reusable=reusableCharacters>0?1:0
  if(unpaid===0){return value}
  const density=sourceSample.length>0?approximateCanonTokens(sourceSample)/sourceSample.length:1.3
  const fill=next!==undefined&&next.end<total?Math.max(0.5,Math.min(1,(next.end-next.start)/options.characters)):1
  const characters=options.characters*fill
  value.fullCalls=Math.ceil(unpaid/characters);value.fullCallsLow=Math.ceil(unpaid/options.characters)
  value.fullCallsHigh=Math.ceil(unpaid/(options.characters/2))
  const segmentLimit=options.mode==='batches'?Math.max(0,options.batches-value.reusable):Number.MAX_SAFE_INTEGER
  value.runCalls=Math.min(value.fullCalls,options.maxRequests,segmentLimit)
  value.runCallsHigh=Math.min(value.fullCallsHigh,options.maxRequests,segmentLimit)
  const payload=next===undefined?'':canonRequestText(next)
  const overhead=approximateCanonTokens(CANON_EXTRACTION_PROMPT+(next===undefined?'':canonReuseInstruction(next)))+Math.max(0,approximateCanonTokens(payload)-approximateCanonTokens(next?.text??''))+
    Math.max(0,1800-(next?.previous.text.length??0))*density+24
  value.input=range(unpaid*density+value.fullCalls*overhead)
  const runCharacters=Math.min(unpaid,value.runCalls*characters)
  value.runInput=range(runCharacters*density+value.runCalls*overhead)
  let sampleCharacters=0,outputTokens=0
  for(const sample of samples){if(sample.characters>0&&sample.text.length>0){sampleCharacters+=sample.characters
    outputTokens+=approximateCanonTokens(sample.text)*Math.max(1,sample.outputCharacters/sample.text.length);value.outputSamples++}}
  if(sampleCharacters>0){
    const outputDensity=outputTokens/sampleCharacters
    value.output=range(unpaid*outputDensity);value.runOutput=range(runCharacters*outputDensity)
    value.outputMayExceedBudget=outputDensity*characters>options.tokens
  }
  value.fullOutputBudget=value.fullCallsHigh*options.tokens;value.runOutputBudget=value.runCallsHigh*options.tokens
  return value
}
