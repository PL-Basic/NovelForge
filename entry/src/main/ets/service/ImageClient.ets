import { http } from '@kit.NetworkKit'

import { ImageApiConfig, ImageReference, ImageWireRequest, buildImageRequest, parseImageResponse } from './ImageProtocol'
import { ImageOperation } from './ImageOperation'
export { ImageApiConfig } from './ImageProtocol'

export interface ImageTransportResponse { status: number; text: string }
export interface ImageTransport { send(wire: ImageWireRequest, key: string, operation: ImageOperation): Promise<ImageTransportResponse> }

class HttpImageTransport implements ImageTransport {
  async send(wire: ImageWireRequest, key: string, operation: ImageOperation): Promise<ImageTransportResponse> {
    operation.check()
    const request = http.createHttp()
    try {
      const headers: Record<string, string> = { 'Content-Type': 'application/json' }
      if (wire.protocol === 'gemini') { headers['x-goog-api-key'] = key } else { headers['Authorization'] = `Bearer ${key}` }
      const response = await operation.wait(request.request(wire.endpoint, {
        method: http.RequestMethod.POST, header: headers, extraData: wire.body,
        expectDataType: http.HttpDataType.STRING, connectTimeout: 15000, readTimeout: 90000, maxLimit: 30 * 1024 * 1024
      }))
      return { status: response.responseCode, text: String(response.result) }
    } catch (_) {
      operation.check()
      // Native errors can include credentials or addresses; expose a stable diagnostic.
      throw new Error('生图网络连接失败或等待超时，请检查网络与服务地址；服务可能已接收请求，重试前请留意用量')
    } finally { request.destroy() }
  }
}

export class ImageClient {
  private readonly config: ImageApiConfig
  private readonly transport: ImageTransport
  constructor(config: ImageApiConfig, transport: ImageTransport = new HttpImageTransport()) { this.config = config; this.transport = transport }
  async generate(prompt: string, operation: ImageOperation = new ImageOperation(), reference?: ImageReference): Promise<string> {
    operation.check()
    const wire = buildImageRequest(this.config, prompt, reference)
    const response = await this.transport.send(wire, this.config.apiKey.trim(), operation)
    operation.check()
    return parseImageResponse(response.status, response.text, this.config)
  }
}
