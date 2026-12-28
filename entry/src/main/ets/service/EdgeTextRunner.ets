import { worker, MessageEvents, ErrorEvent } from '@kit.ArkTS'
import { EdgeTextRequest, EdgeTextResponse, EdgeTextResult } from '../model/EdgeTextTask'

/** 端侧文本任务宿主。页面只接收普通结果，取消/超时后不会再接收旧任务输出。 */
export class EdgeTextRunner {
  private static occupied: worker.ThreadWorker | undefined
  private static idle: Promise<void> = Promise.resolve()
  private cancelPending: (() => void) | undefined
  private readonly workerPath: string

  constructor(workerPath: string = '../workers/EdgeTextWorker.ets') {
    this.workerPath = workerPath
  }

  async generate(request: EdgeTextRequest): Promise<EdgeTextResult> {
    if (EdgeTextRunner.occupied !== undefined) {
      throw new Error('端侧模型已有任务在运行，请等待或取消当前任务')
    }
    if (!Number.isFinite(request.timeoutMilliseconds) || request.timeoutMilliseconds < 1 ||
      request.modelPath.trim().length === 0 || request.tokenizerPath.trim().length === 0 ||
      request.requestId.length === 0) {
      throw new Error('端侧任务配置不完整或超时无效')
    }
    const thread = new worker.ThreadWorker(this.workerPath, { name: 'NovelForgeEdgeText' })
    const cancellationSignal = new SharedArrayBuffer(4)
    const signal = new Int32Array(cancellationSignal)
    const message: EdgeTextRequest = {
      requestId: request.requestId, modelPath: request.modelPath, tokenizerPath: request.tokenizerPath,
      system: request.system, text: request.text, maxNewTokens: request.maxNewTokens,
      timeoutMilliseconds: request.timeoutMilliseconds, cancellationSignal: cancellationSignal
    }
    EdgeTextRunner.occupied = thread
    let release: () => void = (): void => {}
    EdgeTextRunner.idle = new Promise<void>((resolve) => { release = resolve })
    return await new Promise<EdgeTextResult>((resolve, reject) => {
      let settled = false
      let timer = 0
      let completedResult: EdgeTextResult | undefined
      const finish = (result?: EdgeTextResult, error: string = ''): void => {
        if (settled) {
          return
        }
        settled = true
        if (result === undefined) {
          Atomics.store(signal, 0, 1)
        }
        clearTimeout(timer)
        this.cancelPending = undefined
        // SDK 的 Model 没有显式 dispose；结束线程才有明确的 native 环境生命周期边界。
        if (result !== undefined) {
          // 正常完成要等线程退出再交付，调用者 await 后可立即开始下一项。
          completedResult = result
        } else {
          reject(new Error(error))
        }
        thread.terminate()
      }
      thread.onexit = (): void => {
        if (EdgeTextRunner.occupied === thread) {
          EdgeTextRunner.occupied = undefined
        }
        release()
        if (completedResult !== undefined) {
          resolve(completedResult)
        } else if (!settled) {
          settled = true
          clearTimeout(timer)
          this.cancelPending = undefined
          reject(new Error('端侧模型线程提前退出'))
        }
      }
      thread.onmessage = (event: MessageEvents): void => {
        const response = event.data as EdgeTextResponse
        if (response.requestId !== request.requestId) {
          return
        }
        finish(response.result, response.error)
      }
      thread.onerror = (event: ErrorEvent): void => finish(undefined, event.message)
      thread.onAllErrors = (event: ErrorEvent): void => finish(undefined, event.message)
      thread.onmessageerror = (): void => finish(undefined, '端侧任务消息传输失败')
      this.cancelPending = (): void => finish(undefined, '端侧任务已取消')
      timer = setTimeout(() => finish(undefined, '端侧文本任务超时'), request.timeoutMilliseconds)
      try {
        thread.postMessage(message)
      } catch (error) {
        finish(undefined, error instanceof Error ? error.message : String(error))
      }
    })
  }

  cancel(): void {
    if (this.cancelPending !== undefined) {
      this.cancelPending()
    }
  }

  /** 取消会先丢弃结果；等待退出后，队列才能安全启动下一次 native 模型加载。 */
  async waitForIdle(): Promise<void> {
    await EdgeTextRunner.idle
  }
}
