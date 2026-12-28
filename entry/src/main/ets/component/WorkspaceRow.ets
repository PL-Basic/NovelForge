import { AppTheme } from './AppTheme'

/** A labelled destination with its effect visible before opening it. */
@Component
export struct WorkspaceRow {
  @Prop title: string = ''
  @Prop detail: string = ''
  @Prop controlId: string = ''
  @Prop detailId: string = ''
  @Prop disabled: boolean = false
  @Prop compact: boolean = false
  onOpen: () => void = () => {}

  build() {
    Row({ space: 10 }) {
      Column({ space: 4 }) {
        Text(this.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.detail) {
          Text(this.detail).id(this.detailId).fontSize(12).fontColor(AppTheme.muted).lineHeight(18).width('100%')
            .maxLines(this.compact ? 1 : 3).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(22).fontColor(AppTheme.accent)
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 0, right: 0, top: this.compact ? 10 : 14, bottom: this.compact ? 10 : 14 })
      .backgroundColor(Color.Transparent).border({ width: { bottom: 1 }, color: AppTheme.line })
      .id(this.controlId).enabled(!this.disabled).opacity(this.disabled ? 0.5 : 1)
      .accessibilityText(this.detail ? `${this.title}，${this.detail}` : this.title).onClick(() => this.onOpen())
  }
}
