import { AiConnectionOptions, copyAiOptions } from './AiConnectionOptions'

export const DEFAULT_REPLY_OUTPUT_TOKENS: number = 16384
export const REPLY_OUTPUT_TOKEN_PRESETS: string[] = ['', '2048', '4096', '8192', '16384', '32768', '65536']

export function parseReplyOutputTokens(value: string): number | undefined {
  const text=value.trim()
  if(!text){return undefined}
  const tokens=Number(text)
  if(!/^\d+$/.test(text) || !Number.isSafeInteger(tokens) || tokens<1 || tokens>1000000){
    throw new Error('输出预算请填写 1～1000000 的整数 Token')
  }
  return tokens
}

export function replyOutputBudgetLabel(value: string): string {
  if(!value.trim()){return '跟随当前 AI'}
  const tokens=Number(value)
  return Number.isSafeInteger(tokens) && tokens>0 && tokens%1024===0 ? `${tokens/1024}K Token` : `${value} Token`
}

/** 只覆盖本轮正文选项，保留原连接默认值和其他参数；资料助手使用独立配置。 */
export function replyOutputConnectionOptions(source: AiConnectionOptions | undefined, value: string): AiConnectionOptions {
  const options=copyAiOptions(source)
  const tokens=parseReplyOutputTokens(value)
  if(tokens!==undefined){options.maxTokens=String(tokens)}
  return options
}
