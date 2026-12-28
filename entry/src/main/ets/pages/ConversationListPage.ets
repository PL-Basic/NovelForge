import { router, promptAction } from '@kit.ArkUI'
import { Conversation } from '../model/Conversation'
import { Story } from '../model/Story'
import { ConversationStore } from '../service/ConversationStore'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'
import { deletionFailureMessage } from '../service/ResourceDeletion'
import { BottomNav } from '../component/BottomNav'
import { PageHeader } from '../component/PageHeader'
import { LibraryEmptyState } from '../component/LibraryEmptyState'
import { AppTheme } from '../component/AppTheme'

interface ConversationRouteParams { storyId?: string; storyTitle?: string }

@Entry
@Component
struct ConversationListPage {
  @State conversations: Conversation[] = []
  @State libraryStoryIds: string[] = []
  @State libraryStories: Story[] = []
  @State title: string = '独立故事'
  @State status: string = ''
  @State loading: boolean = true
  @State deleting: boolean = false
  @State menuId: string = ''
  @State query: string = ''
  private storyId: string = ''
  private store: ConversationStore | undefined
  private coordinator: NovelImportCoordinator | undefined

  aboutToAppear(): void {
    const params = router.getParams() as ConversationRouteParams
    if (params !== undefined) { this.storyId = params.storyId ?? ''; this.title = params.storyTitle ?? '独立故事' }
    this.load()
  }
  aboutToDisappear(): void { this.store?.close() }
  onPageShow(): void { if (!this.loading) { this.load() } }

  build() {
    Column() {
      PageHeader({ title: this.title,
        back: this.storyId.length > 0, onBack: () => { router.back() }, action: '新建故事', onAction: () => { this.createConversation() } })
      TextInput({ text: this.query, placeholder: '搜索故事会话' })
        .padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('conversationSearch').height(44)
        .fontSize(14).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
        .width('calc(100% - 40vp)').margin({ bottom: 6 }).onChange((value: string) => { this.query = value; this.menuId = '' })
      Row() {
        Text(`${this.visibleConversations().length} 条故事线`).fontSize(12).fontColor(AppTheme.muted).layoutWeight(1)
        Button('导入小说', { type: ButtonType.Normal }).height(36).fontSize(12).borderRadius(0)
          .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).padding({ left: 8, right: 0 })
          .onClick(async () => await this.importNovel())
      }.width('100%').padding({ left: 20, right: 20 })
      if (this.loading) {
        Column({ space: 12 }) {
          LoadingProgress().width(28).height(28).color(AppTheme.accent)
          Text('正在读取会话…').fontSize(13).fontColor(AppTheme.muted)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        List() {
          if (this.visibleConversations().length === 0) {
            ListItem() { LibraryEmptyState({ title: this.query.length > 0 ? '没有找到故事' : '还没有故事会话',
              icon: 'icons/book.svg' }) }
          }
          ForEach(this.visibleConversations(), (item: Conversation) => {
            ListItem() {
              Column() {
                Row({ space: 8 }) {
                  Row({ space: 12 }) {
                    Image($rawfile('icons/book.svg')).width(21).height(21).fillColor(AppTheme.accent)
                    Column({ space: 5 }) {
                      Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.storyLabel(item.storyId) + ' · ' + item.messageCount + ' 条消息')
                        .fontSize(12).fontColor(AppTheme.muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                    Text(this.formatDate(item.updatedAt)).fontSize(12).fontColor(AppTheme.muted)
                  }.layoutWeight(1).padding({ top: 14, bottom: 14 }).id(`conversationOpen_${item.id}`).onClick(() => this.openConversation(item.id))
                  Button('···', { type: ButtonType.Normal }).id(`conversationMore_${item.id}`).accessibilityText('更多会话操作')
                    .height(44).width(44).padding(0).borderRadius(0).fontSize(20).fontColor(AppTheme.accent)
                    .backgroundColor(this.menuId === item.id ? AppTheme.accentSoft : Color.Transparent).enabled(!this.deleting)
                    .onClick(() => { this.menuId = this.menuId === item.id ? '' : item.id })
                }.width('100%')
                if (this.menuId === item.id) {
                  Row({ space: 12 }) {
                    Blank().layoutWeight(1)
                    if (!this.libraryStoryIds.includes(item.storyId)) {
                      Button('加入故事库', { type: ButtonType.Normal }).borderRadius(0).fontSize(14).height(44).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
                        .enabled(!this.deleting).onClick(() => { this.menuId = ''; this.promote(item) })
                    }
                    Button('删除', { type: ButtonType.Normal }).borderRadius(0).height(44).fontSize(14).fontColor(AppTheme.danger).backgroundColor(Color.Transparent)
                      .id(`conversationDelete_${item.id}`).enabled(!this.deleting).onClick(() => this.deleteData(item))
                  }.width('100%')
                }
              }.width('100%').border({ width: { bottom: 1 }, color: AppTheme.line })
            }
          }, (item: Conversation) => `${item.id}:${item.updatedAt}:${item.messageCount}:${item.title}:${this.storyLabel(item.storyId)}`)
        }.layoutWeight(1).width('100%').padding({ left: 20, right: 20, top: 6 })
      }
      if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.muted).padding(8) }
      if (this.storyId.length === 0) { BottomNav({ selected: 'conversations' }) }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async load(): Promise<void> {
    this.loading = true
    try {
      const store = await this.getStore()
      this.conversations = await store.listConversations(this.storyId || undefined, 0, 'story')
      const stories = await store.listStories(true)
      this.libraryStories = stories
      this.libraryStoryIds = stories.map((story: Story): string => story.id)
      await (await this.getCoordinator()).resumePending()
    } catch (error) { this.status = `加载失败：${String(error)}` }
    finally { this.loading = false }
  }

  private async createConversation(): Promise<void> {
    try {
      if (this.storyId.length > 0) {
        await router.pushUrl({ url: 'pages/StoryConversationSetupPage', params: { storyId: this.storyId, storyTitle: this.title } })
        return
      }
      await router.replaceUrl({ url: 'pages/HomePage', params: { storyMode: true } })
    } catch (error) { this.status = `新建失败：${String(error)}` }
  }
  private async importNovel(): Promise<void> {
    try {
      const task = await (await this.getCoordinator()).importText()
      if (task !== undefined) { this.status = '小说已加入导入队列。'; await this.load(); await router.pushUrl({ url: 'pages/ImportRecordsPage' }) }
    } catch (error) { this.status = `导入失败：${String(error)}` }
  }
  private async promote(item: Conversation): Promise<void> { try { await (await this.getStore()).promoteConversationToStory(item.id, item.title); this.status = '已加入故事库'; await this.load() } catch (error) { this.status = `入库失败：${String(error)}` } }
  private async deleteData(item: Conversation): Promise<void> {
    if (this.deleting || this.loading) { return }
    this.deleting = true
    try {
      const choice = await promptAction.showDialog({ title: '删除会话？', message: `删除「${item.title}」及其聊天、游玩分支、整理结果和关联索引。原小说背景与其他会话保留，此操作无法恢复。`,
        buttons: [{ text: '取消', color: AppTheme.muted }, { text: '删除会话', color: AppTheme.danger }] })
      if (choice.index !== 1) { return }
      this.status = '正在删除会话及游玩分支…'
      await (await this.getStore()).deleteConversationData(item.id); this.status = '会话、游玩分支和关联资料已删除'; await this.load()
    } catch (error) {
      if (String(error).toLowerCase().indexOf('cancel') < 0) { this.status = deletionFailureMessage(error) }
    } finally { this.deleting = false }
  }
  private visibleConversations(): Conversation[] { return this.conversations.filter((item: Conversation): boolean => item.title.toLowerCase().indexOf(this.query.trim().toLowerCase()) >= 0) }
  private openConversation(id: string): void { router.pushUrl({ url: 'pages/Index', params: { conversationId: id } }) }
  private storyLabel(storyId: string): string {
    for (let index = 0; index < this.libraryStories.length; index++) {
      if (this.libraryStories[index].id === storyId) { return this.libraryStories[index].title }
    }
    return '独立故事'
  }
  private formatDate(timestamp: number): string { const date = new Date(timestamp); return `${date.getMonth() + 1}月${date.getDate()}日` }
  private async getStore(): Promise<ConversationStore> { if (this.store === undefined) { this.store = new ConversationStore(getContext(this)); await this.store.init() }; return this.store }
  private async getCoordinator(): Promise<NovelImportCoordinator> { if (this.coordinator === undefined) { this.coordinator = NovelImportCoordinator.getInstance(getContext(this)); await this.coordinator.init() }; return this.coordinator }
}
