import { fileIo } from '@kit.CoreFileKit'
import { mindSporeLite } from '@kit.MindSporeLiteKit'

/** 真实模型加载检查结果；不把模型实例长期保存在页面或导入任务中。 */
export class EdgeModelInspection {
  modelPath: string
  loaded: boolean
  modelBytes: number
  inputCount: number
  loadMilliseconds: number
  inferenceMilliseconds: number
  outputCount: number
  error: string

  constructor(modelPath: string, loaded: boolean, modelBytes: number, inputCount: number, loadMilliseconds: number, error: string = '', inferenceMilliseconds: number = 0, outputCount: number = 0) {
    this.modelPath = modelPath
    this.loaded = loaded
    this.modelBytes = modelBytes
    this.inputCount = inputCount
    this.loadMilliseconds = loadMilliseconds
    this.error = error
    this.inferenceMilliseconds = inferenceMilliseconds
    this.outputCount = outputCount
  }
}

/**
 * 默认只做模型加载基准；显式开启 runInference 时执行一次输入张量探针。
 * 分词、KV cache 编码和结果解码仍需在模型契约确认后接入，失败时继续使用正则处理器。
 */
export async function inspectEdgeModel(modelPath: string, runInference: boolean = false): Promise<EdgeModelInspection> {
  const normalizedPath = modelPath.trim()
  if (normalizedPath.length === 0) {
    return new EdgeModelInspection('', false, 0, 0, 0, '未提供 .ms 模型路径')
  }
  const startedAt = Date.now()
  try {
    const stat = await fileIo.stat(normalizedPath)
    const model = await mindSporeLite.loadModelFromFile(normalizedPath)
    const inputs = model.getInputs()
    if (!runInference) {
      return new EdgeModelInspection(normalizedPath, true, stat.size, inputs.length, Date.now() - startedAt)
    }
    for (const input of inputs) {
      input.setData(new ArrayBuffer(input.dataSize))
    }
    const inferenceStartedAt = Date.now()
    const outputs = await model.predict(inputs)
    return new EdgeModelInspection(normalizedPath, true, stat.size, inputs.length, inferenceStartedAt - startedAt, '', Date.now() - inferenceStartedAt, outputs.length)
  } catch (error) {
    const detail = error instanceof Error ? error.message : String(error)
    return new EdgeModelInspection(normalizedPath, false, 0, 0, Date.now() - startedAt, detail)
  }
}
