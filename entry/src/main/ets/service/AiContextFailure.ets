import { AiFailureDiagnostic,AiRequestFailure } from '../model/AiRequestFailure'
interface ContextErrorValue {message?:string;code?:string;type?:string}
interface ContextErrorBody {error?:ContextErrorValue;message?:string;code?:string;type?:string}
/** Only explicit provider errors qualify. Story text, generic HTTP errors and output length never do. */
export function assertAiContextAccepted(status:number,body:string,apiKey:string):void{
  if(![200,400,413,422].includes(status)){return}
  let value:ContextErrorBody
  try{value=JSON.parse(body) as ContextErrorBody}catch(_){return}
  if(value===null||typeof value!=='object'){return}
  const error=value.error??(status===200?undefined:value)
  if(error===undefined||error===null||typeof error!=='object'){return}
  const message=typeof error.message==='string'?error.message:'',code=typeof error.code==='string'?error.code:'',type=typeof error.type==='string'?error.type:''
  if(!/^(context_length_exceeded|context_window_exceeded|prompt_too_long|input_too_long)$/i.test(code)&&
    !/^(context_length_exceeded|context_window_exceeded)$/i.test(type)&&
    !/(maximum context length|context window (?:is |has been )?exceeded|prompt is too long|input (?:tokens? |length )?(?:exceeds|exceeded)|上下文(?:长度|窗口|容量).{0,12}(?:超过|超出)|输入.{0,6}(?:过长|超过.{0,6}(?:上限|限制)))/i.test(message)){return}
  const diagnostic=new AiFailureDiagnostic();diagnostic.kind='context_length';diagnostic.httpStatus=status
  const limit=/(?:maximum context length is|context (?:window|length)(?: limit)?(?: is| of|:)?)[\s:：]*(\d[\d,]*)/i.exec(message),
    prompt=/prompt is too long:\s*([\d,]+) tokens?\s*>\s*([\d,]+)/i.exec(message)
  const count=limit?.[1]??prompt?.[2]
  if(count!==undefined){const n=Number(count.replace(/,/g,''));if(Number.isSafeInteger(n)&&n>0){diagnostic.contextLimitTokens=n}}
  const info=diagnostic.contextLimitTokens===null?'':`；服务报告窗口 ${diagnostic.contextLimitTokens} Token`
  throw new AiRequestFailure(`单轮请求超出服务的上下文容量（HTTP ${status}）${info}。请在设置 → 我的 AI → 编辑核对此模型的上下文容量；输出预算也占用窗口，可按需调整。当前输入和本地资料完整保留，不是断网或回复格式错误`,diagnostic)
}
