import { mindSporeLite } from '@kit.MindSporeLiteKit'

/** 端侧探针结果；它只描述运行时能力，不代表某个模型已经成功加载。 */
export class EdgeInferenceProfile {
  runtimeAvailable: boolean
  nnrtDeviceCount: number
  deviceNames: string[]
  recommendation: string
  error: string

  constructor(runtimeAvailable: boolean, nnrtDeviceCount: number, deviceNames: string[], recommendation: string, error: string = '') {
    this.runtimeAvailable = runtimeAvailable
    this.nnrtDeviceCount = nnrtDeviceCount
    this.deviceNames = deviceNames
    this.recommendation = recommendation
    this.error = error
  }
}

/**
 * 查询目标机的 MindSpore Lite NNRT 设备。
 * 调用失败时保留具体原因并继续使用已有正则提取器；CPU 推理仍需单独加载模型验证。
 */
export function probeEdgeInference(): EdgeInferenceProfile {
  try {
    const descriptions = mindSporeLite.getAllNNRTDeviceDescriptions()
    const names: string[] = []
    for (let index = 0; index < descriptions.length; index++) {
      const name = descriptions[index].deviceName().trim()
      names.push(`${name || '未命名设备'} (type=${descriptions[index].deviceType()}, id=${descriptions[index].deviceID().toString()})`)
    }
    if (names.length > 0) {
      return new EdgeInferenceProfile(true, descriptions.length, names, 'NNRT 枚举成功；需继续测试真实模型，当前保留正则提取器')
    }
    return new EdgeInferenceProfile(true, 0, [], '未发现 NNRT 设备；CPU 模型加载尚未验证，当前保留正则提取器')
  } catch (error) {
    const detail = error instanceof Error ? error.message : String(error)
    return new EdgeInferenceProfile(false, 0, [], 'NNRT 枚举失败；CPU 模型加载尚未验证，当前保留正则提取器', detail)
  }
}
