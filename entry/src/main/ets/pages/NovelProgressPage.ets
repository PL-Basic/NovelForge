import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { ConversationStore } from '../service/ConversationStore'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'
import { NovelSource, NovelSection } from '../model/NovelProgress'
import { PageHeader } from '../component/PageHeader'

interface NovelProgressRoute { conversationId?: string }

class SectionDataSource implements IDataSource {
  private items: NovelSection[] = []
  private listeners: DataChangeListener[] = []
  totalCount(): number { return this.items.length }
  getData(index: number): NovelSection { return this.items[index] }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners = this.listeners.filter((item) => item !== listener) }
  update(items: NovelSection[]): void { this.items = items; for (const listener of this.listeners) { listener.onDataReloaded() } }
}

@Entry
@Component
struct NovelProgressPage {
  @State sources: NovelSource[] = []
  @State sourceNames: string[] = []
  @State sourceIndex: number = 0
  @State selectedStart: number = -1
  @State selectedTitle: string = '尚未选择'
  @State loading: boolean = true
  @State saving: boolean = false
  @State status: string = ''
  @State wholeBook: boolean = false
  private conversationId: string = ''
  private store: ConversationStore | undefined
  private sections: NovelSection[] = []
  private source: SectionDataSource = new SectionDataSource()
  private loadVersion: number = 0
  private active: boolean = true
  private work: Promise<void> = Promise.resolve()

  aboutToAppear(): void {
    this.conversationId = (router.getParams() as NovelProgressRoute)?.conversationId ?? ''
    this.work = this.load()
  }

  aboutToDisappear(): void {
    this.loadVersion++
    this.active = false
    this.work.finally(async () => await this.store?.close()).catch((error: Error) => console.error('原文进度页关闭失败', error.message))
  }

  build() {
    Column() {
      PageHeader({ title: '原文定位', back: true, onBack: () => { router.back() } })
      Text('开启全书背景可能引用后续章节。')
        .fontSize(13).fontColor(AppTheme.muted).lineHeight(20).width('100%').padding({ left: 16, right: 16, bottom: 12 })
      if (this.sources.length > 0) {
        Select(this.options()).selected(this.sourceIndex).value(this.sourceNames[this.sourceIndex] ?? '')
          .width('90%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line })
          .enabled(!this.loading && !this.saving).id('novelProgressSource')
          .onSelect((index: number) => { this.sourceIndex = index; this.selectedStart = -1; this.selectedTitle = '尚未选择'; this.work = this.loadSections() })
        Row() {
          Text('使用整本小说作为世界书背景').fontSize(14).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.wholeBook }).id('novelWholeBook').enabled(!this.loading && !this.saving)
            .onChange((value: boolean) => { this.wholeBook = value; if (!value) { this.work = this.loadSections() } })
        }.width('90%').padding({ top: 8, bottom: 8 })
        if (!this.wholeBook) {
        TextInput({ placeholder: '查找章名，例如 第一章' })
          .padding({ left: 12, right: 12, top: 10, bottom: 10 }).width('90%').height(42).margin({ top: 8, bottom: 8 })
          .borderRadius(0).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine })
          .id('novelProgressSearch').onChange((value: string) => this.filter(value))
        }
      }
      if (this.loading) {
        Column({ space: 10 }) { LoadingProgress().width(30).height(30); Text('正在读取原文目录…').fontSize(13).fontColor(AppTheme.muted) }
          .layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      }
      else if (this.wholeBook) {
        Text('仅向 AI 发送相关原文片段。')
          .id('novelWholeBookNotice').fontSize(15).lineHeight(26).fontColor(AppTheme.muted).padding(20).width('100%').layoutWeight(1)
      } else {
        List() {
          LazyForEach(this.source, (section: NovelSection) => {
            ListItem() {
              Column({ space: 4 }) {
                Text(section.title).fontSize(15).fontColor(this.selectedStart === section.start ? AppTheme.accent : AppTheme.ink)
                Text(`原文 ${section.start}～${section.end}`).fontSize(11).fontColor(AppTheme.muted)
              }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
                .backgroundColor(this.selectedStart === section.start ? AppTheme.accentSoft : AppTheme.surface)
                .onClick(() => { this.selectedStart = section.start; this.selectedTitle = section.title; this.status = '' })
            }
          }, (section: NovelSection) => `${this.sourceIndex}:${section.start}`)
        }.width('100%').layoutWeight(1).cachedCount(2).id('novelProgressSections')
      }
      Text(`当前选择：${this.selectedTitle}`).fontSize(13).width('100%').padding(12).id('novelProgressSelection')
      if (this.status) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).width('100%').padding({ left: 12, right: 12 }) }
      Button(this.saving ? '保存中…' : '保存原文进度', { type: ButtonType.Normal }).width('90%').height(42).borderRadius(0)
        .enabled(!this.loading && !this.saving && (this.wholeBook || this.selectedStart >= 0)).id('novelProgressSave').margin({ bottom: 16 })
        .onClick(async () => { this.work = this.save(); await this.work })
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private options(): SelectOption[] { return this.sourceNames.map((name: string): SelectOption => { return { value: name } }) }
  private filter(value: string): void { this.source.update(this.sections.filter((item: NovelSection) => item.title.includes(value.trim()))) }

  private async load(): Promise<void> {
    try {
      if (!this.conversationId) { throw new Error('缺少会话编号') }
      this.store = new ConversationStore(getContext(this)); await this.store.init()
      const conversation = await this.store.getConversation(this.conversationId)
      if (conversation === undefined) { throw new Error('会话不可用') }
      await NovelImportCoordinator.getInstance(getContext(this)).ensureNovelEvidence(conversation.storyId)
      const progress = await this.store.getNovelProgress()
      const sources = await progress.listLibrarySources(conversation.storyId)
      this.sources = sources
      this.sourceNames = sources.map((source) => source.name)
      const current = await progress.get(this.conversationId)
      if (!this.active) { return }
      if (current !== undefined) {
        this.wholeBook = current.wholeBook
        const index = this.sources.findIndex((s: NovelSource) => s.id === current.sourceId)
        if (index >= 0) { this.sourceIndex = index; this.selectedStart = current.start; this.selectedTitle = current.title }
        else { this.selectedStart = -1; this.selectedTitle = '原来源已失效，请重新选择'; this.status = '原来源未完成或已删除，尚未替换为其他来源' }
      }
      if (this.sources.length === 0) { this.status = '暂无完整小说来源，请先导入并等待索引完成'; this.loading = false; return }
      await this.loadSections()
    } catch (error) { if (this.active) { this.status = String(error); this.loading = false } }
  }

  private async loadSections(): Promise<void> {
    const version = ++this.loadVersion
    if (this.wholeBook) { this.loading = false; return }
    this.loading = true
    try {
      if (this.store === undefined) { throw new Error('页面未初始化') }
      const conversation = await this.store.getConversation(this.conversationId)
      if (conversation === undefined) { throw new Error('会话不可用') }
      const sections = await (await this.store.getNovelProgress()).sections(conversation.storyId, this.sources[this.sourceIndex].id)
      if (version !== this.loadVersion) { return }
      this.sections = sections; this.source.update(sections)
    } catch (error) { if (version === this.loadVersion) { this.status = String(error) } }
    finally { if (version === this.loadVersion) { this.loading = false } }
  }

  private async save(): Promise<void> {
    if (this.saving || this.store === undefined || (!this.wholeBook && this.selectedStart < 0)) { return }
    this.saving = true
    try {
      const progress = await this.store.getNovelProgress()
      if (this.wholeBook) { await progress.setWholeBook(this.conversationId, this.sources[this.sourceIndex].id); this.selectedTitle = '全书背景' }
      else { await progress.set(this.conversationId, this.sources[this.sourceIndex].id, this.selectedStart) }
      this.status = this.wholeBook ? '已启用全书背景，每轮从整本小说检索相关原文' : '原文进度已保存'
    }
    catch (error) { this.status = String(error) }
    finally { this.saving = false }
  }
}
