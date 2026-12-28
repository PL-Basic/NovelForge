import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { ConversationStore } from '../service/ConversationStore'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiConnectionProfile } from '../service/AiConnectionProfiles'
import { AutomaticMemorySettings } from '../model/AutomaticMemorySettings'

@Entry
@Component
struct AutomaticMemorySettingsPage {
  @State memoryEnabled: boolean = true
  @State profiles: AiConnectionProfile[] = []
  @State profileId: string = ''
  @State maxTokens: string = '8192'
  @State timeoutSeconds: string = '0'
  @State writerLabel: string = ''
  @State loaded: boolean = false
  @State busy: boolean = false
  @State status: string = ''
  private store: ConversationStore | undefined
  private work: Promise<void> = Promise.resolve()
  private leaving: boolean = false

  aboutToAppear(): void { this.run(false) }
  aboutToDisappear(): void {
    this.leaving = true
    this.work.finally(async () => await this.store?.close()).catch(() => console.error('自动整理设置页关闭失败'))
  }
  build() {
    Column() {
      PageHeader({ title: '游玩线自动整理', back: true, onBack: () => router.back() })
      Scroll() {
        Column({ space: 14 }) {
          Text('模型连接').fontSize(20).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
          Row(){
            Text('启用游玩线自动整理').fontSize(16).fontColor(AppTheme.ink).layoutWeight(1)
            Toggle({type:ToggleType.Switch,isOn:this.memoryEnabled}).selectedColor(AppTheme.accent).id('automaticMemoryEnabled')
              .enabled(this.loaded&&!this.busy).onChange((value:boolean)=>{this.memoryEnabled=value})
          }.width('100%').height(48)
          Text(this.memoryEnabled?'额外调用模型，可能计费':'仅保存聊天原文').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
          Select(this.options()).selected(this.selectedIndex()).value(this.selectedLabel())
            .width('100%').height(48).borderRadius(0).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine })
            .enabled(this.loaded && !this.busy).id('automaticMemoryProfile')
            .onSelect((index: number) => { this.profileId = index === 0 ? '' : this.profiles[index - 1].id })
          Text(this.profileId && this.profiles.some((p:AiConnectionProfile)=>p.id===this.profileId) ? '独立连接' : `跟随正文：${this.writerLabel || '尚未配置'}`)
            .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('automaticMemoryConnectionHint')
          Text('请求预算').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
            .padding({top:20}).border({width:{top:1},color:AppTheme.line})
          this.numberField('每次输出预算（Token）', 'automaticMemoryTokens')
          this.numberField('等待秒数（0 为不限时）', 'automaticMemoryTimeout')
          if (this.status) { Text(this.status).fontSize(14).fontColor(AppTheme.accent).width('100%').id('automaticMemoryStatus') }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
      Row(){
        Button('保存设置',{type:ButtonType.Normal}).height(48).width('100%').borderRadius(0).backgroundColor(AppTheme.accentFill).fontColor(Color.White)
          .id('automaticMemorySave').enabled(this.loaded&&!this.busy).onClick(()=>this.run(true))
      }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  numberField(label: string, id: string) {
    Text(label).fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({ text: id === 'automaticMemoryTokens' ? this.maxTokens : this.timeoutSeconds })
      .id(id).type(InputType.Number).height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12 }).enabled(this.loaded && !this.busy)
      .onChange((text: string) => { if (id === 'automaticMemoryTokens') { this.maxTokens = text } else { this.timeoutSeconds = text } })
  }
  private options(): SelectOption[] {
    const result: SelectOption[] = [{ value: '跟随正文连接' }]
    return result.concat(this.profiles.map((item: AiConnectionProfile): SelectOption => ({ value: `${item.name} · ${item.model}` })))
  }
  private selectedIndex(): number {
    if (!this.profileId) { return 0 }
    const index = this.profiles.findIndex((p) => p.id === this.profileId)
    return index < 0 ? -1 : index + 1
  }
  private selectedLabel(): string {
    if (!this.profileId) { return '跟随正文连接' }
    const profile = this.profiles.find((p) => p.id === this.profileId)
    return profile ? `${profile.name} · ${profile.model}` : '原连接已不可用，当前跟随正文连接'
  }
  private run(save: boolean): void {
    if (this.busy || this.leaving) { return }
    this.busy = true; this.work = this.perform(save)
  }
  private async perform(save: boolean): Promise<void> {
    try {
      if (!this.store) { this.store = new ConversationStore(getContext(this)); await this.store.init() }
      const settings = await this.store.getAutomaticMemorySettings()
      const doc = await AiConnectionStore.get(getContext(this)).load()
      // Keep display metadata only, never hydrated credentials, in page state.
      this.profiles = doc.profiles.map((p) => new AiConnectionProfile(p.id, p.name, p.provider, '', p.model))
      const writer = doc.profiles.find((p) => p.id === doc.activeId)
      this.writerLabel = writer ? `${writer.name} · ${writer.model}` : ''
      if (save) {
        if (!this.loaded) { throw new Error('请先读取设置') }
        const value = new AutomaticMemorySettings(); value.enabled = this.memoryEnabled; value.profileId = this.profileId
        value.maxTokens = Number(this.maxTokens.trim() || 'NaN'); value.timeoutSeconds = Number(this.timeoutSeconds.trim() || 'NaN')
        if (value.profileId && !doc.profiles.some((p) => p.id === value.profileId)) { throw new Error('所选连接已删除，请重新选择') }
        await settings.save(value); this.maxTokens = `${value.maxTokens}`; this.timeoutSeconds = `${value.timeoutSeconds}`
        this.status = '已保存，下次发送时生效'
      } else {
        const value = await settings.settings(); this.memoryEnabled = value.enabled; this.profileId = value.profileId
        this.maxTokens = `${value.maxTokens}`; this.timeoutSeconds = `${value.timeoutSeconds}`
      }
      this.loaded = true
    } catch (error) { if (!this.leaving) { this.status = error instanceof Error ? error.message : '自动整理设置未能保存' } }
    finally { if (!this.leaving) { this.busy = false } }
  }
}
