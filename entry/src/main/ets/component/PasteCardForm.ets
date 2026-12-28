import { pasteboard } from '@kit.BasicServicesKit'
import { AppTheme } from './AppTheme'

@Component
export struct PasteCardForm {
  @Prop kind: string = ''
  @Prop busy: boolean = false
  @Prop error: string = ''
  @Link text: string
  onChange: () => void = () => {}
  onPreview: () => void = () => {}
  @State pasteError: string = ''

  build() {
    Column({ space: 12 }) {
      TextArea({ text: this.text, placeholder: '粘贴完整 JSON' })
        .id('pasteCardText').width('100%').height(188).backgroundColor(AppTheme.surface).borderRadius(0)
        .border({ width: 1, color: AppTheme.inputLine })
        .onChange((value: string) => { this.text = value; this.pasteError = ''; this.onChange() })
      if (this.error || this.pasteError) {
        Text(this.error || this.pasteError).id('pasteCardError').fontSize(13).fontColor(AppTheme.danger).width('100%')
      }
      Row({ space: 12 }) {
        PasteButton().id('pasteCardClipboard').height(44).fontColor(AppTheme.accent)
          .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => { this.paste(result) })
        Blank()
        Button('预览卡片', { type: ButtonType.Normal }).id('pasteCardPreview').height(44).borderRadius(0)
          .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy).onClick(() => this.onPreview())
      }.width('100%')
    }.width('100%').padding({ left: 20, right: 20, top: 12 })
  }

  private async paste(result: PasteButtonOnClickResult): Promise<void> {
    if (this.busy) { return }
    if (result !== PasteButtonOnClickResult.SUCCESS) {
      this.pasteError = '无法读取剪贴板，可长按输入框选择粘贴。'
      return
    }
    try {
      const value = (await pasteboard.getSystemPasteboard().getData()).getPrimaryText()
      if (!value || !value.trim()) { this.pasteError = '剪贴板里没有文本，请先复制 JSON。'; return }
      this.text = value
      this.pasteError = ''
      this.onChange()
    } catch (_) {
      this.pasteError = '无法读取剪贴板，可长按输入框选择粘贴。'
    }
  }
}
