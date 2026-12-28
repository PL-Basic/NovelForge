import { router } from '@kit.ArkUI'
import { AppTheme } from './AppTheme'

@Component
export struct BottomNav {
  @Prop selected: string = 'home'

  build() {
    Row() {
      this.item('icons/plus.svg', '新建', 'home', 'pages/HomePage')
      this.item('icons/book.svg', '故事库', 'stories', 'pages/StoryLibraryPage')
      this.item('icons/edit.svg', '人物库', 'characters', 'pages/CharacterLibraryPage')
      this.item('icons/chat.svg', '会话', 'conversations', 'pages/ConversationListPage')
    }
    .width('100%')
    .height(60)
    .border({ width: { top: 1 }, color: AppTheme.line })
    .backgroundColor(AppTheme.surface)
  }

  @Builder
  item(icon: string, label: string, key: string, url: string) {
    Column({ space: 4 }) {
      Row().width(22).height(2).backgroundColor(this.selected === key ? AppTheme.accent : Color.Transparent)
      Image($rawfile(icon)).width(20).height(20).fillColor(this.selected === key ? AppTheme.accent : AppTheme.muted)
        .opacity(this.selected === key ? 1 : 0.8)
      Text(label)
        .fontSize(12)
        .fontWeight(this.selected === key ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.selected === key ? AppTheme.accent : AppTheme.muted)
    }
    .layoutWeight(1)
    .height(60)
    .id(`nav_${key}`)
    .accessibilityText(label)
    .backgroundColor(Color.Transparent)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (this.selected !== key) {
        router.replaceUrl({ url: url })
      }
    })
  }
}
