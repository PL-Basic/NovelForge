import { fileIo } from '@kit.CoreFileKit'
import { mindSporeLite } from '@kit.MindSporeLiteKit'
import { EdgeTextRequest, EdgeTextResult } from '../model/EdgeTextTask'
import { QwenTokenizer, QwenTokenizerData } from './QwenTokenizer'
import { encodeQwenIntegers, qwenAttentionMask, appendQwenKv, selectQwenToken } from './QwenTensorCodec'

function namedInput(inputs: mindSporeLite.MSTensor[], name: string): mindSporeLite.MSTensor {
  const input = inputs.find((item: mindSporeLite.MSTensor) => item.name === name)
  if (input === undefined) {
    throw new Error(`端侧模型缺少输入：${name}`)
  }
  return input
}

function setIntegerInput(input: mindSporeLite.MSTensor, values: number[]): void {
  if (input.dtype !== mindSporeLite.DataType.NUMBER_TYPE_INT32 &&
    input.dtype !== mindSporeLite.DataType.NUMBER_TYPE_INT64) {
    throw new Error(`端侧模型整数输入类型不支持：${input.name}`)
  }
  const data = encodeQwenIntegers(values, input.dtype === mindSporeLite.DataType.NUMBER_TYPE_INT64)
  if (data.byteLength !== input.dataSize) {
    throw new Error(`端侧模型输入大小不符：${input.name}`)
  }
  input.setData(data)
}

/** 仅在 EdgeTextWorker 中调用。每个任务从空 KV 开始，不共享小说片段/角色的私有上下文。 */
export async function generateQwenText(request: EdgeTextRequest): Promise<EdgeTextResult> {
  const started = Date.now()
  const checkRunning = (): void => {
    if (request.cancellationSignal !== undefined && Atomics.load(new Int32Array(request.cancellationSignal), 0) !== 0) {
      throw new Error('端侧任务已取消')
    }
    if (Date.now() - started >= request.timeoutMilliseconds) {
      throw new Error('端侧文本任务超时')
    }
  }
  checkRunning()
  if (!Number.isInteger(request.maxNewTokens) || request.maxNewTokens < 1 || request.maxNewTokens > 512) {
    throw new Error('端侧任务输出 token 预算无效')
  }
  // 此实现按短片段工作，避免长小说在 BPE 预切分中占用无限时间。
  if (request.system.length + request.text.length > 8192) {
    throw new Error('端侧任务文本过长，请先分块；不会静默截断原文')
  }
  let tokenizerJson = ''
  try {
    tokenizerJson = await fileIo.readText(request.tokenizerPath)
  } catch (_) {
    throw new Error('端侧分词文件无法读取，请先安装完整的分词资产')
  }
  checkRunning()
  const tokenizer = new QwenTokenizer(JSON.parse(tokenizerJson) as QwenTokenizerData)
  const inputIds = tokenizer.encodeChat(request.system, request.text)
  const tokenizerMilliseconds = Date.now() - started
  const modelStarted = Date.now()
  checkRunning()
  const context: mindSporeLite.Context = { target: ['cpu'], cpu: { threadNum: 2 } }
  const model = await mindSporeLite.loadModelFromFile(request.modelPath, context)
  checkRunning()
  const loadMilliseconds = Date.now() - modelStarted
  const inputs = model.getInputs()
  const tokenInput = namedInput(inputs, 'input_ids')
  const maskInput = namedInput(inputs, 'attention_mask')
  const positionInput = namedInput(inputs, 'position_ids')
  const cacheInput = namedInput(inputs, 'past_key_values')
  const shape = cacheInput.shape
  if (inputs.length !== 4 || tokenInput.elementNum !== 1 || positionInput.elementNum !== 1 ||
    shape.length !== 4 || shape[0] !== 1 || shape[1] !== 96 || shape[3] !== 64 ||
    cacheInput.dtype !== mindSporeLite.DataType.NUMBER_TYPE_FLOAT32) {
    throw new Error('端侧模型不是已验证的 Qwen2.5-0.5B 固定 KV / FP32 输入契约')
  }
  const capacity = shape[2]
  if (inputIds.length + request.maxNewTokens > capacity) {
    throw new Error(`端侧模型上下文容量不足：输入 ${inputIds.length} + 输出预算 ${request.maxNewTokens} > ${capacity}；请重新分块，不会丢弃原文`)
  }
  const cache = new Float32Array(cacheInput.elementNum)
  let position = 0
  const runToken = async (token: number): Promise<number> => {
    checkRunning()
    setIntegerInput(tokenInput, [token])
    setIntegerInput(positionInput, [position])
    setIntegerInput(maskInput, qwenAttentionMask(capacity, position))
    cacheInput.setData(cache.buffer)
    const outputs = await model.predict(inputs)
    checkRunning()
    const logits = outputs.find((item: mindSporeLite.MSTensor) => item.elementNum === 151936)
    const nextCache = outputs.find((item: mindSporeLite.MSTensor) =>
      item.shape.length === 4 && item.shape[1] === 96 && item.shape[2] === 1 && item.shape[3] === 64)
    if (logits === undefined || nextCache === undefined ||
      logits.dtype !== mindSporeLite.DataType.NUMBER_TYPE_FLOAT32 ||
      nextCache.dtype !== mindSporeLite.DataType.NUMBER_TYPE_FLOAT32) {
      throw new Error('端侧模型输出不符合 logits / 增量 KV 契约')
    }
    appendQwenKv(cache, new Float32Array(nextCache.getData()), 96, capacity, 64, position)
    position++
    return selectQwenToken(new Float32Array(logits.getData()))
  }
  console.info(`EDGE_TEXT_PREFILL_START inputTokens=${inputIds.length} cache=${capacity}`)
  const prefillStarted = Date.now()
  let next = 0
  for (const token of inputIds) {
    next = await runToken(token)
  }
  const prefillMilliseconds = Date.now() - prefillStarted
  const decodeStarted = Date.now()
  const generated: number[] = []
  let stopReason: 'eos' | 'token_limit' = 'token_limit'
  while (generated.length < request.maxNewTokens) {
    if (next === 151645 || next === 151643) {
      stopReason = 'eos'
      break
    }
    generated.push(next)
    if (generated.length < request.maxNewTokens) {
      next = await runToken(next)
    }
  }
  const result: EdgeTextResult = {
    text: tokenizer.decode(generated), inputTokens: inputIds.length, outputTokens: generated.length,
    tokenizerMilliseconds: tokenizerMilliseconds, loadMilliseconds: loadMilliseconds,
    prefillMilliseconds: prefillMilliseconds, decodeMilliseconds: Date.now() - decodeStarted,
    totalMilliseconds: Date.now() - started, cacheCapacity: capacity, stopReason: stopReason
  }
  return result
}
