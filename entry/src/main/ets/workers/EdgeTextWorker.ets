import { worker, MessageEvents } from '@kit.ArkTS'
import { EdgeTextRequest, EdgeTextResponse } from '../model/EdgeTextTask'
import { generateQwenText } from '../service/QwenTextInference'

const port = worker.workerPort
let started = false
port.onmessage = async (event: MessageEvents): Promise<void> => {
  // 一个 Worker 只承接一个任务，结束后由宿主终止，释放 native 模型环境。
  if (started) {
    return
  }
  started = true
  const request = event.data as EdgeTextRequest
  try {
    const result = await generateQwenText(request)
    const response: EdgeTextResponse = { requestId: request.requestId, result: result, error: '' }
    port.postMessage(response)
  } catch (error) {
    if (request.cancellationSignal !== undefined && Atomics.load(new Int32Array(request.cancellationSignal), 0) !== 0) {
      // 宿主已结束任务并申请销毁线程，不再回传过期结果。
      return
    }
    const response: EdgeTextResponse = {
      requestId: request.requestId, error: error instanceof Error ? error.message : String(error)
    }
    port.postMessage(response)
  }
}
