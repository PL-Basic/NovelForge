/** 固定 KV 模型使用小端 int32/int64；不用 BigInt，避免 ArkTS 的整数接口差异。 */
export function encodeQwenIntegers(values: number[], int64: boolean): ArrayBuffer {
  const width = int64 ? 8 : 4
  const buffer = new ArrayBuffer(values.length * width)
  const view = new DataView(buffer)
  for (let index = 0; index < values.length; index++) {
    const value = values[index]
    if (!Number.isInteger(value) || value < 0 || value > 2147483647) {
      throw new Error('端侧输入必须是非负 int32 范围整数')
    }
    view.setUint32(index * width, value, true)
    if (int64) {
      view.setUint32(index * width + 4, 0, true)
    }
  }
  return buffer
}

/** 前 position 个缓存槽有效，当前 token 位于固定缓存后的最后一个槽。 */
export function qwenAttentionMask(cacheLength: number, position: number): number[] {
  if (!Number.isInteger(position) || position < 0 || position >= cacheLength) {
    throw new Error('端侧上下文容量不足，请缩小当前处理片段')
  }
  const mask: number[] = new Array<number>(cacheLength + 1).fill(0)
  for (let index = 0; index < position; index++) {
    mask[index] = 1
  }
  mask[cacheLength] = 1
  return mask
}

/** out_key_values 只包含本次 token；按 channel 写入对应时间槽，不能直接覆盖整个缓存。 */
export function appendQwenKv(cache: Float32Array, next: Float32Array, channels: number,
  cacheLength: number, headSize: number, position: number): void {
  qwenAttentionMask(cacheLength, position)
  if (cache.length !== channels * cacheLength * headSize || next.length !== channels * headSize) {
    throw new Error('端侧 KV 输出形状与模型契约不符')
  }
  for (let channel = 0; channel < channels; channel++) {
    cache.set(next.subarray(channel * headSize, (channel + 1) * headSize),
      (channel * cacheLength + position) * headSize)
  }
}

/** 辅助模型采用确定性 greedy 解码，遇到异常 logits 立即回退，不把坏数据写入索引。 */
export function selectQwenToken(logits: Float32Array): number {
  let selected = -1
  let best = Number.NEGATIVE_INFINITY
  for (let index = 0; index < logits.length; index++) {
    const value = logits[index]
    if (Number.isNaN(value) || value === Number.POSITIVE_INFINITY) {
      throw new Error('端侧模型返回无效 logits')
    }
    if (value > best) {
      best = value
      selected = index
    }
  }
  if (selected < 0) {
    throw new Error('端侧模型没有可用输出 token')
  }
  return selected
}
