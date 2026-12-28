import { AppTheme } from './AppTheme'

/** 入口使用对齐的文字列表，靠留白与分隔线区分内容。 */
@Component
export struct NavigationEntry {
  @Prop title: string = ''
  @Prop detail: string = ''
  @Prop controlId: string = ''
  @Prop disabled: boolean = false
  onOpen: () => void = () => {}

  build() {
    Row({ space: 14 }) {
      Column({ space: 5 }) {
        Text(this.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
        if (this.detail) { Text(this.detail).fontSize(13).lineHeight(20).fontColor(AppTheme.muted).width('100%') }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(24).fontColor(AppTheme.muted)
    }.width('100%').constraintSize({ minHeight: 52 }).padding({ top: 12, bottom: 12 })
      .border({ width: { bottom: 1 }, color: AppTheme.line })
      .id(this.controlId).enabled(!this.disabled).opacity(this.disabled ? 0.5 : 1)
      .accessibilityText(this.detail ? `${this.title}，${this.detail}` : this.title).onClick(() => this.onOpen())
  }
}
