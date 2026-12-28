import { AppTheme } from './AppTheme'

@Component
export struct LibraryEmptyState {
  @Prop title: string = ''
  @Prop description: string = ''
  @Prop icon: string = 'icons/book.svg'

  build() {
    Column({ space: 12 }) {
      Image($rawfile(this.icon)).width(30).height(30).fillColor(AppTheme.muted).opacity(0.8)
      Text(this.title).fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
      Text(this.description).fontSize(13).fontColor(AppTheme.muted).lineHeight(22)
        .width('100%').textAlign(TextAlign.Center)
    }.width('100%').padding({ left: 28, right: 28, top: 42, bottom: 42 })
      .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
  }
}
