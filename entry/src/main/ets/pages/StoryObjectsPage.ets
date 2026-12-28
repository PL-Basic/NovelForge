import { router, promptAction } from '@kit.ArkUI'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { StoryObject, StoryObjectType, StoryObjectEvidence } from '../model/StoryObject'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'

interface ObjectLibraryRoute { storyId?: string; storyTitle?: string }

@Entry
@Component
struct StoryObjectsPage {
  @State storyTitle: string = ''
  @State objects: StoryObject[] = []
  @State query: string = ''
  @State filter: number = 0
  @State limit: number = 40
  @State editing: boolean = false
  @State objectId: number = 0
  @State objectTypeIndex: number = 0
  @State name: string = ''
  @State aliases: string = ''
  @State summary: string = ''
  @State confirmed: boolean = true
  @State evidence: StoryObjectEvidence[] = []
  @State busy: boolean = false
  @State status: string = ''
  private storyId: string = ''
  private store: StoryIndexStore | undefined
  private work: Promise<void> = Promise.resolve()
  private scroller: Scroller = new Scroller()
  private types: StoryObjectType[] = ['character', 'location', 'event', 'animal', 'ecology', 'item', 'organization', 'ability', 'other']
  private labels: string[] = ['人物', '地点', '事件', '动物', '生态', '物品', '组织', '能力', '其他']

  aboutToAppear(): void {
    const route = router.getParams() as ObjectLibraryRoute
    this.storyId = route?.storyId ?? ''; this.storyTitle = route?.storyTitle ?? '故事'
    this.work = this.load()
  }
  onPageShow(): void { if (this.store !== undefined && !this.busy && !this.editing) { this.work = this.load() } }
  aboutToDisappear(): void { this.work.finally(async () => await this.store?.close()).catch(() => console.error('对象资料页关闭失败')) }

  build() {
    Column() {
      PageHeader({ title: this.editing ? this.objectId > 0 ? '编辑故事对象' : '新建故事对象' : '故事资料', subtitle: this.storyTitle,
        back: true, onBack: () => { if (this.editing) { this.editing = false } else { router.back() } },
        action: this.editing ? '保存' : '新建对象', disabled: this.busy, actionId: 'objectLibraryAction',
        onAction: () => { if (this.editing) { this.work = this.save() } else { this.newObject() } } })
      if (!this.editing) {
        Row({ space: 8 }) {
          TextInput({ text: this.query, placeholder: '搜索名称或别名' })
            .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('objectSearch').height(40).layoutWeight(1).fontSize(14)
            .borderRadius(0).backgroundColor(AppTheme.surface).onChange((value: string) => { this.query = value; this.limit = 40 })
          Select(this.typeOptions(true)).selected(this.filter).value(this.filter === 0 ? '全部对象' : this.labels[this.filter - 1])
            .height(40).font({ size: 13 }).borderRadius(0).backgroundColor(AppTheme.surface).width(110)
            .onSelect((index: number) => { this.filter = index; this.limit = 40 })
        }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
      }
      if (this.busy) { LoadingProgress().width(24).height(24).color(AppTheme.accent).margin(8) }
      if (this.status.length > 0) { Text(this.status).id('objectStatus').fontSize(12).fontColor(AppTheme.muted).width('100%').padding({ left: 20, right: 20, bottom: 12 }) }
      Scroll(this.scroller) {
        Column({ space: 12 }) {
          if (this.editing) {
            this.label('类型')
            Select(this.typeOptions(false)).selected(this.objectTypeIndex).value(this.labels[this.objectTypeIndex])
              .width('100%').height(42).backgroundColor(AppTheme.surface).borderRadius(0).onSelect((index: number) => this.objectTypeIndex = index)
            this.label('对象名称')
            TextInput({ text: this.name, placeholder: '必填，相同名称不会自动合并' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('objectName').height(44).borderRadius(0)
              .backgroundColor(AppTheme.surface).onChange((value: string) => this.name = value)
            this.label('别名')
            TextInput({ text: this.aliases, placeholder: '同一身份使用过的其他名字' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('objectAliases').height(44).borderRadius(0)
              .backgroundColor(AppTheme.surface).onChange((value: string) => this.aliases = value)
            this.label('基础资料')
            TextArea({ text: this.summary, placeholder: '稳定设定与核对说明。变身、受伤等时变状态应记录在会话时间线中。' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .id('objectSummary').height(150).fontSize(15).lineHeight(24).borderRadius(0).backgroundColor(AppTheme.surface)
              .onChange((value: string) => this.summary = value)
            Row() {
              Text('已经核对这个对象的身份').fontSize(14).fontColor(AppTheme.ink).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.confirmed }).selectedColor(AppTheme.accent).onChange((value: boolean) => this.confirmed = value)
            }.width('100%').padding(12).backgroundColor(AppTheme.surface)
            Text('确认身份不等于确认所有剧情事实，也不表示每个角色已经知道这些资料。更名不会改写原文出处。')
              .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
            if (this.objectId > 0) {
              this.label(`原文出处 · 最多显示 50 条 · 对象 #${this.objectId}`)
              if (this.evidence.length === 0) { Text('没有关联的原文出处。手工设定不会被伪装成小说原句。').fontSize(12).fontColor(AppTheme.muted).width('100%') }
              ForEach(this.evidence, (item: StoryObjectEvidence) => {
                Column({ space: 6 }) {
                  Text(item.quote).fontSize(14).lineHeight(22).width('100%').copyOption(CopyOptions.InApp)
                  Text(`${item.sourceId} · 原文 ${item.start}～${item.end} · ${item.matchesSource ? '与原文一致' : '出处不一致，需核对'}`)
                    .fontSize(11).fontColor(item.matchesSource ? AppTheme.muted : AppTheme.danger).width('100%')
                }.width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line })
              }, (item: StoryObjectEvidence) => `${item.id}`)
              Button('删除这个对象', { type: ButtonType.Normal }).id('objectDelete').height(40).fontSize(13).borderRadius(0)
                .fontColor(AppTheme.danger).backgroundColor(AppTheme.errorBubble).width('100%').enabled(!this.busy).onClick(() => { this.work = this.remove() })
            }
          } else {
            Row() {
              Text(`共 ${this.filtered().length} 个对象`).fontSize(12).fontColor(AppTheme.muted).layoutWeight(1)
              Button('旧版基础设定', { type: ButtonType.Normal }).height(32).fontSize(12).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).padding({ left: 8, right: 0 })
                .onClick(() => { router.pushUrl({ url: 'pages/StoryDatabasePage', params: { storyId: this.storyId, storyTitle: this.storyTitle } }) })
            }.width('100%')
            Text('这里显示统一对象库，包含导入生成的待确认候选。同名对象保持独立，点击查看资料与原文出处。')
              .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
            ForEach(this.filtered().slice(0, this.limit), (item: StoryObject) => {
              Row({ space: 10 }) {
                Column({ space: 5 }) {
                  Text(item.canonicalName).fontSize(16).fontColor(AppTheme.ink).maxLines(1).width('100%').textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${this.labels[this.types.indexOf(item.objectType)]} · ${item.isConfirmed ? '身份已核对' : '待确认候选'} · #${item.id}`)
                    .fontSize(11).fontColor(item.isConfirmed ? AppTheme.accent : AppTheme.muted)
                  if (item.summary.length > 0) { Text(item.summary).fontSize(12).fontColor(AppTheme.muted).maxLines(2).width('100%') }
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text('编辑 ›').fontSize(12).fontColor(AppTheme.accent)
              }.width('100%').padding(14).backgroundColor(AppTheme.surface).borderRadius(0).border({ width: 1, color: AppTheme.line })
                .id(`storyObject_${item.id}`).onClick(() => { this.work = this.edit(item) })
            }, (item: StoryObject) => `${item.id}-${item.updatedAt}`)
            if (this.filtered().length === 0) { Text('没有匹配的对象，可以调整搜索或新建。').fontSize(13).fontColor(AppTheme.muted).padding(24) }
            if (this.filtered().length > this.limit) {
              Button('加载更多对象', { type: ButtonType.Normal }).height(40).fontSize(13).borderRadius(0)
                .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent).onClick(() => this.limit += 40)
            }
          }
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder private label(text: string) { Text(text).fontSize(13).fontColor(AppTheme.muted).width('100%') }
  private typeOptions(all: boolean): SelectOption[] { const result: SelectOption[] = all ? [{ value: '全部对象' }] : []; for (const label of this.labels) { result.push({ value: label }) }; return result }
  private filtered(): StoryObject[] { const q = this.query.trim().toLowerCase(); return this.objects.filter((item: StoryObject): boolean =>
    (this.filter === 0 || item.objectType === this.types[this.filter - 1]) && `${item.canonicalName}\n${item.aliases}`.toLowerCase().indexOf(q) >= 0) }
  private async getStore(): Promise<StoryIndexStore> { if (this.store === undefined) { this.store = new StoryIndexStore(getContext(this)); await this.store.init() }; return this.store }
  private async load(): Promise<void> { this.busy = true; try { if (!this.storyId) { throw new Error('缺少故事标识') }; this.objects = await (await this.getStore()).listStoryObjects(this.storyId) } catch (error) { this.status = `读取失败：${String(error)}` } finally { this.busy = false } }
  private newObject(): void { this.objectId = 0; this.objectTypeIndex = Math.max(0, this.filter - 1); this.name = ''; this.aliases = ''; this.summary = ''; this.confirmed = true; this.evidence = []; this.editing = true; this.status = ''; this.scroller.scrollEdge(Edge.Top) }
  private async edit(item: StoryObject): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { const evidence = await (await this.getStore()).listObjectEvidence(this.storyId, item.id)
      this.objectId = item.id; this.objectTypeIndex = this.types.indexOf(item.objectType); this.name = item.canonicalName; this.aliases = item.aliases; this.summary = item.summary; this.confirmed = item.isConfirmed; this.evidence = evidence; this.editing = true; this.status = ''; this.scroller.scrollEdge(Edge.Top)
    } catch (error) { this.status = `读取出处失败：${String(error)}` } finally { this.busy = false }
  }
  private async save(): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { await (await this.getStore()).saveStoryObject(this.storyId, this.types[this.objectTypeIndex], this.name, this.aliases, this.summary, this.confirmed ? 'confirmed' : 'draft', this.confirmed, this.objectId)
      this.editing = false; this.status = '对象资料已保存'; await this.load()
    } catch (error) { this.status = `保存失败：${String(error)}` } finally { this.busy = false }
  }
  private async remove(): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { const choice = await promptAction.showDialog({ title: '删除故事对象？', message: `删除「${this.name}」及其对象关联记录。原文和其他故事保留，已有请求中引用它的记忆将失效。`, buttons: [{ text: '取消', color: AppTheme.muted }, { text: '删除对象', color: AppTheme.danger }] })
      if (choice.index !== 1) { return }; await (await this.getStore()).deleteStoryObject(this.storyId, this.objectId); this.editing = false; this.status = '对象已删除'; await this.load()
    } catch (error) { this.status = `删除失败：${String(error)}` } finally { this.busy = false }
  }
}
