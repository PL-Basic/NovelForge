import { router } from '@kit.ArkUI'
import { SpeechService, SpeechVoice } from '../service/SpeechService'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'

@Entry
@Component
struct SpeechSettingsPage {
  @State voices: SpeechVoice[] = []
  @State online: number = 1
  @State selected: string = ''
  @State loading: boolean = false
  @State status: string = ''
  private generation: number = 0

  aboutToAppear(): void { this.loadVoices() }
  aboutToDisappear(): void { this.generation++; SpeechService.stop() }

  build() {
    Column() {
      PageHeader({ title: '朗读声音', back: true, onBack: () => { router.back() } })
      Row({ space: 10 }) {
        Select([{ value: '离线音色' }, { value: '在线音色' }]).selected(this.online === 1 ? 0 : 1)
          .value(this.online === 1 ? '离线音色' : '在线音色').height(40).layoutWeight(1)
          .backgroundColor(AppTheme.surface).borderRadius(0).enabled(!this.loading)
          .onSelect((index: number) => { this.online = index === 0 ? 1 : 0; this.loadVoices() })
        Button('停止试听', { type: ButtonType.Normal }).height(40).fontSize(13).borderRadius(0)
          .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).onClick(() => { SpeechService.stop(); this.status = '已停止试听' })
      }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
      if (this.loading) { LoadingProgress().width(28).height(28).margin(20) }
      Text(this.status).id('speechStatus').fontSize(13).fontColor(AppTheme.muted).width('100%')
        .padding({ left: 20, right: 20, bottom: 12 })
      List({ space: 10 }) {
        ForEach(this.voices, (voice: SpeechVoice) => {
          ListItem() {
            Column({ space: 12 }) {
              Text(voice.label).fontSize(15).fontColor(AppTheme.ink).width('100%')
              Row({ space: 10 }) {
                Button('试听', { type: ButtonType.Normal }).height(36).fontSize(13).borderRadius(0)
                  .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).layoutWeight(1)
                  .onClick(() => { this.preview(voice) })
                Button(this.selected === voice.key() ? '当前音色' : '使用此音色', { type: ButtonType.Normal })
                  .height(36).fontSize(13).borderRadius(0).layoutWeight(1)
                  .backgroundColor(this.selected === voice.key() ? AppTheme.accent : '#EAECE6')
                  .fontColor(this.selected === voice.key() ? Color.White : AppTheme.ink)
                  .onClick(() => { this.selectVoice(voice) })
              }.width('100%')
            }.width('100%').padding(16).backgroundColor(AppTheme.surface).borderRadius(0).border({ width: 1, color: AppTheme.line })
          }
        }, (voice: SpeechVoice) => voice.key())
      }.layoutWeight(1).width('100%').padding({ left: 20, right: 20 })
      if (!this.loading && this.voices.length === 0) {
        Button('重新加载音色', { type: ButtonType.Normal }).height(42).fontSize(14).borderRadius(0)
          .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).margin({ bottom: 16 }).onClick(() => { this.loadVoices() })
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async loadVoices(): Promise<void> {
    if (this.loading) { return }
    this.loading = true; this.voices = []; const revision = ++this.generation
    this.status = '正在查询系统音色…'
    try {
      SpeechService.stop()
      const selected = await SpeechService.selectedKey(getContext(this))
      const voices = await SpeechService.listVoices(this.online)
      if (revision !== this.generation) { return }
      this.voices = voices; this.selected = selected
      this.status = voices.length > 0 ? `共 ${voices.length} 种可用声音，选择后用于消息朗读。` : '系统暂未提供此类音色，可以切换在线/离线后重试。'
    } catch (error) { if (revision === this.generation) { this.status = `音色加载失败：${String(error)}` } }
    finally { if (revision === this.generation) { this.loading = false } }
  }

  private async preview(voice: SpeechVoice): Promise<void> {
    try { await SpeechService.preview(voice, (message: string) => { this.status = message }) }
    catch (error) { this.status = `试听失败：${String(error)}` }
  }

  private async selectVoice(voice: SpeechVoice): Promise<void> {
    try { await SpeechService.saveVoice(getContext(this), voice); this.selected = voice.key(); this.status = '已保存，后续消息朗读使用此音色' }
    catch (error) { this.status = `保存失败：${String(error)}` }
  }
}
