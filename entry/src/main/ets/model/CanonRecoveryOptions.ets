/** Recovery budgets are independent from extraction and never contain credentials. */
export class CanonRecoveryOptions {
  automatic:boolean=true
  connectionId:string=''
  tokens:number=16384
  timeout:number=0
  attempts:number=5
  maxRequests:number=0
}

export function validateCanonRecoveryOptions(value:CanonRecoveryOptions):void {
  if(!Number.isSafeInteger(value.tokens)||value.tokens<1||value.tokens>1000000){throw new Error('恢复输出预算请输入1～1000000 Token')}
  if(!Number.isSafeInteger(value.timeout)||value.timeout<0||value.timeout>2147483){throw new Error('恢复等待秒数请输入0～2147483；0为不限时')}
  if(!Number.isSafeInteger(value.attempts)||value.attempts<1||value.attempts>1000000){throw new Error('每段补正次数请输入1～1000000')}
  if(!Number.isSafeInteger(value.maxRequests)||value.maxRequests<0||value.maxRequests>1000000){throw new Error('恢复总请求上限请输入0～1000000；0为仅按每段次数限制')}
}
