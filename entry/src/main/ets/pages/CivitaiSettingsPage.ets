import { router } from '@kit.ArkUI'
import { ApiKeyStore } from '../service/ApiKeyStore'
import { CivitaiStore } from '../service/CivitaiStore'
import { CivitaiPreset, CivitaiLora, CIVITAI_SAMPLERS, CIVITAI_SCHEDULES } from '../service/CivitaiProtocol'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { resolveCivitaiModel } from '../service/CivitaiCatalog'
import { ImageOperation } from '../service/ImageOperation'

interface CivitaiLoraDraft { model: string; strength: string }
interface CivitaiSettingsParams { style?: string }
interface CivitaiFormDraft {
  model: string; link: string; title: string; prefix: string; negative: string
  width: string; height: string; steps: string; cfg: string; seed: string
  sampler: string; schedule: string; currency: string; loras: CivitaiLoraDraft[]
}

@Entry
@Component
struct CivitaiSettingsPage {
  @State tab: number = 0
  @State token: string = ''
  @State loaded: boolean = false
  @State busy: boolean = false
  @State status: string = ''
  @State model: string = ''
  @State versionLink: string = ''
  @State title: string = ''
  @State prefix: string = ''
  @State negative: string = ''
  @State imageWidth: string = '832'
  @State imageHeight: string = '1216'
  @State steps: string = '28'
  @State cfg: string = '5'
  @State seed: string = '-1'
  @State sampler: string = 'euler_a'
  @State schedule: string = 'discrete'
  @State currency: string = 'auto'
  @State loras: CivitaiLoraDraft[] = []
  private store: CivitaiStore | undefined
  private work: Promise<void> = Promise.resolve()
  private leaving: boolean = false
  private operation: ImageOperation | undefined
  private readonly tabs: string[] = ['连接', '漫画预设', '写实预设']
  private readonly drafts: Map<number, CivitaiFormDraft> = new Map<number, CivitaiFormDraft>()

  aboutToAppear(): void { this.store = new CivitaiStore(getContext(this)); this.run(async () => {
    try { this.token = await ApiKeyStore.read(getContext(this), 'CivitaiApi') } catch (_) { this.status = 'Token 读取失败，可重新输入并保存；其他配置仍可编辑' }
    const params = router.getParams() as CivitaiSettingsParams
    if (params?.style === 'illustration' || params?.style === 'realistic') { await this.select(params.style === 'realistic' ? 2 : 1) }
    this.loaded = true
  }) }
  aboutToDisappear(): void { this.leaving = true; this.operation?.cancel(); this.close() }
  private async close(): Promise<void> { await this.work; await this.store?.close() }
  private run(action: () => Promise<void>): void {
    if (this.busy || this.leaving) { return }; this.busy = true
    this.operation = new ImageOperation(); this.work = this.perform(action)
  }
  private async perform(action: () => Promise<void>): Promise<void> {
    try { await action() } catch (error) { if (!this.leaving) { this.status = error instanceof Error ? error.message : '操作失败，请重试' } }
    finally { if (!this.leaving) { this.busy = false }; this.operation = undefined }
  }
  private async select(tab: number): Promise<void> {
    if (this.tab > 0) { this.drafts.set(this.tab, { model: this.model, link: this.versionLink, title: this.title, prefix: this.prefix, negative: this.negative,
      width: this.imageWidth, height: this.imageHeight, steps: this.steps, cfg: this.cfg, seed: this.seed,
      sampler: this.sampler, schedule: this.schedule, currency: this.currency, loras: this.loras.slice() }) }
    if (tab > 0) {
      const id = tab === 1 ? 'illustration' : 'realistic'
      const p = await this.store!.preset(id)
      this.model = p.model; this.title = p.title; this.prefix = p.prefix; this.negative = p.negative
      this.versionLink = ''
      this.imageWidth = `${p.width}`; this.imageHeight = `${p.height}`; this.steps = `${p.steps}`; this.cfg = `${p.cfg}`; this.seed = `${p.seed}`
      this.sampler = p.sampler; this.schedule = p.schedule; this.currency = p.currency
      this.loras = p.loras.map((lora: CivitaiLora): CivitaiLoraDraft => { return { model: lora.model, strength: `${lora.strength}` } })
      const draft = this.drafts.get(tab)
      if (draft) {
        this.model = draft.model; this.versionLink = draft.link; this.title = draft.title; this.prefix = draft.prefix; this.negative = draft.negative
        this.imageWidth = draft.width; this.imageHeight = draft.height; this.steps = draft.steps; this.cfg = draft.cfg; this.seed = draft.seed
        this.sampler = draft.sampler; this.schedule = draft.schedule; this.currency = draft.currency; this.loras = draft.loras.slice()
      }
    }
    this.tab = tab; this.status = ''
  }
  private value(): CivitaiPreset {
    const p = new CivitaiPreset(); p.id = this.tab === 1 ? 'illustration' : 'realistic'
    p.title = this.title; p.model = this.model.trim(); p.prefix = this.prefix; p.negative = this.negative
    for (const text of [this.imageWidth, this.imageHeight, this.steps, this.cfg, this.seed]) { if (!text.trim()) { throw new Error('生成参数不能留空') } }
    p.width = Number(this.imageWidth); p.height = Number(this.imageHeight); p.steps = Number(this.steps); p.cfg = Number(this.cfg); p.seed = Number(this.seed)
    p.sampler = this.sampler; p.schedule = this.schedule; p.currency = this.currency
    p.loras = this.loras.map((lora: CivitaiLoraDraft): CivitaiLora => {
      if (!lora.strength.trim()) { throw new Error('LoRA 强度不能留空') }; return { model: lora.model, strength: Number(lora.strength) }
    }); return p
  }
  private async save(): Promise<void> {
    if (this.tab === 0) {
      if (this.token.length > 4096) { throw new Error('Token 过长，请核对复制内容') }
      await ApiKeyStore.write(getContext(this), 'CivitaiApi', this.token.trim())
      this.status = this.token.trim() ? 'Token 已加密保存，尚未验证账号和余额' : '已清除 Civitai Token'
    } else { await this.store!.savePreset(this.value()); this.status = this.model.trim() ? '画风预设已保存，模型可用性需估价验证' : '预设已保存；尚未选择模型，暂不能生成' }
  }
  private options(values: string[]): SelectOption[] { return values.map((value: string): SelectOption => { return { value } }) }
  @Builder
  label(text: string) { Text(text).fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ top: 14 }) }
  build() {
    Column() {
      PageHeader({ title: 'Civitai 设置', back: true, onBack: () => router.back(),
        action: this.loaded && !this.busy ? '保存' : '', actionId: 'civitaiSave', onAction: () => this.run(async () => await this.save()) })
      Row({ space: 6 }) {
        ForEach(this.tabs, (label: string, index: number) => {
          Button(label, { type: ButtonType.Normal }).id(`civitaiSettingsTab${index}`).height(36).borderRadius(0).fontSize(13).layoutWeight(1)
            .backgroundColor(this.tab === index ? AppTheme.accentFill : AppTheme.surface).fontColor(this.tab === index ? Color.White : AppTheme.ink)
            .enabled(this.loaded && !this.busy).onClick(() => this.run(async () => await this.select(index)))
        })
      }.width('100%').padding({ left: 16, right: 16, bottom: 8 })
      Scroll() {
        Column({ space: 8 }) {
          if (this.tab === 0) {
            Text('官方 API Token').fontSize(16).width('100%')
            TextInput({ text: this.token, placeholder: 'Civitai API Key' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiToken').type(InputType.Password)
              .enableAutoFill(false).copyOption(CopyOptions.None).height(44).borderRadius(0).enabled(!this.busy)
              .onChange((value: string) => this.token = value)
          } else {
            this.label('预设名称')
            TextInput({ text: this.title })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiPresetTitle').height(42).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.title = v)
            this.label('模型链接或版本 ID')
            Row({ space: 8 }) {
              TextInput({ text: this.versionLink, placeholder: '模型版本链接' })
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiModelLink').height(44).borderRadius(0).layoutWeight(1).enabled(!this.busy).onChange((v: string) => this.versionLink = v)
              Button('读取模型', { type: ButtonType.Normal }).id('civitaiResolveModel').height(38).borderRadius(0).fontSize(12).enabled(!this.busy)
                .onClick(() => this.run(async () => { const resolved = await resolveCivitaiModel(this.versionLink, this.token, this.operation!); this.model = resolved.air; this.status = `已读取 ${resolved.label}，请保存预设；此操作不生成图片` }))
            }.width('100%')
            this.label('模型 AIR · SDXL')
            TextInput({ text: this.model, placeholder: 'urn:air:sdxl:checkpoint:civitai:模型ID@版本ID' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiPresetModel').height(44).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.model = v)
            this.label('画风描述')
            TextArea({ text: this.prefix })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiPresetPrefix').height(92).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.prefix = v)
            this.label('反向提示')
            TextArea({ text: this.negative })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiPresetNegative').height(72).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.negative = v)
            this.label('宽度 / 高度（16 的倍数）')
            Row({ space: 8 }) {
              TextInput({ text: this.imageWidth, placeholder: '宽度' })
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiWidth').layoutWeight(1).height(42).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.imageWidth = v)
              Text('×')
              TextInput({ text: this.imageHeight, placeholder: '高度' })
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiHeight').layoutWeight(1).height(42).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.imageHeight = v)
            }
            this.label('步数 / CFG')
            Row({ space: 8 }) {
              TextInput({ text: this.steps, placeholder: '步数' })
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiSteps').layoutWeight(1).height(42).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.steps = v)
              TextInput({ text: this.cfg, placeholder: 'CFG' })
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiCfg').layoutWeight(1).height(42).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.cfg = v)
            }
            this.label('采样器 / 调度器')
            Row({ space: 8 }) {
              Select(this.options(CIVITAI_SAMPLERS)).id('civitaiSampler').value(this.sampler).selected(CIVITAI_SAMPLERS.indexOf(this.sampler)).borderRadius(0).layoutWeight(1).enabled(!this.busy)
                .onSelect((i: number) => this.sampler = CIVITAI_SAMPLERS[i])
              Select(this.options(CIVITAI_SCHEDULES)).value(this.schedule).selected(CIVITAI_SCHEDULES.indexOf(this.schedule)).borderRadius(0).layoutWeight(1).enabled(!this.busy)
                .onSelect((i: number) => this.schedule = CIVITAI_SCHEDULES[i])
            }
            this.label('种子（-1 随机）')
            TextInput({ text: this.seed })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('civitaiSeed').height(42).borderRadius(0).enabled(!this.busy).onChange((v: string) => this.seed = v)
            this.label('支付币种')
            Select([{ value: '自动：按平台可用余额' }, { value: '仅使用黄色 Buzz' }, { value: '仅使用蓝色 / 绿色 Buzz' }])
              .id('civitaiCurrency').value(this.currency === 'yellow' ? '仅使用黄色 Buzz' : this.currency === 'bluegreen' ? '仅使用蓝色 / 绿色 Buzz' : '自动：按平台可用余额')
              .selected(this.currency === 'yellow' ? 1 : this.currency === 'bluegreen' ? 2 : 0).borderRadius(0).width('100%').enabled(!this.busy)
              .onSelect((i: number) => this.currency = i === 1 ? 'yellow' : i === 2 ? 'bluegreen' : 'auto')
            this.label('LoRA（可选，需与底模兼容）')
            ForEach(this.loras, (lora: CivitaiLoraDraft, index: number) => {
              Column({ space: 6 }) {
                TextInput({ text: lora.model, placeholder: 'urn:air:sdxl:lora:civitai:模型ID@版本ID' })
                  .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(42).borderRadius(0).enabled(!this.busy)
                  .onChange((v: string) => { this.loras[index] = { model: v, strength: this.loras[index].strength }; this.loras = this.loras.slice() })
                Row({ space: 8 }) {
                  Text('强度').fontSize(12)
                  TextInput({ text: lora.strength, placeholder: '0～4' })
                    .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0).padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(38).layoutWeight(1).enabled(!this.busy)
                    .onChange((v: string) => { this.loras[index] = { model: this.loras[index].model, strength: v }; this.loras = this.loras.slice() })
                  Button('移除', { type: ButtonType.Normal }).height(34).borderRadius(0).enabled(!this.busy).onClick(() => { this.loras.splice(index, 1); this.loras = this.loras.slice() })
                }
              }.width('100%').padding(8).border({ width: 1, color: AppTheme.line })
            })
            Button('添加 LoRA', { type: ButtonType.Normal }).height(36).borderRadius(0).enabled(!this.busy && this.loras.length < 4)
              .onClick(() => this.loras = this.loras.concat([{ model: '', strength: '0.8' }]))
          }
          Text(this.status).id('civitaiSettingsStatus').fontSize(13).fontColor(AppTheme.accent).lineHeight(22).width('100%')
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
}
