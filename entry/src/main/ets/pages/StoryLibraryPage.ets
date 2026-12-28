import { router, promptAction } from '@kit.ArkUI'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { Story } from '../model/Story'
import { NovelImportTask } from '../model/NovelImportTask'
import { ConversationStore } from '../service/ConversationStore'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'
import { BottomNav } from '../component/BottomNav'
import { PageHeader } from '../component/PageHeader'
import { imageDisplaySource } from '../service/ImageDisplay'
import { LibraryEmptyState } from '../component/LibraryEmptyState'
import { AppTheme } from '../component/AppTheme'
import { CharacterCardImport } from '../service/CharacterCardImport'
import { deletionFailureMessage } from '../service/ResourceDeletion'

@Entry
@Component
struct StoryLibraryPage {
  @State stories: Story[] = []
  @State tasks: NovelImportTask[] = []
  @State loading: boolean = true
  @State status: string = ''
  @State deleting: boolean = false
  @State showArchived: boolean = false
  @State query: string = ''
  private store: ConversationStore | undefined
  private coordinator: NovelImportCoordinator | undefined
  private refreshTimer: number = -1
  private refreshing: boolean = false
  private pageVisible: boolean = false

  aboutToAppear(): void { this.load() }
  onPageShow(): void {
    this.pageVisible = true
    if (!this.loading) { this.load() }
    this.startRefresh()
  }
  onPageHide(): void { this.pageVisible = false; this.stopRefresh() }
  aboutToDisappear(): void { this.pageVisible = false; this.stopRefresh() }

  build() {
    Column() {
      PageHeader({ title: '故事库', action: '导入小说',
        onAction: () => { this.importNovel() } })
      Row() {
        Button('世界卡', { type: ButtonType.Normal }).id('storyWorldCards').height(44).fontSize(14).borderRadius(0)
          .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).onClick(() => router.pushUrl({ url: 'pages/WorldCardsPage' }))
        Button(this.showArchived ? '返回书架' : '查看归档', { type: ButtonType.Normal })
          .id('storyArchiveFilter').height(44).fontSize(12).fontColor(AppTheme.muted).backgroundColor(Color.Transparent)
          .padding({ left: 0, right: 8 }).onClick(() => { this.showArchived = !this.showArchived; this.load() })
        Blank().layoutWeight(1)
        Button(this.pendingTaskCount() > 0 ? `导入记录 · ${this.pendingTaskCount()}` : '导入记录', { type: ButtonType.Normal })
          .id('openImportRecords').height(44).borderRadius(0).fontSize(13)
          .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).padding({ left: 10, right: 0 })
          .onClick(() => router.pushUrl({ url: 'pages/ImportRecordsPage' }))
      }.width('100%').padding({ left: 20, right: 20, bottom: 6 })
      TextInput({ text: this.query, placeholder: '搜索故事名称' })
        .padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('storySearch').height(44).fontSize(14).borderRadius(0)
        .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).width('calc(100% - 40vp)')
        .margin({ bottom: 12 }).onChange((value: string) => this.query = value)
      if (this.loading) {
        Column({ space: 12 }) {
          LoadingProgress().width(28).height(28).color(AppTheme.accent)
          Text('正在读取故事库…').fontSize(13).fontColor(AppTheme.muted)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column() {
            if (this.visibleStories().length === 0) {
              LibraryEmptyState({ title: this.query.length > 0 ? '没有匹配的故事' : this.showArchived ? '没有归档的故事' : '你的世界，等待入藏',
                description: this.query.length > 0 ? '试试其他名称，或清空搜索。' : this.showArchived ? '归档会保留故事和知识库，可以随时恢复。' : '导入 TXT 小说，或将会话加入故事库。' })
            } else {
              Grid() {
                ForEach(this.visibleStories(), (item: Story) => {
                GridItem() {
                  Column() {
                      Stack() {
                        if (item.coverUri.length > 0) {
                          Image(imageDisplaySource(item.coverUri)).width('100%').height(168).objectFit(ImageFit.Cover).borderRadius(0)
                        } else {
                          Column() {
                            Text('NOVELFORGE').fontSize(9).letterSpacing(2).fontColor('#CCFFFFFF').width('100%')
                            Blank().layoutWeight(1)
                            Text(this.coverLabel(item.title)).fontSize(21).fontColor(Color.White).fontWeight(FontWeight.Medium).maxLines(3)
                              .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                            Row().width(28).height(2).backgroundColor('#99FFFFFF').margin({ top: 12 })
                          }.width('100%').height(168).padding(16).alignItems(HorizontalAlign.Start)
                            .backgroundColor(this.coverColor(item.id)).borderRadius(0)
                        }
                      }.width('100%').height(168).borderRadius(0).clip(true).id(`storyCover_${item.id}`).onClick(() => this.openStory(item))
                      Text(item.title).fontSize(15).lineHeight(20).height(40).fontColor(AppTheme.ink).maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 10 }).width('100%')
                        .onClick(() => this.openStory(item))
                      Text(`${item.conversationCount} 个会话`).fontSize(11).fontColor(AppTheme.muted).margin({ top: 5 }).width('100%')
                      Row({ space: 6 }) {
                        Button('封面', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.muted).backgroundColor(Color.Transparent)
                          .height(44).layoutWeight(1).padding({ left: 2, right: 2 }).id(`storyCoverEdit_${item.id}`).onClick(async () => await this.pickCover(item))
                        Button('管理', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.muted).backgroundColor(Color.Transparent).borderRadius(0)
                          .height(44).layoutWeight(1).padding({ left: 2, right: 2 }).id(`storyManage_${item.id}`)
                          .enabled(!this.deleting)
                          .onClick(async () => await this.manageStory(item))
                      }.width('100%').margin({ top: 2 })
                    }.width('100%').padding({ top: 4, bottom: 14 }).backgroundColor(Color.Transparent).borderRadius(0)
                      .border({ width: { bottom: 1 }, color: AppTheme.line }).alignItems(HorizontalAlign.Start)
                  }
                }, (item: Story) => `${item.id}:${item.coverUri}:${item.title}:${item.conversationCount}:${item.archivedAt}`)
              }.columnsTemplate('1fr 1fr').columnsGap(12).rowsGap(12).width('100%')
                .height(Math.ceil(this.visibleStories().length / 2) * 322)
            }
            if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.muted).margin({ top: 8, bottom: 16 }) }
          }.width('100%').padding({ left: 20, right: 20, top: 4, bottom: 20 }).align(Alignment.Top)
        }.layoutWeight(1).width('100%')
      }
      BottomNav({ selected: 'stories' })
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async load(): Promise<void> {
    try {
      this.stories = (await (await this.getStore()).listStories(true)).filter((item: Story): boolean => this.showArchived ? item.archivedAt > 0 : item.archivedAt === 0)
      this.tasks = await (await this.getCoordinator()).listTasks(true)
      await (await this.getCoordinator()).resumePending()
      this.startRefresh()
    } catch (error) { this.status = `加载失败：${String(error)}` }
    finally { this.loading = false }
  }

  private async importNovel(): Promise<void> {
    try {
      const task = await (await this.getCoordinator()).importText()
      if (task !== undefined) { this.status = '小说已加入导入队列，完成索引后即可进入。'; await this.load() }
    } catch (error) { this.status = `导入失败：${String(error)}` }
  }

  private openStory(story: Story): void {
    for (let index = 0; index < this.tasks.length; index++) {
      if (this.tasks[index].storyId === story.id && this.tasks[index].status !== 'completed') {
        this.status = `《${story.title}》${this.taskText(this.tasks[index])}，请在数据库管理中查看导入记录。`
        return
      }
    }
    router.pushUrl({ url: 'pages/StoryConversationSetupPage', params: { storyId: story.id, storyTitle: story.title } })
  }
  private async archive(story: Story): Promise<void> { try { await (await this.getStore()).archiveStory(story.id, story.archivedAt === 0); this.status = story.archivedAt === 0 ? '故事已归档，可在归档列表恢复' : '故事已恢复到书架'; await this.load() } catch (error) { this.status = `归档失败：${String(error)}` } }
  private async manageStory(story: Story): Promise<void> {
    try {
      const choice = await promptAction.showActionMenu({
        title: `管理「${story.title}」`,
        buttons: [
          { text: '查看与编辑故事资料', color: AppTheme.accent },
          { text: '查看已有会话', color: AppTheme.accent },
          { text: '整理原作', color: AppTheme.accent },
          { text: story.archivedAt === 0 ? '归档故事' : '恢复到书架', color: AppTheme.muted },
          { text: '删除故事及其数据', color: AppTheme.danger }
        ]
      })
      if (choice.index === 0) {
        await router.pushUrl({ url: 'pages/StoryObjectsPage', params: { storyId: story.id, storyTitle: story.title } })
      } else if (choice.index === 1) {
        await router.pushUrl({ url: 'pages/ConversationListPage', params: { storyId: story.id, storyTitle: story.title } })
      } else if (choice.index === 2) {
        await router.pushUrl({ url: 'pages/DatabaseManagementPage', params: { storyId: story.id } })
      } else if (choice.index === 3) {
        await this.archive(story)
      } else if (choice.index === 4) {
        await this.deleteStory(story)
      }
    } catch (error) {
      if (!this.isUserCancelled(error)) { this.status = `操作失败：${String(error)}` }
    }
  }
  private visibleStories(): Story[] { return this.stories.filter((item: Story): boolean => item.title.toLowerCase().indexOf(this.query.trim().toLowerCase()) >= 0) }
  private async deleteStory(story: Story): Promise<void> {
    if (this.deleting) { return }
    this.deleting = true
    try {
      const choice = await promptAction.showDialog({ title: '删除故事', message: `删除《${story.title}》的会话、消息、知识库、导入记录和应用内原文副本？外部 TXT 和独立人物库保留。此操作无法恢复。`, buttons: [{ text: '取消', color: '#687386' }, { text: '删除', color: '#C04444' }] })
      if (choice.index !== 1) { return }
      const tasks = await (await this.getCoordinator()).listTasks()
      for (let index = 0; index < tasks.length; index++) {
        if (tasks[index].storyId === story.id && (tasks[index].status === 'queued' || tasks[index].status === 'processing' || tasks[index].status === 'paused')) {
          this.status = '请先取消该故事的导入任务，再删除故事。'
          return
        }
      }
      await (await this.getCoordinator()).assertIdle(story.id)
      this.status = '正在删除故事及关联资料…'
      await (await this.getStore()).deleteStoryData(story.id)
      this.status = '故事、会话和索引已删除'
      await this.load()
    } catch (error) {
      if (!this.isUserCancelled(error)) { this.status = deletionFailureMessage(error) }
    } finally { this.deleting = false }
  }
  private async pickCover(story: Story): Promise<void> {
    try {
      const picker = new photoAccessHelper.PhotoViewPicker()
      const result = await picker.select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1 })
      if (result.photoUris.length === 0) { return }
      const localImage = await CharacterCardImport.copyImage(getContext(this), result.photoUris[0])
      await (await this.getStore()).updateStoryCover(story.id, localImage)
      this.status = '封面已更新'
      await this.load()
    } catch (error) {
      if (!this.isUserCancelled(error)) { this.status = `封面选择失败：${String(error)}` }
    }
  }
  private isUserCancelled(error: Object): boolean {
    return String(error).toLowerCase().indexOf('cancel') >= 0
  }
  private startRefresh(): void {
    this.stopRefresh()
    if (!this.pageVisible) { return }
    if (!this.tasks.some((task: NovelImportTask) => task.status === 'queued' || task.status === 'processing')) { return }
    this.refreshTimer = setInterval(() => { this.refreshTasks() }, 3000)
  }
  private stopRefresh(): void {
    if (this.refreshTimer >= 0) { clearInterval(this.refreshTimer); this.refreshTimer = -1 }
  }
  private async refreshTasks(): Promise<void> {
    if (this.loading || this.refreshing || this.deleting) { return }
    this.refreshing = true
    try {
      this.tasks = await (await this.getCoordinator()).listTasks(true)
      if (!this.tasks.some((task: NovelImportTask) => task.status === 'queued' || task.status === 'processing')) { this.stopRefresh() }
    }
    catch (error) { this.status = `刷新导入状态失败：${String(error)}` }
    finally { this.refreshing = false }
  }
  private coverLabel(title: string): string { return title.replace(/\.txt$/i, '') }
  private pendingTaskCount(): number {
    let count = 0
    for (let index = 0; index < this.tasks.length; index++) {
      if (this.tasks[index].status === 'queued' || this.tasks[index].status === 'processing' || this.tasks[index].status === 'paused') { count++ }
    }
    return count
  }
  private coverColor(id: string): string {
    const colors: string[] = ['#416957', '#445B86', '#785B75', '#896744', '#4E7880']
    let hash = 0
    for (let index = 0; index < id.length; index++) { hash = (hash + id.charCodeAt(index)) % colors.length }
    return colors[hash]
  }
  private taskText(task: NovelImportTask): string { if (task.status === 'queued') return '等待处理'; if (task.status === 'processing') return '处理中'; if (task.status === 'paused') return '已暂停'; if (task.status === 'completed') return '已完成'; if (task.status === 'cancelled') return '已取消'; return '处理失败' }
  private formatDate(timestamp: number): string { const date = new Date(timestamp); return `${date.getMonth() + 1}月${date.getDate()}日` }
  private async getStore(): Promise<ConversationStore> { if (this.store === undefined) { this.store = new ConversationStore(getContext(this)); await this.store.init() }; return this.store }
  private async getCoordinator(): Promise<NovelImportCoordinator> { if (this.coordinator === undefined) { this.coordinator = NovelImportCoordinator.getInstance(getContext(this)); await this.coordinator.init() }; return this.coordinator }
}
