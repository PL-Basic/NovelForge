import { AppTheme } from '../component/AppTheme'
import { router, promptAction } from '@kit.ArkUI'
import { StoryEntity, StoryEntityType } from '../model/StoryEntity'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { PageHeader } from '../component/PageHeader'
import { deletionFailureMessage } from '../service/ResourceDeletion'

interface StoryDatabaseParams {
  storyId?: string
  storyTitle?: string
}

/** 故事卡的可视化 RDB 管理入口：人物、地点、事件均可增删改查。 */
@Entry
@Component
struct StoryDatabasePage {
  @State storyId: string = ''
  @State storyTitle: string = '故事'
  @State entityType: StoryEntityType = 'character'
  @State entities: StoryEntity[] = []
  @State name: string = ''
  @State description: string = ''
  @State editingId: number = 0
  @State loading: boolean = true
  @State mutating: boolean = false
  @State status: string = ''
  private loadVersion: number = 0
  private indexStore: StoryIndexStore | undefined

  aboutToAppear(): void {
    const params = router.getParams() as StoryDatabaseParams
    if (params !== undefined) {
      this.storyId = params.storyId ?? ''
      this.storyTitle = params.storyTitle ?? '故事'
    }
    this.load()
  }

  build() {
    Column() {
      PageHeader({ title: '旧版基础设定', subtitle: this.storyTitle, back: true, onBack: () => { router.back() } })
      Row({ space: 8 }) {
        Button('关联人物', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft).height(36)
          .onClick(() => router.pushUrl({ url: 'pages/CharacterLibraryPage', params: { storyId: this.storyId, storyTitle: this.storyTitle } }))
        Button('词库', { type: ButtonType.Normal }).borderRadius(0).fontSize(14).fontColor(AppTheme.muted).backgroundColor(AppTheme.accentSoft).borderRadius(0)
          .height(36).onClick(() => router.pushUrl({ url: 'pages/VocabularyPage' }))
      }.width('100%').padding({ left: 20, right: 20, bottom: 12 })

      Row() {
        this.tab('人物', 'character')
        this.tab('地点', 'location')
        this.tab('事件', 'event')
      }.width('100%').padding({ left: 16, right: 16, top: 14, bottom: 8 })

      Scroll() {
        Column() {
          Column() {
          Row() {
            Text(this.editingId > 0 ? '编辑记录' : '新增记录').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
            if (this.editingId > 0) {
              Button('取消编辑', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.muted).backgroundColor(AppTheme.accentSoft).borderRadius(0)
                .onClick(() => this.resetForm())
            }
          }.width('100%')
          TextInput({ text: this.name, placeholder: this.entityType === 'character' ? '人物名称' : this.entityType === 'location' ? '地点名称' : '事件名称' })
            .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0).padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .height(48).margin({ top: 10 }).onChange((value: string) => this.name = value)
          TextArea({ text: this.description, placeholder: '描述、状态或补充信息' })
            .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0).padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .height(100).margin({ top: 8 }).onChange((value: string) => this.description = value)
          Button(this.editingId > 0 ? '保存修改' : '加入数据库', { type: ButtonType.Normal }).borderRadius(0).width('100%').height(44).margin({ top: 10 })
            .fontColor(Color.White).backgroundColor(AppTheme.accentFill).borderRadius(0)
            .onClick(async () => await this.save())
        }.enabled(!this.mutating && !this.loading).width('100%').padding(16).backgroundColor(AppTheme.surface).borderRadius(0)

        Row() {
          Text(`${this.typeLabel()} · ${this.entities.length} 条`).fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
          Button('刷新', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft).borderRadius(0)
            .onClick(async () => await this.load())
        }.width('100%').margin({ top: 16, bottom: 8 })
        if (this.loading) {
          LoadingProgress().margin({ top: 24 })
        } else if (this.entities.length === 0) {
          Text('暂无记录').fontSize(13).fontColor(AppTheme.muted).padding({ top: 20, bottom: 24 })
        } else {
          ForEach(this.entities, (entity: StoryEntity) => {
            Row() {
              Column() {
                Text(entity.name).fontSize(16).fontColor(AppTheme.ink).maxLines(1)
                Text(entity.description.length > 0 ? entity.description : '暂无描述').fontSize(13).fontColor(AppTheme.muted)
                  .margin({ top: 6 }).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Button('编辑', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft).borderRadius(0)
                .onClick(() => this.edit(entity))
              Button('删除', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.danger).backgroundColor(AppTheme.errorBubble).borderRadius(0).margin({ left: 6 })
                .enabled(!this.mutating)
                .onClick(async () => await this.remove(entity))
            }.width('100%').padding(14).margin({ bottom: 8 }).backgroundColor(AppTheme.surface).borderRadius(0)
          }, (entity: StoryEntity) => `${entity.type}-${entity.id}-${entity.updatedAt}`)
        }
        if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).margin({ top: 8, bottom: 16 }) }
          }.width('100%').padding({ left: 16, right: 16, bottom: 16 })
        }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  tab(label: string, type: StoryEntityType) {
    Button(label, { type: ButtonType.Normal }).borderRadius(0).layoutWeight(1).height(36).fontSize(13)
      .fontColor(this.entityType === type ? Color.White : '#58708A')
      .backgroundColor(this.entityType === type ? '#2D8A73' : '#EEF3F8').borderRadius(0)
      .margin({ left: 3, right: 3 }).enabled(!this.mutating).onClick(async () => { this.entityType = type; this.resetForm(); await this.load() })
  }

  private async load(): Promise<void> {
    if (this.storyId.length === 0) { this.loading = false; return }
    const version = ++this.loadVersion
    this.loading = true
    try {
      const rows = await (await this.getStore()).listEntities(this.storyId, this.entityType)
      if (version === this.loadVersion) { this.entities = rows }
    } catch (error) {
      if (version === this.loadVersion) { this.entities = []; this.status = `读取失败：${String(error)}` }
    } finally { if (version === this.loadVersion) { this.loading = false } }
  }

  private edit(entity: StoryEntity): void { if (this.mutating) { return }; this.editingId = entity.id; this.name = entity.name; this.description = entity.description }
  private resetForm(): void { this.editingId = 0; this.name = ''; this.description = '' }
  private async save(): Promise<void> {
    if (this.mutating || this.loading || !this.storyId) { return }
    this.mutating = true
    try {
      await (await this.getStore()).saveEntity(this.storyId, this.entityType, this.name, this.description, this.editingId)
      this.status = this.editingId > 0 ? '记录已更新' : '记录已加入数据库'
      this.resetForm()
      await this.load()
    } catch (error) { this.status = `保存失败：${String(error)}` }
    finally { this.mutating = false }
  }
  private async remove(entity: StoryEntity): Promise<void> {
    if (this.mutating || this.loading) { return }
    this.mutating = true
    try {
      const choice = await promptAction.showDialog({ title: '删除记录', message: `确定删除“${entity.name}”？相关时间线引用也会被清理。`, buttons: [{ text: '取消', color: '#687386' }, { text: '删除', color: '#C04444' }] })
      if (choice.index !== 1) { return }
      await (await this.getStore()).deleteEntity(this.storyId, entity.type, entity.id)
      if (this.editingId === entity.id) { this.resetForm() }
      this.status = '记录已删除'; await this.load()
    }
    catch (error) {
      if (String(error).toLowerCase().indexOf('cancel') < 0) { this.status = deletionFailureMessage(error) }
    } finally { this.mutating = false }
  }
  private typeLabel(): string { if (this.entityType === 'character') return '人物'; if (this.entityType === 'location') return '地点'; return '事件' }
  private async getStore(): Promise<StoryIndexStore> { if (this.indexStore === undefined) { this.indexStore = new StoryIndexStore(getContext(this)); await this.indexStore.init() }; return this.indexStore }
}
