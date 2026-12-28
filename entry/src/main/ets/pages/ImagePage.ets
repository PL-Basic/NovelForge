import { AppTheme } from '../component/AppTheme'
import { ApiKeyStore } from '../service/ApiKeyStore'
import { router } from '@kit.ArkUI'
import { preferences } from '@kit.ArkData'
import { ImageClient } from '../service/ImageClient'
import { ImageApiConfig, ImageReference, imageProtocolLabel, imageProtocol, imageEndpoint, safeImageMessage } from '../service/ImageProtocol'
import { ImageOperation } from '../service/ImageOperation'
import { ConversationStore } from '../service/ConversationStore'
import { ImageLibraryStore } from '../service/ImageLibraryStore'
import { ImageLibraryItem, ImageSampleCategory } from '../model/ImageLibraryItem'
import { PageHeader } from '../component/PageHeader'
import { imageDisplaySource } from '../service/ImageDisplay'

interface ImagePageParams { prompt?: string; storyId?: string }

@Entry
@Component
struct ImagePage {
  @State prompt: string = ''
  @State result: string = ''
  @State status: string = ''
  @State generating: boolean = false
  @State saving: boolean = false
  @State phase: string = ''
  @State storyId: string = ''
  @State resultId: number = 0
  @State isSample: boolean = false
  @State connection: string = '正在读取生图连接…'
  @State protocol: string = 'images'
  @State referenceItem: ImageLibraryItem | undefined = undefined
  @State categories: ImageSampleCategory[] = []
  @State sampleCategory: number = 0
  @State retrySave: boolean = false
  @State previewState: string = ''
  private store: ConversationStore | undefined
  private library: ImageLibraryStore | undefined
  private work: Promise<void> = Promise.resolve()
  private refreshing: Promise<void> = Promise.resolve()
  private operation: ImageOperation | undefined
  private leaving: boolean = false
  private pendingImage: string = ''
  private pendingPrompt: string = ''
  private pendingModel: string = ''
  private configSequence: number = 0

  aboutToAppear(): void {
    this.library = new ImageLibraryStore(getContext(this))
    const params = router.getParams() as ImagePageParams
    this.prompt = params?.prompt ?? ''; this.storyId = params?.storyId ?? ''
  }
  onPageShow(): void { this.refreshing = this.refreshing.then(async () => await this.refresh()) }
  onPageHide(): void { if (this.phase !== 'saving') { this.operation?.cancel() } }
  aboutToDisappear(): void { this.leaving = true; this.operation?.cancel(); this.finish() }
  private async finish(): Promise<void> {
    await Promise.all([this.work, this.refreshing])
    try { await this.library?.close(); await this.store?.close() } catch (_) { console.error('生图页面资源关闭失败') }
  }
  private async config(): Promise<ImageApiConfig> {
    const pref = await preferences.getPreferences(getContext(this), 'ImageApi')
    return { apiKey: await ApiKeyStore.read(getContext(this), 'ImageApi'), baseUrl: await pref.get('base_url', '') as string,
      model: await pref.get('model', '') as string, protocol: await pref.get('protocol', 'images') as string }
  }
  private async refresh(): Promise<void> {
    const sequence = ++this.configSequence
    try {
      const config = await this.config()
      if (this.leaving || sequence !== this.configSequence) { return }
      this.protocol = imageProtocol(config.protocol)
      this.connection = config.apiKey && config.baseUrl && config.model ? `${imageProtocolLabel(config.protocol)} · ${config.model}\n${imageEndpoint(config)}` : '生图服务尚未配置完整，请先打开生图设置'
      const text = AppStorage.get<string>('imagePromptSample')
      if (text !== undefined && text.length > 0) { this.prompt = text; AppStorage.delete('imagePromptSample') }
      const id = AppStorage.get<number>('imageReferenceId')
      if (id !== undefined) {
        AppStorage.delete('imageReferenceId')
        const item = await this.library!.get(id)
        if (!this.leaving) { this.referenceItem = item }
      }
      const categories = await this.library!.categories()
      if (!this.leaving) { this.categories = categories }
    } catch (_) { if (!this.leaving) { this.connection = '生图配置或样本读取失败，请打开生图设置检查'; this.status = '未能读取连接或样本' } }
  }
  private run(action: () => Promise<void>): void {
    if (this.generating || this.saving || this.leaving) { return }
    this.saving = true; this.work = this.perform(action)
  }
  private async perform(action: () => Promise<void>): Promise<void> {
    try { await action() } catch (error) { if (!this.leaving) { this.status = `操作失败：${error instanceof Error ? error.message : '请重试'}` } }
    finally { if (!this.leaving) { this.saving = false } }
  }
  private cancel(): void {
    this.operation?.cancel()
    this.status = '已取消等待；服务端可能仍会完成任务并计费'
  }
  private categoryOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: '未分类' }]
    for (const category of this.categories) { options.push({ value: category.title }) }; return options
  }

  build() {
    Column() {
      PageHeader({ title: '场景生图', back: true,
        onBack: () => { router.back() }, action: this.saving || this.generating ? '' : '图片库', actionId: 'openImageLibrary',
        onAction: () => { if (!this.saving && !this.generating) { router.pushUrl({ url: 'pages/ImageLibraryPage' }) } } })
      Scroll() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Text('当前生图服务').fontSize(13).fontColor(AppTheme.muted).layoutWeight(1)
            Button('使用 Civitai', { type: ButtonType.Normal }).id('openCivitaiImage').height(36).borderRadius(0).fontSize(13)
              .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).enabled(!this.generating && !this.saving)
              .onClick(() => router.pushUrl({ url: 'pages/CivitaiImagePage', params: { prompt: this.prompt, storyId: this.storyId } }))
          }.width('100%')
          Row({ space: 8 }) {
            Text(this.connection).id('imageConnectionSummary').fontSize(12).fontColor(AppTheme.muted).lineHeight(19).layoutWeight(1)
            Button('生图设置', { type: ButtonType.Normal }).id('imageSettings').height(34).borderRadius(0).fontSize(12)
              .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).enabled(!this.generating && !this.saving)
              .onClick(() => router.pushUrl({ url: 'pages/SettingsPage', params: { section: 'image' } }))
          }.width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line })
          Text('画面描述').fontSize(14).fontColor(AppTheme.ink).alignSelf(ItemAlign.Start)
          TextArea({ text: this.prompt, placeholder: '主体、动作、环境与画风；从聊天进入时可先精简描述。' })
            .id('imagePrompt').enabled(!this.generating && !this.saving).borderRadius(0).backgroundColor(AppTheme.surface)
            .border({ width: 1, color: AppTheme.inputLine }).height(170).fontSize(15).lineHeight(24).padding(12).width('100%')
            .onChange((value: string) => this.prompt = value)
          Row({ space: 8 }) {
            Button('选用文字样本', { type: ButtonType.Normal }).id('choosePromptSample').height(34).borderRadius(0).fontSize(12).layoutWeight(1)
              .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).enabled(!this.generating && !this.saving)
              .onClick(() => router.pushUrl({ url: 'pages/ImageLibraryPage', params: { pickPrompt: true } }))
            Button('选择参考图', { type: ButtonType.Normal }).id('chooseImageReference').height(34).borderRadius(0).fontSize(12).layoutWeight(1)
              .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).enabled(!this.generating && !this.saving && this.protocol === 'gemini')
              .onClick(() => router.pushUrl({ url: 'pages/ImageLibraryPage', params: { pickImage: true } }))
          }.width('100%')
          if (this.referenceItem !== undefined) {
            Row({ space: 12 }) {
              Image(imageDisplaySource(this.referenceItem.uri)).width(64).height(64).objectFit(ImageFit.Contain)
              Text(`参考：${this.referenceItem.title}\n${this.referenceItem.categoryName}`).fontSize(12).layoutWeight(1)
              Button('移除', { type: ButtonType.Normal }).id('removeImageReference').height(32).borderRadius(0).fontSize(12)
                .enabled(!this.generating && !this.saving).onClick(() => this.referenceItem = undefined)
            }.width('100%')
          }
          Text(this.protocol === 'gemini' ? '可从分类样本中手选一张参考图（4 MB 内）；只发送你选中的图片。' : 'Images 接口仅使用文字；如需参考图，请配置支持图片输入的 Gemini 原生服务。')
            .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
          Row({ space: 8 }) {
            Button(this.generating ? '生成中…' : '生成图片', { type: ButtonType.Normal }).borderRadius(0).id('generateImage')
              .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.generating && !this.saving && !this.retrySave)
              .layoutWeight(1).height(42).onClick(() => this.run(async () => await this.generate()))
            if (this.generating) {
              Button('取消', { type: ButtonType.Normal }).id('cancelImageGeneration').height(42).borderRadius(0)
                .enabled(this.phase !== 'saving').onClick(() => this.cancel())
            }
          }.width('100%')
          Text(this.status).id('imageGenerationStatus').fontSize(13).fontColor(this.status.indexOf('失败') >= 0 ? '#B24A4A' : AppTheme.accent).lineHeight(21).width('100%')
          if (this.retrySave) {
            Row({ space: 8 }) {
              Button('重试保存', { type: ButtonType.Normal }).id('retryImageSave').height(36).borderRadius(0).enabled(!this.generating && !this.saving)
                .onClick(() => this.run(async () => await this.savePending()))
              Button('放弃本次结果', { type: ButtonType.Normal }).id('discardPendingImage').height(36).borderRadius(0).enabled(!this.generating && !this.saving)
                .onClick(() => { this.pendingImage = ''; this.retrySave = false; this.status = '已放弃未保存结果，可重新生成' })
            }.width('100%')
          }
          if (this.result.length > 0) {
            Text('最近保存的结果').fontSize(14).alignSelf(ItemAlign.Start)
            Image(imageDisplaySource(this.result)).id('generatedImagePreview').width('100%').height(300).objectFit(ImageFit.Contain)
              .onComplete((event) => { if (event?.loadingStatus === 1 && event.width > 0 && event.height > 0) { this.previewState = '图片已显示' } })
              .onError(() => { this.previewState = '图片显示失败'; this.status = '图片已保存，但预览加载失败；请在图片库重新打开' })
            Text(this.previewState).id('generatedImageDisplayState').fontSize(12).fontColor(AppTheme.muted).width('100%')
            Row({ space: 8 }) {
              Select(this.categoryOptions()).id('generatedSampleCategory').selected(this.sampleCategory === 0 ? 0 : this.categories.findIndex((c: ImageSampleCategory) => c.id === this.sampleCategory) + 1).value(this.categories.find((c: ImageSampleCategory) => c.id === this.sampleCategory)?.title ?? '未分类')
                .layoutWeight(1).height(36).borderRadius(0).enabled(!this.generating && !this.saving && !this.isSample)
                .onSelect((index: number) => this.sampleCategory = index === 0 ? 0 : this.categories[index - 1].id)
              Button(this.isSample ? '已加入样本' : '加入图片样本', { type: ButtonType.Normal }).id('addGeneratedSample').height(36).borderRadius(0).fontSize(12)
                .enabled(!this.generating && !this.saving && !this.isSample).onClick(() => this.run(async () => {
                  await this.library!.promote(this.resultId, this.sampleCategory); this.isSample = true; this.status = '已加入所选分类的图片样本'
                }))
            }.width('100%')
            if (this.storyId.length > 0) {
              Button('设为当前故事封面', { type: ButtonType.Normal }).id('generatedImageCover').borderRadius(0).width('100%').height(38)
                .fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft).enabled(!this.generating && !this.saving)
                .onClick(() => this.run(async () => await this.useAsCover()))
            }
          }
          Text('结果只保存在应用图片库，不自动写入手机图库。生成等待上限 90 秒，图片下载另计；取消不能撤销服务端计费。')
            .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
        }.width('100%').padding(18)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async generate(): Promise<void> {
    if (!this.prompt.trim()) { this.status = '请先输入画面描述'; return }
    this.generating = true; this.phase = 'request'; this.status = '正在准备独立生图请求…'
    this.operation = new ImageOperation()
    let key = ''
    try {
      const config = await this.config(); key = config.apiKey
      const reference: ImageReference | undefined = this.referenceItem === undefined ? undefined : await this.library!.reference(this.referenceItem.id)
      this.operation.check()
      this.status = '正在等待生图服务返回图片…'
      const text = this.prompt.trim()
      const response = await new ImageClient(config).generate(text, this.operation, reference)
      this.pendingImage = response; this.pendingPrompt = text; this.pendingModel = config.model; this.retrySave = true
      await this.savePending()
    } catch (error) {
      if (!this.leaving) {
        this.status = error instanceof Error && error.message === '生图已取消' ? '已取消等待；服务端可能仍会完成任务并计费' : `生成失败：${safeImageMessage(error instanceof Error ? error.message : '请检查生图设置后重试', key)}`
      }
    } finally { if (!this.leaving) { this.generating = false; this.phase = '' }; this.operation = undefined }
  }
  private async savePending(): Promise<void> {
    if (!this.pendingImage) { return }
    const operation = this.operation ?? new ImageOperation()
    const ownsOperation = this.operation === undefined
    if (ownsOperation) { this.operation = operation; this.generating = true }
    try {
      this.phase = 'download'; this.status = '已收到图片，正在下载并保存到应用内…'
      const item = await this.library!.saveGenerated(this.pendingImage, this.pendingPrompt, this.pendingModel, operation, () => {
        this.phase = 'saving'; this.status = '正在保存图片…'
      })
      this.pendingImage = ''
      if (!this.leaving) {
        this.previewState = '正在加载图片…'; this.result = item.uri; this.resultId = item.id; this.isSample = false; this.sampleCategory = 0; this.retrySave = false
        this.status = '已保存到应用图片库，未写入手机图库'
      }
    } catch (error) {
      if (!this.leaving) { this.retrySave = true; this.status = `图片保存失败：${error instanceof Error ? error.message : '请重试保存'}；重试保存不会再次调用生图 API` }
    } finally {
      if (!this.leaving) { this.phase = ''; if (ownsOperation) { this.generating = false } }
      if (ownsOperation) { this.operation = undefined }
    }
  }
  private async useAsCover(): Promise<void> {
    if (this.store === undefined) { this.store = new ConversationStore(getContext(this)); await this.store.init() }
    await this.store.updateStoryCover(this.storyId, this.result); this.status = '已将生成图片设为故事封面'
  }
}
