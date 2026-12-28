import { AiFailureDiagnostic, AiRequestFailure } from '../model/AiRequestFailure'
import { assertAiContextAccepted } from './AiContextFailure'

interface HttpErrorMessage { message?: string }
interface HttpErrorBody { error?: HttpErrorMessage; message?: string }

/** HTTP failures take precedence over envelope decoding, even for empty or HTML bodies. */
export function assertAiHttpSuccess(status: number, body: string, apiKey: string): void {
  assertAiContextAccepted(status,body,apiKey)
  if (status === 0 || (status >= 200 && status < 300)) { return }
  const diagnostic = new AiFailureDiagnostic(); diagnostic.kind = 'http'; diagnostic.httpStatus = status
  let detail = ''
  try {
    const parsed = JSON.parse(body) as HttpErrorBody
    const message = parsed?.error?.message ?? parsed?.message
    if (typeof message === 'string') {
      detail = message
      if (apiKey.length > 0) { detail = detail.split(apiKey).join('[已隐藏Key]') }
      detail = detail.replace(/https?:\/\/[^\s<>"']+/gi, '[接口地址]')
        .replace(/Bearer\s+\S+/gi, 'Bearer [已隐藏]').replace(/[\x00-\x1f\x7f]+/g, ' ').trim().slice(0, 400)
    }
  } catch (_) { /* An error page is not model output or a JSON protocol failure. */ }
  if (!detail) {
    detail = !body.trim() ? '服务未返回错误说明' : /^\s*</.test(body) ? '服务或网关返回了错误页面' : '服务未返回可读取的错误说明'
  }
  const category = status === 401 || status === 403 ? '鉴权或访问权限失败，请检查账号、Key及接口权限' :
    status === 404 ? '接口或模型不存在，请检查连接地址与模型名' :
    status === 429 ? '服务限流或额度不足，请检查供应商额度与并发限制' :
    status >= 500 ? '上游服务或网关处理失败；仅凭状态码无法确定服务内部原因' : '服务拒绝了本次请求'
  throw new AiRequestFailure(`${category}（HTTP ${status}）：${detail}；未自动重试`, diagnostic)
}
