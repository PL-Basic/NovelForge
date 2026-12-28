import { pasteboard } from '@kit.BasicServicesKit'
import { promptAction } from '@kit.ArkUI'
import { ChatMessage } from '../model/ChatMessage'
import { SpeechService } from '../service/SpeechService'
import { AppTheme } from './AppTheme'
import { MarkdownView } from './MarkdownView'

@Component
export struct DirectMessage {
  @Prop item: ChatMessage
  @Prop busy: boolean = false
  @State editing: boolean = false
  @State expanded: boolean = false
  @State revision: string = ''
  onSave: (item: ChatMessage, text: string) => void = () => {}
  onRegenerate: (item: ChatMessage) => void = () => {}
  onDelete: (item: ChatMessage, following: boolean) => void = () => {}

  build() {
    Column() {
      if (this.editing) {
        TextArea({ text: this.revision }).id(`directEdit_${this.item.id}`).width('100%').borderRadius(0)
          .constraintSize({ minHeight: 80, maxHeight: 180 }).backgroundColor(AppTheme.surface)
          .fontColor(AppTheme.ink).fontSize(16).lineHeight(24).enabled(!this.busy)
          .onChange((text: string) => this.revision = text)
        Row({ space: 16 }) {
          Button('取消', { type: ButtonType.Normal }).backgroundColor(Color.Transparent).fontColor(AppTheme.muted)
            .borderRadius(0).onClick(() => this.editing = false)
          Button(this.item.role === 'user' ? '重新发送' : '保存', { type: ButtonType.Normal })
            .backgroundColor(AppTheme.accentFill).fontColor(Color.White).borderRadius(0).enabled(!!this.revision.trim())
            .onClick(() => this.onSave(this.item, this.revision))
        }.enabled(!this.busy).margin({ top: 8 })
      } else {
        if (this.item.role === 'user') {
          Text(this.item.content).fontSize(16).lineHeight(25).fontColor(AppTheme.ink).copyOption(CopyOptions.InApp)
            .constraintSize({ maxWidth: '86%' }).backgroundColor(AppTheme.accentSoft)
            .padding({ left: 14, right: 14, top: 10, bottom: 10 }).id(`directUser_${this.item.id}`)
        } else {
          if (this.item.reasoning.trim()) {
            Text(this.expanded ? '收起思考摘要 ▴' : '查看思考摘要 ▾').height(36).fontSize(13).fontColor(AppTheme.muted)
              .onClick(() => this.expanded = !this.expanded)
            if (this.expanded) {
              Text(this.item.reasoning).fontSize(14).lineHeight(22).fontColor(AppTheme.muted).width('100%').margin({ bottom: 8 })
            }
          }
          if (this.item.isError) { Text(this.item.content).fontSize(15).fontColor(AppTheme.danger) }
          else { MarkdownView({ content: this.item.content }).id(`directAssistant_${this.item.id}`) }
        }
        Row() {
          Button({ type: ButtonType.Normal }) {
            Image($rawfile('icons/copy.svg')).height(17).width(17).fillColor(AppTheme.muted)
          }.width(40).height(40).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
            .accessibilityText('复制').onClick(() => this.copy())
          if (this.item.role === 'assistant') {
            Button({ type: ButtonType.Normal }) {
              Image($rawfile('icons/refresh.svg')).height(17).width(17).fillColor(AppTheme.muted)
            }.width(40).height(40).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
              .accessibilityText('重新生成').enabled(!this.busy).onClick(() => this.onRegenerate(this.item))
          } else {
            Button({ type: ButtonType.Normal }) {
              Image($rawfile('icons/edit.svg')).height(17).width(17).fillColor(AppTheme.muted)
            }.width(40).height(40).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
              .accessibilityText('编辑').enabled(!this.busy).onClick(() => this.edit())
          }
          Button('···', { type: ButtonType.Normal }).width(40).height(40).padding(0).borderRadius(0)
            .backgroundColor(Color.Transparent).fontSize(17).fontColor(AppTheme.muted).accessibilityText('更多操作')
            .enabled(!this.busy).bindMenu([
              { value: '编辑', action: () => this.edit() },
              { value: '朗读', action: () => this.speak() },
              { value: '从这里回退', action: () => this.onDelete(this.item, true) },
              { value: '删除消息', action: () => this.onDelete(this.item, false) }
            ])
        }
      }
    }.width('100%').alignItems(this.item.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
      .padding({ top: 12, bottom: 4 })
  }

  private edit(): void { this.revision = this.item.content; this.editing = true }
  private async copy(): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.item.content))
      promptAction.showToast({ message: '已复制' })
    } catch (_) { promptAction.showToast({ message: '复制失败' }) }
  }
  private async speak(): Promise<void> {
    try { await SpeechService.speak(this.item.content, getContext(this), (status: string) => { if (status) { promptAction.showToast({ message: status }) } }) }
    catch (_) { promptAction.showToast({ message: '朗读失败' }) }
  }
}
