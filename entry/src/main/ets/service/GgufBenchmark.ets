import * as nativeGguf from 'libnovelforge_gguf.so'

export interface GgufRequest {
  system: string
  text: string
  sourceId: string
  capacity: number
  maxNewTokens: number
  threads: number
  timeoutMilliseconds: number
  tokenizerCases?: string[]
}

export interface GgufResult {
  error?: string
  elapsedMilliseconds?: number
  backend: string
  sourceId: string
  text: string
  inputTokens: number
  outputTokens: number
  inputIds: number[]
  generatedIds: number[]
  tokenizerIds?: number[][]
  cacheCapacity: number
  threads: number
  modelFileBytes: number
  stopReason: string
  modelLoadMilliseconds: number
  tokenizerMilliseconds: number
  contextMilliseconds: number
  prefillMilliseconds: number
  decodeMilliseconds: number
  totalMilliseconds: number
  sampledMaxPssKb: number
  sampledMaxRssKb: number
  sampledMaxSwapPssKb: number
  kernelMaxRssKb: number
  memorySamples: number
}

export interface GgufCpuFeatures {
  dotprod: boolean
  fp16Vector: boolean
}

/** 独立评估接缝，尚未装配到生产小说导入；原生异步工作不占用 ArkUI 主线程。 */
export class GgufBenchmark {
  static cpuFeatures(): GgufCpuFeatures {
    return JSON.parse(nativeGguf.cpuFeatures()) as GgufCpuFeatures
  }

  static cancel(): void {
    nativeGguf.cancel()
  }

  static currentPhase(): string {
    return nativeGguf.currentPhase()
  }

  static async run(modelPath: string, request: GgufRequest): Promise<GgufResult> {
    // 与官方 tokenizer.json 的 NFC normalizer 对齐，原文定位仍使用未改写的来源文本。
    const normalized: GgufRequest = {
      system: request.system.normalize('NFC'), text: request.text.normalize('NFC'),
      sourceId: request.sourceId, capacity: request.capacity, maxNewTokens: request.maxNewTokens,
      threads: request.threads, timeoutMilliseconds: request.timeoutMilliseconds,
      tokenizerCases: request.tokenizerCases?.map((text: string) => text.normalize('NFC'))
    }
    const result = JSON.parse(await nativeGguf.benchmark(modelPath, JSON.stringify(normalized))) as GgufResult
    if (typeof result.error === 'string') { throw new Error(result.error) }
    return result
  }
}
