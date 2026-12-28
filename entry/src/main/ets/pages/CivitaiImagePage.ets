import { router } from '@kit.ArkUI'
import { ApiKeyStore } from '../service/ApiKeyStore'
import { CivitaiStore, CivitaiJob } from '../service/CivitaiStore'
import { CivitaiPreset, CivitaiQuote, civitaiStatus, civitaiTerminal } from '../service/CivitaiProtocol'
import { CivitaiGenerationService } from '../service/CivitaiGenerationService'
import { ImageLibraryStore } from '../service/ImageLibraryStore'
import { ImageOperation } from '../service/ImageOperation'
import { ImageLibraryItem } from '../model/ImageLibraryItem'
import { imageDisplaySource } from '../service/ImageDisplay'
import { ConversationStore } from '../service/ConversationStore'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'

interface CivitaiPageParams { prompt?: string; storyId?: string }

@Entry
@Component
struct CivitaiImagePage {
  @State tab: number = 0
  @State style: string = 'illustration'
  @State preset: CivitaiPreset = new CivitaiPreset()
  @State prompt: string = ''
  @State status: string = ''
  @State busy: boolean = false
  @State quote: CivitaiQuote | undefined = undefined
  @State jobs: CivitaiJob[] = []
  @State more: boolean = false
  @State job: CivitaiJob | undefined = undefined
  @State image: ImageLibraryItem | undefined = undefined
  @State displayState: string = ''
  @State tokenReady: boolean = false
  private store: CivitaiStore | undefined
  private library: ImageLibraryStore | undefined
  private work: Promise<void> = Promise.resolve()
  private operation: ImageOperation | undefined
  private leaving: boolean = false
  private storyId: string = ''

  aboutToAppear(): void {
    this.store = new CivitaiStore(getContext(this)); this.library = new ImageLibraryStore(getContext(this))
    const params = router.getParams() as CivitaiPageParams
    this.prompt = params?.prompt ?? ''; this.storyId = params?.storyId ?? ''
  }
  onPageShow(): void { this.run(async () => { this.preset = await this.store!.preset(this.style); this.tokenReady = !!(await this.token()); this.quote = undefined; await this.loadJobs() }) }
  onPageHide(): void { this.operation?.cancel() }
  aboutToDisappear(): void { this.leaving = true; this.operation?.cancel(); this.close() }
  private async close(): Promise<void> { await this.work; await this.store?.close(); await this.library?.close() }
  private async token(): Promise<string> { return await ApiKeyStore.read(getContext(this), 'CivitaiApi') }
  private run(action: () => Promise<void>): void {
    if (this.busy || this.leaving) { return }; this.busy = true; this.operation = new ImageOperation(); this.work = this.perform(action)
  }
  private async perform(action: () => Promise<void>): Promise<void> {
    try { await action() }
    catch (error) { if (!this.leaving) { this.status = error instanceof Error ? error.message : '操作失败，请重试' } }
    finally { if (!this.leaving) { this.busy = false }; this.operation = undefined }
  }
  private async loadJobs(append: boolean = false): Promise<void> {
    const last = append ? this.jobs[this.jobs.length - 1] : undefined
    const rows = await this.store!.list(last?.createdAt ?? 0, last?.id ?? '')
    if (!this.leaving) { this.jobs = append ? this.jobs.concat(rows) : rows; this.more = rows.length === 20 }
  }
  private async service(): Promise<CivitaiGenerationService> { return new CivitaiGenerationService(this.store!, this.library!, await this.token()) }
  private async preview(): Promise<void> {
    this.quote = undefined; this.status = '正在向 Civitai 查询费用，本次不生成图片…'
    const quote = await (await this.service()).preview(this.preset, this.prompt, this.operation!)
    if (!this.leaving) { this.quote = quote; this.status = quote.insufficient ? '余额不足，不能生成；可稍后充值后重新预估' : '费用预览已返回；确认后点击生成才会提交付费任务' }
  }
  private async generate(): Promise<void> {
    if (!this.quote) { throw new Error('请先预估费用') }
    const quote = this.quote; this.quote = undefined; this.image = undefined
    const service = await this.service()
    try {
      const job = await service.create(this.preset, this.prompt, this.storyId, quote, this.operation!, (created: CivitaiJob) => { if (!this.leaving) { this.job = created } })
      await this.watch(service, job)
    } finally { if (this.job) { this.job = await this.store!.get(this.job.id) }; await this.loadJobs() }
  }
  private async openJob(job: CivitaiJob): Promise<void> {
    this.job = await this.store!.get(job.id); this.image = undefined
    this.status = civitaiStatus(this.job.state)
    if (this.job.state === 'saved') { await this.showSaved(this.job) }
  }
  private async resume(confirmSubmission: boolean): Promise<void> {
    if (!this.job) { return }
    const service = await this.service()
    try { await this.watch(service, await service.resume(this.job.id, this.operation!, confirmSubmission)) }
    finally { if (this.job) { this.job = await this.store!.get(this.job.id) }; await this.loadJobs() }
  }
  private async watch(service: CivitaiGenerationService, first: CivitaiJob): Promise<void> {
    let job = first; const started = Date.now()
    while (true) {
      if (!this.leaving) { this.job = job; this.status = civitaiStatus(job.state) }
      if (job.state === 'saved') { await this.showSaved(job); return }
      if (civitaiTerminal(job.state)) { return }
      if (Date.now() - started > 60000) { this.status = '任务仍在远端运行，已停止本次等待；可从任务记录继续查询，不会重新生成'; return }
      const timer = new Promise<void>((resolve) => { setTimeout(resolve, 3000) })
      await this.operation!.wait(timer); this.operation!.check()
      job = await service.resume(job.id, this.operation!)
    }
  }
  private async showSaved(job: CivitaiJob): Promise<void> {
    try {
      const image = await this.library!.get(job.imageId)
      if (!this.leaving) { this.image = image; this.displayState = '正在加载图片…' }
    } catch (_) { if (!this.leaving) { this.status = '任务已保存，但图片已从图片库移出或暂时不可读；不会重新生成' } }
  }
  private async useAsCover(): Promise<void> {
    const job = this.job; const image = this.image
    if (!job?.storyId || !image) { return }
    const store = new ConversationStore(getContext(this))
    try { await store.init(); await store.updateStoryCover(job.storyId, image.uri); this.status = '已设为这个任务所属故事的封面' } finally { await store.close() }
  }
  private settings(editPreset: boolean = false): void { router.pushUrl({ url: 'pages/CivitaiSettingsPage', params: { style: editPreset ? this.style : '' } }) }

  build() {
    Column() {
      PageHeader({ title: 'Civitai 生图', back: true, onBack: () => router.back(),
        action: this.busy ? '' : '设置', actionId: 'civitaiSettings', onAction: () => this.settings() })
      Row({ space: 8 }) {
        Button('生成图片', { type: ButtonType.Normal }).id('civitaiGenerateTab').layoutWeight(1).height(36).borderRadius(0).enabled(!this.busy)
          .backgroundColor(this.tab === 0 ? AppTheme.accentSoft : AppTheme.surface).fontColor(AppTheme.ink).onClick(() => this.tab = 0)
        Button('任务记录', { type: ButtonType.Normal }).id('civitaiTasksTab').layoutWeight(1).height(36).borderRadius(0).enabled(!this.busy)
          .backgroundColor(this.tab === 1 ? AppTheme.accentSoft : AppTheme.surface).fontColor(AppTheme.ink).onClick(() => { this.tab = 1; this.run(async () => await this.loadJobs()) })
      }.width('100%').padding({ left: 16, right: 16, bottom: 8 })
      Scroll() {
        Column({ space: 12 }) {
          if (this.tab === 0) {
            Row({ space: 10 }) {
              Text('画风').fontSize(14)
              Select([{ value: '漫画插画' }, { value: '写实摄影' }]).id('civitaiStyle').borderRadius(0).layoutWeight(1).height(40)
                .selected(this.style === 'realistic' ? 1 : 0).value(this.style === 'realistic' ? '写实摄影' : '漫画插画').enabled(!this.busy)
                .onSelect((index: number) => this.run(async () => { this.style = index === 1 ? 'realistic' : 'illustration'; this.preset = await this.store!.preset(this.style); this.quote = undefined }))
              Button('编辑预设', { type: ButtonType.Normal }).id('civitaiEditPreset').height(36).fontSize(12).borderRadius(0).enabled(!this.busy).onClick(() => this.settings(true))
            }.width('100%')
            Text(this.preset.model ? `${this.preset.title} · ${this.preset.width}×${this.preset.height} · ${this.preset.steps} 步\n${this.preset.model}` : '此画风尚未选择模型，先在设置中保存模型版本。')
              .id('civitaiPresetSummary').fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
            Text(this.tokenReady ? `支付：${this.preset.currency === 'yellow' ? '仅黄色 Buzz' : this.preset.currency === 'bluegreen' ? '仅蓝色 / 绿色 Buzz' : '平台默认余额顺序'}` : '尚未配置 Civitai Token，可先编辑和保存画风预设。')
              .id('civitaiConnection').fontSize(12).fontColor(AppTheme.muted).width('100%')
            Text('画面描述').fontSize(14).width('100%')
            TextArea({ text: this.prompt, placeholder: '描述人物、动作和环境；画风描述由预设补充，不会自动发送样本库图片。' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiPrompt')
              .height(160).fontSize(15).lineHeight(24).borderRadius(0).enabled(!this.busy).onChange((value: string) => { this.prompt = value; this.quote = undefined })
            Text('当前一次生成 1 张。费用预览有效期 5 分钟，预估不是硬性费用上限，最终以平台结算为准。')
              .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
            if (this.quote) {
              Text(`预计 ${this.quote.cost} Buzz / 1 张${this.quote.breakdown ? '\n' + this.quote.breakdown : ''}${this.quote.insufficient ? '\n余额不足' : ''}`)
                .id('civitaiQuote').fontSize(16).fontColor(AppTheme.accent).width('100%').padding(12).backgroundColor(AppTheme.accentSoft)
            }
            Row({ space: 8 }) {
              Button('预估费用', { type: ButtonType.Normal }).id('civitaiPreview').height(42).borderRadius(0).layoutWeight(1).enabled(!this.busy)
                .onClick(() => this.run(async () => await this.preview()))
              Button('生成 1 张', { type: ButtonType.Normal }).id('civitaiSubmit').height(42).borderRadius(0).layoutWeight(1).backgroundColor(AppTheme.accentFill).fontColor(Color.White)
                .enabled(!this.busy && this.quote !== undefined && !this.quote.insufficient).onClick(() => this.run(async () => await this.generate()))
            }.width('100%')
          } else {
            Text('已提交任务保留在本机；离开页面不会撤销远端任务。普通查询不会再次生成。').fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
            if (this.jobs.length === 0) { Text('暂无 Civitai 任务').id('civitaiEmptyTasks').fontColor(AppTheme.muted).width('100%').padding(20) }
            ForEach(this.jobs, (item: CivitaiJob) => {
              Column({ space: 5 }) {
                Text(`${item.style} · ${civitaiStatus(item.state)}`).fontSize(14).width('100%')
                Text(item.prompt).fontSize(12).fontColor(AppTheme.muted).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                Text(`${new Date(item.createdAt).toLocaleString()} · 预估 ${item.estimated} Buzz${item.actual >= 0 ? ' · 平台返回 ' + item.actual : ''}`).fontSize(11).fontColor(AppTheme.muted).width('100%')
              }.id(`civitaiTask_${item.id}`).width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line })
                .onClick(() => this.run(async () => await this.openJob(item)))
            }, (item: CivitaiJob) => item.id)
            if (this.more) { Button('加载更早任务', { type: ButtonType.Normal }).height(36).borderRadius(0).enabled(!this.busy).onClick(() => this.run(async () => await this.loadJobs(true))) }
          }
          Text(this.status).id('civitaiStatus').fontSize(13).lineHeight(22).fontColor(AppTheme.accent).width('100%')
          if (this.busy) {
            Button('停止等待', { type: ButtonType.Normal }).id('civitaiStopWaiting').height(36).borderRadius(0)
              .onClick(() => { this.operation?.cancel(); this.status = '已停止等待，远端可能继续生成和计费；任务记录将保留' })
          }
          if (this.job !== undefined) {
            Column({ space: 10 }) {
              Text(`当前任务 · ${civitaiStatus(this.job.state)}`).id('civitaiJobState').fontSize(14).width('100%')
              Text(this.job.workflowId || this.job.id).fontSize(11).fontColor(AppTheme.muted).width('100%')
              if (this.job.error) { Text(this.job.error).fontSize(12).fontColor(AppTheme.danger).width('100%') }
              if (!civitaiTerminal(this.job.state) || this.job.state === 'succeeded') {
                Button(this.job.workflowId ? '继续查询 / 保存结果' : '确认提交结果（可能开始计费）', { type: ButtonType.Normal }).id('civitaiResume').height(40).borderRadius(0)
                  .enabled(!this.busy).onClick(() => this.run(async () => await this.resume(!this.job!.workflowId)))
              } else {
                Button('删除本地任务记录', { type: ButtonType.Normal }).id('civitaiRemoveTask').height(36).borderRadius(0).enabled(!this.busy)
                  .onClick(() => this.run(async () => { await this.store!.remove(this.job!.id); this.job = undefined; this.image = undefined; await this.loadJobs(); this.status = '已删除本地任务记录，图片仍保留在图片库' }))
              }
            }.width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line })
          }
          if (this.image !== undefined) {
            Image(imageDisplaySource(this.image.uri)).id('civitaiImage').width('100%').height(300).objectFit(ImageFit.Contain)
              .onComplete((event) => { if (event?.loadingStatus === 1 && event.width > 0 && event.height > 0) { this.displayState = '图片已显示' } })
              .onError(() => this.displayState = '图片已保存，但显示失败；请从图片库重新打开')
            Text(this.displayState).id('civitaiDisplayState').fontSize(12).fontColor(AppTheme.muted).width('100%')
            Button('在图片库查看 / 加入样本', { type: ButtonType.Normal }).id('civitaiOpenLibrary').height(38).borderRadius(0).enabled(!this.busy)
              .onClick(() => router.pushUrl({ url: 'pages/ImageLibraryPage' }))
            if (this.job?.storyId) { Button('设为故事封面', { type: ButtonType.Normal }).height(38).borderRadius(0).enabled(!this.busy).onClick(() => this.run(async () => await this.useAsCover())) }
          }
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
}
