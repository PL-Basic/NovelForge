import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { picker } from '@kit.CoreFileKit'
import { fileIo } from '@kit.CoreFileKit'
import { Conversation } from '../model/Conversation'
import { NovelImportTask } from '../model/NovelImportTask'
import { Story } from '../model/Story'
import { ConversationStore } from '../service/ConversationStore'
import { NovelImportStore } from '../service/NovelImportStore'
import { NovelImportWorker } from '../service/NovelImportWorker'
import { NovelFileStore } from '../service/NovelFileStore'
import { RegexNovelChunkProcessor } from '../service/RegexNovelChunkProcessor'
import { StoryIndexStore } from '../service/StoryIndexStore'

@Entry
@Component
struct BookshelfPage {
  @State conversations: Conversation[] = []
  @State stories: Story[] = []
  @State importTasks: NovelImportTask[] = []
  @State loading: boolean = true
  @State status: string = ''
  @State statusIsError: boolean = false
  @State pendingDeleteId: string = ''
  @State pendingDeleteTitle: string = ''
  @State deleting: boolean = false
  private store: ConversationStore | undefined
  private importStore: NovelImportStore | undefined
  private indexStore: StoryIndexStore | undefined
  private runningImportId: string = ''

  aboutToAppear(): void {
    this.loadBookshelf()
  }

  onPageShow(): void {
    if (!this.loading) {
      this.loadBookshelf()
    }
  }

  build() {
    Stack() {
      Column() {
      Row() {
        Column() {
          Text('NovelForge')
            .fontSize(28)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.ink)
          Text('故事书架')
            .fontSize(14)
            .fontColor(AppTheme.muted)
            .margin({ top: 3 })
        }
        Blank()
        Button('设置', { type: ButtonType.Normal }).borderRadius(0)
          .fontSize(14)
          .fontColor(AppTheme.accent)
          .backgroundColor(AppTheme.accentSoft)
          .borderRadius(0)
          .height(36)
          .padding({ left: 16, right: 16 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/SettingsPage' })
              .catch((err: string) => console.error('跳转设置页失败', err))
          })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 16 })

      Divider()
        .color('#E5E9F0')
        .strokeWidth(1)

      if (this.loading) {
        Column() {
          LoadingProgress()
            .color('#3B73F5')
            .width(32)
            .height(32)
          Text('正在打开故事书架...')
            .fontSize(14)
            .fontColor(AppTheme.muted)
            .margin({ top: 12 })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            Row() {
              Text('+')
                .fontSize(34)
                .fontColor(AppTheme.accent)
                .width(48)
                .height(48)
                .textAlign(TextAlign.Center)
                .borderRadius(0)
                .backgroundColor(AppTheme.accentSoft)
              Column() {
                Text('新建对话')
                  .fontSize(18)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppTheme.ink)
                Text('开始一个新的故事线')
                  .fontSize(13)
                  .fontColor(AppTheme.muted)
                  .margin({ top: 5 })
              }
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 14 })
              Blank()
              Text('›')
                .fontSize(28)
                .fontColor(AppTheme.muted)
            }
            .width('100%')
            .height(92)
            .padding({ left: 18, right: 18 })
            .backgroundColor(AppTheme.accentSoft)
            .borderRadius(0)
            .onClick(async () => {
              await this.createConversation()
            })

            Row() {
              Text('导入')
                .fontSize(22)
                .fontColor(AppTheme.accent)
                .width(48)
                .height(48)
                .textAlign(TextAlign.Center)
                .borderRadius(0)
                .backgroundColor(AppTheme.accentSoft)
              Column() {
                Text('导入小说')
                  .fontSize(18)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(AppTheme.ink)
                Text('先分析设定，再进入故事对话')
                  .fontSize(13)
                  .fontColor(AppTheme.muted)
                  .margin({ top: 5 })
              }
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 14 })
              Blank()
              Text('›')
                .fontSize(28)
                .fontColor(AppTheme.muted)
            }
            .width('100%')
            .height(84)
            .padding({ left: 18, right: 18 })
            .margin({ top: 10 })
            .backgroundColor(AppTheme.accentSoft)
            .borderRadius(0)
            .onClick(async () => {
              await this.importNovel()
            })

            if (this.importTasks.length > 0) {
              Text('导入任务')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppTheme.muted)
                .margin({ top: 24, bottom: 10 })
                .alignSelf(ItemAlign.Start)
              ForEach(
                this.importTasks,
                (item: NovelImportTask) => {
                  Row() {
                    Column() {
                      Text(item.fileName)
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(AppTheme.ink)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(`${this.importStatusText(item)} · ${Math.round(item.progress * 100)}%`)
                        .fontSize(13)
                        .fontColor(AppTheme.muted)
                        .margin({ top: 6 })
                      if (item.status === 'failed' && item.errorMessage.length > 0) {
                        Text(item.errorMessage)
                          .fontSize(11)
                          .fontColor(AppTheme.danger)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .margin({ top: 4 })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (item.status === 'processing' || item.status === 'queued') {
                      Button('暂停', { type: ButtonType.Normal }).borderRadius(0)
                        .fontSize(12)
                        .fontColor(AppTheme.muted)
                        .backgroundColor('#EEF1F5')
                        .borderRadius(0)
                        .height(30)
                        .onClick(async () => {
                          await this.pauseImport(item.id)
                        })
                    } else if (item.status === 'paused') {
                      Button('继续', { type: ButtonType.Normal }).borderRadius(0)
                        .fontSize(12)
                        .fontColor(AppTheme.accent)
                        .backgroundColor(AppTheme.accentSoft)
                        .borderRadius(0)
                        .height(30)
                        .onClick(async () => {
                          await this.resumeImport(item.id)
                        })
                    }
                    if (item.status === 'failed' || item.status === 'cancelled') {
                      Button('重试', { type: ButtonType.Normal }).borderRadius(0)
                        .fontSize(12)
                        .fontColor(AppTheme.accent)
                        .backgroundColor(AppTheme.accentSoft)
                        .borderRadius(0)
                        .height(30)
                        .margin({ left: 8 })
                        .onClick(async () => {
                          await this.resumeImport(item.id)
                        })
                    } else if (item.status !== 'completed') {
                      Button('取消', { type: ButtonType.Normal }).borderRadius(0)
                        .fontSize(12)
                        .fontColor(AppTheme.danger)
                        .backgroundColor(AppTheme.errorBubble)
                        .borderRadius(0)
                        .height(30)
                        .margin({ left: 8 })
                        .onClick(async () => {
                          await this.cancelImport(item.id)
                        })
                    }
                  }
                  .width('100%')
                  .height(70)
                  .padding({ left: 16, right: 12 })
                  .margin({ bottom: 8 })
                  .backgroundColor(AppTheme.surface)
                  .borderRadius(0)
                },
                (item: NovelImportTask) => item.id
              )
            }

            Text('故事库')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppTheme.muted)
              .margin({ top: 24, bottom: 10 })
              .alignSelf(ItemAlign.Start)

            if (this.importedStories().length > 0) {
              ForEach(
                this.importedStories(),
                (item: Story) => {
                  Row() {
                    Column() {
                      Text('故')
                        .fontSize(14)
                        .fontColor(Color.White)
                        .textAlign(TextAlign.Center)
                        .width(42)
                        .height(54)
                        .padding({ top: 16 })
                        .backgroundColor('#4C7A61')
                        .borderRadius(0)
                    }
                    Column() {
                      Text(item.title)
                        .fontSize(17)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(AppTheme.ink)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.storyStatusText(item))
                        .fontSize(13)
                        .fontColor(AppTheme.muted)
                        .margin({ top: 7 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .margin({ left: 14 })
                    .layoutWeight(1)
                    Button('新会话', { type: ButtonType.Normal }).borderRadius(0)
                      .fontSize(12)
                      .fontColor(AppTheme.accent)
                      .backgroundColor(AppTheme.accentSoft)
                      .borderRadius(0)
                      .height(30)
                      .padding({ left: 10, right: 10 })
                      .onClick(async () => {
                        await this.createStoryConversation(item)
                      })
                    Text('›')
                      .fontSize(28)
                      .fontColor(AppTheme.muted)
                  }
                  .width('100%')
                  .height(86)
                  .padding({ left: 16, right: 12 })
                  .margin({ bottom: 10 })
                  .backgroundColor(AppTheme.surface)
                  .borderRadius(0)
                  .opacity(this.canOpenStory(item) ? 1 : 0.55)
                  .onClick(async () => {
                    await this.openStory(item)
                  })
                },
                (item: Story) => item.id
              )
            }

            Text('故事中的会话')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppTheme.muted)
              .margin({ top: 14, bottom: 10 })
              .alignSelf(ItemAlign.Start)

            if (this.conversations.length === 0 && this.importedStories().length === 0) {
              Column() {
                Text('书架还是空的')
                  .fontSize(18)
                  .fontColor('#5C687A')
                Text('点击上面的卡片，创建你的第一段对话。')
                  .fontSize(13)
                  .fontColor('#9AA4B3')
                  .margin({ top: 8 })
              }
              .width('100%')
              .padding({ top: 42, bottom: 42 })
              .justifyContent(FlexAlign.Center)
            } else {
              ForEach(
                this.conversations,
                (item: Conversation) => {
                  Row() {
                    Row() {
                      Column() {
                        Text('书')
                          .fontSize(14)
                          .fontColor(Color.White)
                          .textAlign(TextAlign.Center)
                          .width(42)
                          .height(54)
                          .padding({ top: 16 })
                          .backgroundColor('#6574E8')
                          .borderRadius(0)
                      }
                      Column() {
                        Text(item.title)
                          .fontSize(17)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(AppTheme.ink)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(`${item.messageCount} 条消息 · ${this.formatDate(item.updatedAt)}`)
                          .fontSize(13)
                          .fontColor(AppTheme.muted)
                          .margin({ top: 7 })
                      }
                      .alignItems(HorizontalAlign.Start)
                      .margin({ left: 14 })
                      .layoutWeight(1)
                    }
                    .layoutWeight(1)
                    .onClick(() => {
                      this.openConversation(item.id)
                    })

                    Button('删除', { type: ButtonType.Normal }).borderRadius(0)
                      .fontSize(13)
                      .fontColor(AppTheme.danger)
                      .backgroundColor(AppTheme.errorBubble)
                      .borderRadius(0)
                      .height(32)
                      .padding({ left: 12, right: 12 })
                      .onClick(() => {
                        this.confirmDelete(item)
                      })
                  }
                  .width('100%')
                  .height(86)
                  .padding({ left: 16, right: 12 })
                  .margin({ bottom: 10 })
                  .backgroundColor(AppTheme.surface)
                  .borderRadius(0)
                },
                (item: Conversation) => item.id
              )
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 18, bottom: 24 })
        }
        .layoutWeight(1)
        .width('100%')
      }

      if (this.status.length > 0) {
        Text(this.status)
          .fontSize(13)
          .fontColor(this.statusIsError ? AppTheme.danger : AppTheme.accent)
          .padding({ left: 20, right: 20, bottom: 12 })
      }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(AppTheme.paper)

      if (this.pendingDeleteId.length > 0) {
        Column() {
          Column() {
            Text('删除会话？')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppTheme.ink)
            Text(`删除“${this.pendingDeleteTitle}”及其聊天、游玩分支、整理结果和关联索引。原小说背景与其他会话保留，此操作无法恢复。`)
              .fontSize(14)
              .fontColor(AppTheme.muted)
              .maxLines(3)
              .margin({ top: 12 })
            Row() {
              Button('取消', { type: ButtonType.Normal }).borderRadius(0)
                .fontSize(15)
                .fontColor(AppTheme.muted)
                .backgroundColor('#EEF1F5')
                .borderRadius(0)
                .height(42)
                .layoutWeight(1)
                .onClick(() => {
                  this.cancelDelete()
                })
              Button('删除', { type: ButtonType.Normal }).borderRadius(0)
                .fontSize(15)
                .fontColor(Color.White)
                .backgroundColor('#D95353')
                .borderRadius(0)
                .height(42)
                .layoutWeight(1)
                .margin({ left: 12 })
                .onClick(async () => {
                  await this.deletePendingConversation()
                })
            }
            .width('100%')
            .margin({ top: 22 })
          }
          .width('86%')
          .padding(22)
          .backgroundColor(AppTheme.surface)
          .borderRadius(0)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#66000000')
      }
    }
    .width('100%')
    .height('100%')
  }

  private async loadBookshelf(resumePending: boolean = true): Promise<void> {
    try {
      const store = await this.getStore()
      this.conversations = await store.listConversations()
      this.stories = await store.listStories()
      await this.loadImportTasks()
      if (resumePending) {
        await this.resumePendingImport()
      }
    } catch (error) {
      this.statusIsError = true
      this.status = `书架加载失败：${String(error)}`
    } finally {
      this.loading = false
    }
  }

  private async createConversation(): Promise<void> {
    try {
      await router.pushUrl({ url: 'pages/HomePage' })
    } catch (error) {
      this.statusIsError = true
      this.status = `新建对话失败：${String(error)}`
    }
  }

  private async openStory(story: Story): Promise<void> {
    if (!this.canOpenStory(story)) {
      this.statusIsError = false
      this.status = this.storyStatusText(story)
      return
    }
    try {
      const store = await this.getStore()
      const storyConversations = await store.listConversations(story.id)
      if (storyConversations.length > 0) {
        this.openConversation(storyConversations[0].id)
        return
      }
      const conversation = await store.createConversation('新对话', story.id)
      this.stories = await store.listStories()
      this.openConversation(conversation.id)
    } catch (error) {
      this.statusIsError = true
      this.status = `打开故事失败：${String(error)}`
    }
  }

  private async createStoryConversation(story: Story): Promise<void> {
    if (!this.canOpenStory(story)) {
      this.statusIsError = false
      this.status = this.storyStatusText(story)
      return
    }
    try {
      const store = await this.getStore()
      const conversation = await store.createConversation('新对话', story.id)
      this.stories = await store.listStories()
      this.openConversation(conversation.id)
    } catch (error) {
      this.statusIsError = true
      this.status = `创建故事会话失败：${String(error)}`
    }
  }

  private async importNovel(): Promise<void> {
    let privateUri: string = ''
    let createdStoryId: string = ''
    try {
      const documentPicker = new picker.DocumentViewPicker(getContext(this))
      const options = new picker.DocumentSelectOptions()
      options.fileSuffixFilters = ['文本文件|.txt']
      const uris = await documentPicker.select(options)
      if (uris.length === 0) {
        return
      }
      const sourceUri = uris[0]
      const fileName = this.fileNameFromUri(sourceUri)
      const fileStore = new NovelFileStore(getContext(this))
      privateUri = await fileStore.copyToPrivateStorage(sourceUri, fileName)
      const conversationStore = await this.getStore()
      const storyId = await conversationStore.createStory(fileName)
      createdStoryId = storyId
      const importStore = await this.getImportStore()
      const task = await importStore.createTask(storyId, fileName, privateUri)
      await this.loadBookshelf(false)
      this.statusIsError = false
      this.status = '小说已加入导入队列，处理完成后即可进入故事'
      this.scheduleImport(task.id)
    } catch (error) {
      if (privateUri.length > 0) {
        try {
          await fileIo.unlink(privateUri)
        } catch (_) {
          // 清理失败不覆盖原始导入错误。
        }
      }
      if (createdStoryId.length > 0) {
        try {
          const conversationStore = await this.getStore()
          await conversationStore.softDeleteStory(createdStoryId)
        } catch (_) {
          // 清理失败不覆盖原始导入错误。
        }
      }
      this.statusIsError = true
      this.status = `导入小说失败：${String(error)}`
    }
  }

  private async pauseImport(taskId: string): Promise<void> {
    try {
      const importStore = await this.getImportStore()
      await importStore.pauseTask(taskId)
      await this.loadBookshelf()
      this.statusIsError = false
      this.status = '导入任务已暂停'
    } catch (error) {
      this.statusIsError = true
      this.status = `暂停导入失败：${String(error)}`
    }
  }

  private async resumeImport(taskId: string): Promise<void> {
    try {
      const importStore = await this.getImportStore()
      await importStore.resumeTask(taskId)
      await this.loadBookshelf()
      this.startImport(taskId)
      this.statusIsError = false
      this.status = '导入任务已恢复'
    } catch (error) {
      this.statusIsError = true
      this.status = `恢复导入失败：${String(error)}`
    }
  }

  private async cancelImport(taskId: string): Promise<void> {
    try {
      const importStore = await this.getImportStore()
      await importStore.cancelTask(taskId)
      await this.loadBookshelf()
      this.statusIsError = false
      this.status = '导入任务已取消，已提取的数据仍保留'
    } catch (error) {
      this.statusIsError = true
      this.status = `取消导入失败：${String(error)}`
    }
  }

  private confirmDelete(conversation: Conversation): void {
    this.pendingDeleteId = conversation.id
    this.pendingDeleteTitle = conversation.title
  }

  private cancelDelete(): void {
    this.pendingDeleteId = ''
    this.pendingDeleteTitle = ''
  }

  private async deletePendingConversation(): Promise<void> {
    const conversationId = this.pendingDeleteId
    this.cancelDelete()
    await this.deleteConversation(conversationId)
  }

  private async deleteConversation(conversationId: string): Promise<void> {
    if (this.deleting || !conversationId) { return }
    this.deleting = true
    try {
      const store = await this.getStore()
      await store.deleteConversationData(conversationId)
      this.conversations = await store.listConversations()
      this.statusIsError = false
      this.status = '会话、游玩分支和关联资料已删除'
    } catch (error) {
      this.statusIsError = true
      this.status = `删除会话失败：${String(error)}`
    } finally { this.deleting = false }
  }

  private openConversation(conversationId: string): void {
    router.pushUrl({
      url: 'pages/Index',
      params: { conversationId: conversationId }
    }).catch((err: string) => {
      this.statusIsError = true
      this.status = `打开对话失败：${err}`
    })
  }

  private async getStore(): Promise<ConversationStore> {
    if (this.store === undefined) {
      this.store = new ConversationStore(getContext(this))
      await this.store.init()
    }
    return this.store
  }

  private async getImportStore(): Promise<NovelImportStore> {
    if (this.importStore === undefined) {
      this.importStore = new NovelImportStore(getContext(this))
      await this.importStore.init()
    }
    return this.importStore
  }

  private async getIndexStore(): Promise<StoryIndexStore> {
    if (this.indexStore === undefined) {
      this.indexStore = new StoryIndexStore(getContext(this))
      await this.indexStore.init()
    }
    return this.indexStore
  }

  private async startImport(taskId: string): Promise<void> {
    if (this.runningImportId.length > 0) {
      return
    }
    this.runningImportId = taskId
    try {
      const importStore = await this.getImportStore()
      const indexStore = await this.getIndexStore()
      const processor = new RegexNovelChunkProcessor(indexStore)
      const worker = new NovelImportWorker(importStore, processor, async (progressTaskId: string) => {
        await this.refreshImportTask(progressTaskId)
      })
      await worker.run(taskId)
      await this.loadImportTasks()
      const task = await importStore.getTask(taskId)
      if (task !== undefined && task.status === 'completed') {
        this.statusIsError = false
        this.status = '小说设定提取完成，可以继续完善索引后进入故事'
      }
    } catch (error) {
      this.statusIsError = true
      this.status = `小说处理失败：${String(error)}`
    } finally {
      this.runningImportId = ''
      this.startNextPendingImport()
    }
  }

  /** 新任务先保留一个短暂的 queued 窗口，让用户可以立即暂停或取消。 */
  private async scheduleImport(taskId: string): Promise<void> {
    await new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, 500)
    })
    await this.startImport(taskId)
  }

  private async refreshImportTask(taskId: string): Promise<void> {
    const importStore = await this.getImportStore()
    const refreshed = await importStore.getTask(taskId)
    if (refreshed === undefined) {
      return
    }
    const tasks: NovelImportTask[] = []
    let replaced = false
    for (let index = 0; index < this.importTasks.length; index++) {
      if (this.importTasks[index].id === taskId) {
        tasks.push(refreshed)
        replaced = true
      } else {
        tasks.push(this.importTasks[index])
      }
    }
    if (!replaced) {
      tasks.push(refreshed)
    }
    this.importTasks = tasks
  }

  private async loadImportTasks(): Promise<void> {
    const importStore = await this.getImportStore()
    this.importTasks = await importStore.listTasks()
  }

  /** 应用重新打开时，恢复上次尚未结束的协作式导入任务。 */
  private async resumePendingImport(): Promise<void> {
    if (this.runningImportId.length > 0) {
      return
    }
    await this.startNextPendingImport()
  }

  private async startNextPendingImport(): Promise<void> {
    if (this.runningImportId.length > 0) {
      return
    }
    try {
      const importStore = await this.getImportStore()
      const tasks = await importStore.listTasks()
      for (let index = 0; index < tasks.length; index++) {
        const task = tasks[index]
        if (task.status === 'queued' || task.status === 'processing') {
          this.startImport(task.id)
          return
        }
      }
    } catch (error) {
      this.statusIsError = true
      this.status = `导入队列恢复失败：${String(error)}`
    }
  }

  private importStatusText(task: NovelImportTask): string {
    if (task.status === 'queued') return '等待处理'
    if (task.status === 'processing') return '处理中'
    if (task.status === 'paused') return '已暂停'
    if (task.status === 'cancelled') return '已取消'
    if (task.status === 'completed') return '已完成'
    if (task.status === 'failed') return '处理失败'
    return '未知状态'
  }

  private canOpenStory(story: Story): boolean {
    for (let index = 0; index < this.importTasks.length; index++) {
      const task = this.importTasks[index]
      if (task.storyId === story.id) {
        return task.status === 'completed'
      }
    }
    return true
  }

  /** 独立会话也有内部 story_id 用于索引隔离，但不应在书架上重复显示为故事卡片。 */
  private importedStories(): Story[] {
    const importedIds: string[] = []
    for (let taskIndex = 0; taskIndex < this.importTasks.length; taskIndex++) {
      const storyId = this.importTasks[taskIndex].storyId
      if (importedIds.indexOf(storyId) < 0) {
        importedIds.push(storyId)
      }
    }
    const result: Story[] = []
    for (let storyIndex = 0; storyIndex < this.stories.length; storyIndex++) {
      const story = this.stories[storyIndex]
      if (importedIds.indexOf(story.id) >= 0) {
        result.push(story)
      }
    }
    return result
  }

  private storyStatusText(story: Story): string {
    for (let index = 0; index < this.importTasks.length; index++) {
      const task = this.importTasks[index]
      if (task.storyId === story.id) {
        return `${this.importStatusText(task)} · ${story.conversationCount} 个会话`
      }
    }
    return `${story.conversationCount} 个会话 · ${this.formatDate(story.updatedAt)}`
  }

  private fileNameFromUri(uri: string): string {
    const lastSlash = uri.lastIndexOf('/')
    const rawName = lastSlash >= 0 ? uri.substring(lastSlash + 1) : uri
    try {
      return decodeURIComponent(rawName) || '导入小说.txt'
    } catch (_) {
      return rawName || '导入小说.txt'
    }
  }

  private formatDate(timestamp: number): string {
    const date = new Date(timestamp)
    return `${date.getMonth() + 1}月${date.getDate()}日`
  }
}
