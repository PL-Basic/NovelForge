import { router } from '@kit.ArkUI'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiCredential, AiConnectionDocument, AiConnectionProfile, aiProviderPresets } from '../service/AiConnectionProfiles'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'

@Entry
@Component
struct AiKeysPage {
  @State accounts: AiCredential[] = []
  @State profiles: AiConnectionProfile[] = []
  @State editing: boolean = false
  @State busy: boolean = false
  @State loaded: boolean = false
  @State accountId: string = ''
  @State name: string = ''
  @State provider: string = 'dzmm'
  @State url: string = ''
  @State secret: string = ''
  @State status: string = ''
  private original: string = ''

  aboutToAppear(): void { this.load() }
  private async load(): Promise<void> {
    try { this.show(await AiConnectionStore.get(getContext(this)).load()); this.loaded = true }
    catch (_) { this.status = 'Key 读取失败，请返回重试' }
  }
  private show(doc: AiConnectionDocument): void { this.accounts = doc.credentials; this.profiles = doc.profiles }
  private edit(account?: AiCredential): void {
    this.accountId = account?.id ?? ''; this.name = account?.name ?? ''
    this.provider = account?.provider ?? 'dzmm'; this.url = account?.baseUrl ?? aiProviderPresets()[1].baseUrl
    this.secret = account?.apiKey ?? ''; this.status = ''; this.editing = true; this.original = this.snapshot()
  }
  build() {
    Column() {
      PageHeader({ title: this.editing ? this.accountId ? '编辑 Key' : '添加 Key' : '我的 Key', back: true,
        onBack: () => this.leave(),
        action: this.editing ? '' : '添加 Key', disabled: this.busy, onAction: () => { if (this.loaded) { this.edit() } else { this.load() } } })
      Scroll() {
        Column({ space: 12 }) {
          if (this.editing) {
            TextInput({ text: this.name, placeholder: '名称，例如 DZMM 主账号' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('keyName').height(48).borderRadius(0)
              .backgroundColor(AppTheme.surface).onChange((value: string) => this.name = value)
            Select(aiProviderPresets().map((item): SelectOption => ({ value: item.name })))
              .value(aiProviderPresets().find((item) => item.id === this.provider)?.name ?? '自定义 API').height(44).width('100%')
              .backgroundColor(Color.Transparent).borderRadius(0).id('keyProvider')
              .onSelect((index: number) => { const preset = aiProviderPresets()[index]; this.provider = preset.id; this.url = preset.baseUrl })
            TextInput({ text: this.url, placeholder: '接口地址 · HTTPS Base URL' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('keyUrl').height(48).borderRadius(0)
              .backgroundColor(AppTheme.surface).onChange((value: string) => this.url = value)
            TextInput({ text: this.secret, placeholder: '粘贴 API Key' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('keySecret').type(InputType.Password)
              .enableAutoFill(false).copyOption(CopyOptions.None).height(48).borderRadius(0).backgroundColor(AppTheme.surface)
              .onChange((value: string) => this.secret = value)
            if (this.accountId) {
              Button('删除这个 Key', { type: ButtonType.Normal }).id('keyDelete').height(48).fontColor(AppTheme.danger)
                .borderRadius(0).backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => this.confirmDelete())
            }
          } else {
            if (!this.accounts.length && this.loaded) { Text('暂无 Key').fontSize(16).margin({ top: 24 }) }
            ForEach(this.accounts, (account: AiCredential, index: number) => {
              Column({ space: 8 }) {
                Text(account.name).fontSize(21).fontColor(AppTheme.ink).width('100%')
                Text(account.baseUrl).fontSize(12).fontColor(AppTheme.muted).maxLines(2).width('100%')
                Row() {
                  Text(`${this.profiles.filter((p: AiConnectionProfile) => p.credentialId === account.id).length} 个关联配置 · 密钥已保存`).fontSize(12).fontColor(AppTheme.muted).layoutWeight(1)
                  Button('编辑', { type: ButtonType.Normal }).id(`keyEdit_${index}`).height(44).fontColor(AppTheme.accent)
                    .backgroundColor(Color.Transparent).borderRadius(0).onClick(() => this.edit(this.accounts.find((item: AiCredential) => item.id === account.id)))
                }.width('100%')
              }.width('100%').padding({ top: 16, bottom: 12 }).border({ width: { bottom: 1 }, color: AppTheme.line })
            }, (account: AiCredential) => `${account.id}:${account.name}:${account.baseUrl}`)
          }
          if (this.status) { Text(this.status).id('keyStatus').fontSize(13).fontColor(AppTheme.muted).width('100%') }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start).enabled(!this.busy)
      }.width('100%').layoutWeight(1)
      if (this.editing) {
        Button(this.busy ? '正在保存…' : '保存 Key →', { type: ButtonType.Normal }).id('keySave').height(52).width('100%')
          .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0).enabled(!this.busy && this.loaded)
          .onClick(() => this.save())
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  private async save(): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try {
      const account = new AiCredential(); account.id = this.accountId; account.name = this.name
      account.provider = this.provider; account.baseUrl = this.url; account.apiKey = this.secret
      this.show(await AiConnectionStore.get(getContext(this)).saveCredential(account))
      this.editing = false; this.secret = ''; this.status = 'Key 已保存'
    } catch (error) { this.status = String(error) } finally { this.busy = false }
  }
  private confirmDelete(): void {
    const id = this.accountId
    const count = this.profiles.filter((p: AiConnectionProfile) => p.credentialId === id).length
    AlertDialog.show({ title: '删除这个 Key？', message: `同时移除使用它的 ${count} 个模型配置。聊天记录保留。`,
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '删除', action: () => this.remove(id) } })
  }
  private async remove(id: string): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { this.show(await AiConnectionStore.get(getContext(this)).removeCredential(id)); this.secret = ''; this.editing = false; this.status = 'Key 已删除' }
    catch (error) { this.status = String(error) } finally { this.busy = false }
  }
  private snapshot(): string { return JSON.stringify([this.name, this.provider, this.url, this.secret]) }
  private leave(): void {
    if (this.busy) { return }
    if (!this.editing) { router.back(); return }
    if (this.snapshot() !== this.original) {
      AlertDialog.show({ title: '放弃未保存的修改？', message: '已保存的 Key 不会改变。',
        primaryButton: { value: '继续编辑', action: () => {} },
        secondaryButton: { value: '放弃修改', action: () => { this.editing = false; this.secret = ''; this.status = '' } } })
    } else { this.editing = false; this.secret = ''; this.status = '' }
  }
  onBackPress(): boolean { this.leave(); return true }
}
