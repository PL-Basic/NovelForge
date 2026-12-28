import { AppTheme } from './AppTheme'

@Component
export struct PageHeader {
  @Prop title: string = ''
  @Prop subtitle: string = ''
  @Prop back: boolean = false
  @Prop action: string = ''
  @Prop disabled: boolean = false
  @Prop actionId: string = 'pageAction'
  onBack: () => void = () => {}
  onAction: () => void = () => {}

  build() {
    Row({ space: 8 }) {
      if (this.back) {
        Button('返回', { type: ButtonType.Normal })
          .fontSize(13).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .height(44).padding({ left: 0, right: 8 }).borderRadius(0)
          .id('pageBack')
          .enabled(!this.disabled).onClick(() => this.onBack())
      }
      Column({ space: 4 }) {
        Text(this.title).fontSize(this.back ? 20 : 24).fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.subtitle.length > 0) {
          Text(this.subtitle).fontSize(12).fontColor(AppTheme.muted).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.action.length > 0) {
        Button(this.action, { type: ButtonType.Normal })
          .height(44).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .padding({ left: 8, right: 0 }).borderRadius(0)
          .id(this.actionId)
          .enabled(!this.disabled).onClick(() => this.onAction())
      }
    }.width('100%').constraintSize({ minHeight: 64 }).padding({ left: 20, right: 20, top: 10, bottom: 10 })
      .backgroundColor(AppTheme.paper)
  }
}
