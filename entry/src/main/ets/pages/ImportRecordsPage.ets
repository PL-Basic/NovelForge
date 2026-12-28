import { AppTheme } from '../component/AppTheme'
import { router, promptAction } from '@kit.ArkUI'
import { NovelImportTask } from '../model/NovelImportTask'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'
import { PageHeader } from '../component/PageHeader'

/** 独立的导入记录页，类似下载中心；记录删除不会影响故事卡和索引。 */
@Entry
@Component
struct ImportRecordsPage {
  @State tasks: NovelImportTask[] = []
  @State loading: boolean = true
  @State status: string = ''
  private coordinator: NovelImportCoordinator | undefined
  private refreshTimer: number = -1
  private revision: number = 0
  private refreshing: boolean = false
  private pageVisible: boolean = false

  onPageShow(): void { this.pageVisible = true; this.load() }
  onPageHide(): void { this.pageVisible = false; this.stopRefresh() }
  aboutToDisappear(): void { this.pageVisible = false; this.stopRefresh() }

  build() {
    Column() {
      PageHeader({ title: '导入记录', back: true, onBack: () => { router.back() } })
      if (this.loading) {
        Column({ space: 12 }) {
          LoadingProgress().width(28).height(28).color(AppTheme.accent)
          Text('正在读取导入记录…').fontSize(13).fontColor(AppTheme.muted)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.tasks.length === 0) {
        Column() {
          Text('暂无导入记录').fontSize(20).fontColor(AppTheme.ink)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        List() {
          ForEach(this.tasks, (task: NovelImportTask) => {
            ListItem() {
              Row() {
                Text(task.status === 'completed' ? '✓' : '↓').fontSize(24)
                  .fontColor(task.status === 'failed' ? AppTheme.danger : AppTheme.accent).width(44)
                Column() {
                  Text(task.fileName).fontSize(16).fontColor(AppTheme.ink).maxLines(1)
                  Text(`${this.taskText(task)} · ${Math.round(task.progress * 100)}%`)
                    .fontSize(13).fontColor(task.status === 'failed' ? '#C04444' : '#8994A5').margin({ top: 6 })
                  if (task.errorMessage.length > 0) { Text(task.errorMessage).fontSize(11).fontColor(AppTheme.danger).maxLines(1).margin({ top: 4 }) }
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                if (task.status === 'queued' || task.status === 'processing') {
                  Button('暂停', { type: ButtonType.Normal }).borderRadius(0).fontSize(11).onClick(async () => await this.pause(task.id))
                } else if (task.status === 'paused') {
                  Button('继续', { type: ButtonType.Normal }).borderRadius(0).fontSize(11).onClick(async () => await this.resume(task.id))
                } else if (task.status === 'failed' || task.status === 'cancelled') {
                  Button('重试', { type: ButtonType.Normal }).borderRadius(0).fontSize(11).onClick(async () => await this.resume(task.id))
                }
                if (task.status === 'completed' || task.status === 'cancelled' || task.status === 'failed') {
                  if (task.status === 'completed') {
                    Button('整理原作', { type: ButtonType.Normal }).borderRadius(0).fontSize(11).id(`canonOpen-${task.id}`)
                      .onClick(() => { router.pushUrl({ url: 'pages/CanonKnowledgePage', params: { storyId: task.storyId, sourceId: task.id, name: task.fileName } }) })
                  }
                  Button('移除记录', { type: ButtonType.Normal }).borderRadius(0).fontSize(11).fontColor(AppTheme.danger).margin({ left: 6 })
                    .onClick(async () => await this.deleteTask(task))
                } else {
                  Button('取消', { type: ButtonType.Normal }).borderRadius(0).fontSize(11).fontColor(AppTheme.danger).margin({ left: 6 })
                    .onClick(async () => await this.cancel(task.id))
                }
              }.width('100%').padding(16).backgroundColor(AppTheme.surface).borderRadius(0)
            }.margin({ left: 14, right: 14, bottom: 10 })
          }, (task: NovelImportTask) => `${task.id}-${task.status}-${task.progress}-${task.errorMessage}`)
        }.layoutWeight(1).width('100%').padding({ top: 14, bottom: 14 })
      }
      if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.muted).padding(10) }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async load(): Promise<void> {
    const revision = ++this.revision
    this.stopRefresh()
    try {
      const coordinator = await this.getCoordinator()
      await coordinator.resumePending()
      const tasks = await coordinator.listTasks()
      if (revision !== this.revision) { return }
      this.tasks = tasks
      this.startRefresh()
    } catch (error) { this.status = `加载失败：${String(error)}` }
    finally { this.loading = false }
  }
  private async pause(id: string): Promise<void> { await (await this.getCoordinator()).pause(id); await this.load() }
  private async resume(id: string): Promise<void> { await (await this.getCoordinator()).resume(id); await this.load() }
  private async cancel(id: string): Promise<void> { await (await this.getCoordinator()).cancel(id); await this.load() }
  private async deleteTask(task: NovelImportTask): Promise<void> {
    try {
      const choice = await promptAction.showDialog({ title: '移除导入记录',
        message: `从列表移除「${task.fileName}」？原文和整理进度保留，可在“设置 → 数据库管理”中继续整理或恢复记录。`,
        buttons: [{ text: '取消', color: AppTheme.muted }, { text: '移除', color: AppTheme.accent }] })
      if (choice.index !== 1) { return }
      await (await this.getCoordinator()).deleteTask(task.id)
      this.status = '记录已移除，原文和资料已保留'
      await this.load()
    } catch (error) { this.status = `移除失败：${String(error)}` }
  }
  private startRefresh(): void {
    this.stopRefresh()
    if (!this.pageVisible || !this.tasks.some((task: NovelImportTask) => task.status === 'queued' || task.status === 'processing')) { return }
    this.refreshTimer = setInterval(() => this.refresh(), 3000)
  }
  private stopRefresh(): void { if (this.refreshTimer >= 0) { clearInterval(this.refreshTimer); this.refreshTimer = -1 } }
  private async refresh(): Promise<void> {
    if (this.loading || this.refreshing) { return }
    this.refreshing = true
    const revision = this.revision
    try {
      const tasks = await (await this.getCoordinator()).listTasks()
      if (revision !== this.revision) { return }
      this.tasks = tasks
      if (!this.tasks.some((task: NovelImportTask) => task.status === 'queued' || task.status === 'processing')) { this.stopRefresh() }
    } catch (_) { this.stopRefresh(); this.status = '导入进度读取失败，请重新进入' }
    finally { this.refreshing = false }
  }
  private taskText(task: NovelImportTask): string { if (task.status === 'queued') return '等待处理'; if (task.status === 'processing') return '处理中'; if (task.status === 'paused') return '已暂停'; if (task.status === 'completed') return '已完成'; if (task.status === 'cancelled') return '已取消'; return '处理失败' }
  private async getCoordinator(): Promise<NovelImportCoordinator> { if (this.coordinator === undefined) { this.coordinator = NovelImportCoordinator.getInstance(getContext(this)); await this.coordinator.init() }; return this.coordinator }
}
