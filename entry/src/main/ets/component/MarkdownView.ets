import { MarkdownBlock, parseMarkdown } from '../model/MarkdownBlock'
import { AppTheme } from './AppTheme'

@Component
export struct MarkdownView {
  @Prop content: string

  build() {
    Column() {
      ForEach(
        parseMarkdown(this.content),
        (item: MarkdownBlock) => {
          Text(item.kind === 'bullet' ? `• ${item.text}` : item.text)
            .fontSize(item.kind === 'heading' ? 17 : 16)
            .fontWeight(item.kind === 'heading' ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(AppTheme.ink)
            .lineHeight(item.kind === 'heading' ? 26 : 24)
            .padding({ top: item.kind === 'heading' ? 5 : 1, bottom: 1 })
            .width('100%')
            .backgroundColor(item.kind === 'code' ? AppTheme.surfaceMuted : Color.Transparent)
            .borderRadius(0)
        },
        (item: MarkdownBlock) => item.id
      )
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
