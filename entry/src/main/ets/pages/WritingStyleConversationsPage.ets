import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { WorkspaceRow } from '../component/WorkspaceRow'
import { Conversation } from '../model/Conversation'
import { ConversationStore } from '../service/ConversationStore'

@Entry
@Component
struct WritingStyleConversationsPage {
  @State loading: boolean = true
  @State conversations: Conversation[] = []
  @State status: string = ''

  aboutToAppear(): void { this.load() }

  build() {
    Column() {
      PageHeader({ title: '会话文风', back: true, onBack: () => router.back() })
      if (this.loading) { LoadingProgress().layoutWeight(1) }
      else if (this.status) {
        Text(this.status).fontSize(14).fontColor(AppTheme.muted).padding(20)
        Button('重新读取', { type: ButtonType.Normal }).borderRadius(0).onClick(() => this.load())
      } else if (!this.conversations.length) {
        Text('暂无故事会话').fontSize(14).fontColor(AppTheme.muted).padding(20)
      } else {
        List() {
          ForEach(this.conversations, (conversation: Conversation) => {
            ListItem() {
              WorkspaceRow({ title: conversation.title,
                controlId: 'writingConversation_' + conversation.id,
                onOpen: () => router.pushUrl({ url: 'pages/WritingStylePage', params: { conversationId: conversation.id } }) })
            }
          }, (conversation: Conversation) => conversation.id)
        }.id('writingConversations').layoutWeight(1).width('100%').padding({ left: 20, right: 20 })
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async load(): Promise<void> {
    this.loading = true; this.status = ''
    const store = new ConversationStore(getContext(this))
    try { this.conversations = await store.listConversations(undefined, 0, 'story') }
    catch (_) { this.status = '会话列表读取失败，请重试' }
    finally { await store.close(); this.loading = false }
  }
}
