import { util } from '@kit.ArkTS'
import { CivitaiClient, civitaiTokenScope } from './CivitaiClient'
import { CivitaiStore, CivitaiJob } from './CivitaiStore'
import { CivitaiPreset, CivitaiQuote, CivitaiResult, buildCivitaiBody, requireCivitaiQuote, validateCivitaiSubmission } from './CivitaiProtocol'
import { ImageLibraryStore } from './ImageLibraryStore'
import { ImageOperation } from './ImageOperation'
import { safeImageMessage } from './ImageProtocol'

export class CivitaiGenerationService {
  private readonly store: CivitaiStore
  private readonly library: ImageLibraryStore
  private readonly client: CivitaiClient
  private readonly token: string
  private static readonly active: Set<string> = new Set<string>()
  constructor(store: CivitaiStore, library: ImageLibraryStore, token: string, client?: CivitaiClient) {
    this.store = store; this.library = library; this.token = token; this.client = client ?? new CivitaiClient(token)
  }
  async preview(preset: CivitaiPreset, prompt: string, operation: ImageOperation): Promise<CivitaiQuote> {
    const body = buildCivitaiBody(preset, prompt)
    const scope = await civitaiTokenScope(this.token)
    const result = await this.client.preview(body, operation)
    return { body, scope, at: Date.now(), cost: result.cost, insufficient: result.insufficient, breakdown: result.breakdown }
  }
  async create(preset: CivitaiPreset, prompt: string, storyId: string, quote: CivitaiQuote, operation: ImageOperation, onCreated?: (job: CivitaiJob) => void): Promise<CivitaiJob> {
    const scope = await civitaiTokenScope(this.token)
    requireCivitaiQuote(quote, buildCivitaiBody(preset, prompt), scope, Date.now()); operation.check()
    const job = new CivitaiJob(); job.id = `nf-${util.generateRandomUUID()}`
    job.request = buildCivitaiBody(preset, prompt, job.id); job.tokenScope = scope
    job.prompt = prompt.trim(); job.model = preset.model; job.style = preset.title; job.storyId = storyId; job.estimated = quote.cost
    await this.store.create(job)
    onCreated?.(job)
    return await this.resume(job.id, operation, true)
  }
  /** Only explicit submission confirmation can re-POST. Known IDs always use GET. */
  async resume(id: string, operation: ImageOperation, confirmSubmission: boolean = false): Promise<CivitaiJob> {
    if (CivitaiGenerationService.active.has(id)) { throw new Error('这个任务正在处理，请稍候') }
    CivitaiGenerationService.active.add(id)
    try {
      let job = await this.store.get(id)
      operation.check()
      if (job.tokenScope !== await civitaiTokenScope(this.token)) { throw new Error('Token 与创建任务时不一致，请恢复原 Token 后再查询') }
      if (job.state === 'saved' || ['failed', 'expired', 'canceled'].indexOf(job.state) >= 0) { return job }
      let result: CivitaiResult
      if (job.workflowId) { result = await this.client.query(job.workflowId, operation) }
      else {
        if (!confirmSubmission) { throw new Error('提交结果未确认；请使用“确认提交结果”，可能开始计费') }
        validateCivitaiSubmission(job.request, job.id, job.prompt, job.model)
        result = await this.client.submit(job.request, operation)
      }
      job = await this.store.result(id, result)
      if (job.state === 'succeeded') {
        const existing = await this.library.findBySourceJob(`civitai:${job.id}`)
        operation.check()
        if (existing) {
          if (existing.prompt !== job.prompt || existing.model !== job.model || existing.generationMetadata !== job.request) { throw new Error('已保存图片与任务参数不一致，已停止恢复') }
          await this.store.saved(id, existing.id); return await this.store.get(id)
        }
        if (!result.imageUrl) { throw new Error('远端生成完成，但未提供可下载的图片；请稍后查询，或到平台检查结果权限') }
        const item = await this.library.saveGenerated(result.imageUrl, job.prompt, job.model, operation, undefined, `civitai:${job.id}`, job.request)
        await this.store.saved(id, item.id); job = await this.store.get(id)
      }
      return job
    } catch (error) {
      const message = safeImageMessage(error instanceof Error ? error.message : '任务处理失败', this.token)
      await this.store.error(id, message)
      throw new Error(message)
    } finally { CivitaiGenerationService.active.delete(id) }
  }
}
