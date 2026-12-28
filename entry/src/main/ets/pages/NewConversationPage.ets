import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { Conversation } from '../model/Conversation'
import { ConversationStore } from '../service/ConversationStore'

@Entry
@Component
struct NewConversationPage {
  @State title: string = ''
  @State addToLibrary: boolean = false
  @State status: string = ''
  private store: ConversationStore | undefined

  build() {
    Column() {
      Row() {
        Button('‹', { type: ButtonType.Normal }).borderRadius(0)
          .fontColor(AppTheme.accent)
          .backgroundColor(AppTheme.accentSoft)
          .borderRadius(0)
          .height(36).width(40).fontSize(22)
          .onClick(() => router.back())
        Text('新建对话')
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.ink)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Blank().width(64)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 14 })
      Divider().color('#E5E9F0').strokeWidth(1)

      Column() {
        Text('先给这条故事线一个名字')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.ink)
          .alignSelf(ItemAlign.Start)
        TextInput({ text: this.title, placeholder: '例如：雾港的第一个夜晚' })
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .fontSize(16)
          .margin({ top: 12 })
          .height(46).backgroundColor(AppTheme.surface)
          .border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
          .onChange((value: string) => this.title = value)
        Row() {
          Column() {
            Text('加入故事库')
              .fontSize(16)
              .fontColor(AppTheme.ink)
            Text('创建后会作为可整理的故事卡片出现')
              .fontSize(12)
              .fontColor(AppTheme.muted)
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Button(this.addToLibrary ? '✓ 入库' : '○ 会话', { type: ButtonType.Normal }).borderRadius(0)
            .fontSize(13)
            .fontColor(this.addToLibrary ? AppTheme.accent : AppTheme.muted)
            .backgroundColor(this.addToLibrary ? '#EAF7F0' : '#EEF1F5')
            .borderRadius(0)
            .height(32)
            .onClick(() => this.addToLibrary = !this.addToLibrary)
        }
        .width('100%')
        .padding({ top: 20, bottom: 20 })
        Button('▶  开始聊天', { type: ButtonType.Normal }).borderRadius(0)
          .width('100%')
          .height(44)
          .fontSize(16)
          .fontColor(Color.White)
          .backgroundColor(AppTheme.accentFill)
          .borderRadius(0)
          .onClick(async () => await this.createConversation())
        if (this.status.length > 0) {
          Text(this.status)
            .fontSize(13)
            .fontColor(AppTheme.danger)
            .margin({ top: 12 })
        }
      }
      .width('100%')
      .padding({ left: 22, right: 22, top: 28 })
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.paper)
  }

  private async createConversation(): Promise<void> {
    const resolvedTitle = this.title.trim().length > 0 ? this.title.trim() : this.addToLibrary ? '新故事' : '新对话'
    try {
      const store = await this.getStore()
      let conversation: Conversation
      if (this.addToLibrary) {
        conversation = await store.createConversation(resolvedTitle, undefined, '', 'third', '', 'god', 0, '', [], '', false, true)
      } else {
        conversation = await store.createDirectChat(resolvedTitle)
      }
      if (conversation.directChat) { router.replaceUrl({ url: 'pages/HomePage', params: { directId: conversation.id } }) }
      else { router.replaceUrl({ url: 'pages/Index', params: { conversationId: conversation.id } }) }
    } catch (error) {
      this.status = `创建失败：${String(error)}`
    }
  }

  private async getStore(): Promise<ConversationStore> {
    if (this.store === undefined) {
      this.store = new ConversationStore(getContext(this))
      await this.store.init()
    }
    return this.store
  }
}
