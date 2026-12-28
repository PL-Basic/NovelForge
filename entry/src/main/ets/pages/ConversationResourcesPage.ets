import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { NavigationEntry } from '../component/NavigationEntry'
import { AppTheme } from '../component/AppTheme'
import { ConversationStore } from '../service/ConversationStore'
import { NovelSource } from '../model/NovelProgress'

interface ResourcesParams { conversationId?: string; storyId?: string; storyTitle?: string }

@Entry
@Component
struct ConversationResourcesPage {
  @State conversationId: string = ''
  @State storyId: string = ''
  @State storyTitle: string = ''
  @State sources: NovelSource[] = []
  @State sourceIndex: number = 0
  @State sourceNames: string[] = []
  @State loading: boolean = true
  @State status: string = ''
  @State maintenance: boolean = false
  private store: ConversationStore | undefined
  private work: Promise<void> = Promise.resolve()
  private active: boolean = true
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    const params = router.getParams() as ResourcesParams
    this.conversationId = params?.conversationId ?? ''
    this.storyId = params?.storyId ?? ''
    this.storyTitle = params?.storyTitle ?? ''
    this.work = this.load()
  }
  aboutToDisappear(): void {
    this.active = false
    this.work.finally(async () => await this.store?.close()).catch(() => {})
  }

  onBackPress(): boolean {
    if (!this.maintenance) { return false }
    this.showMaintenance(false)
    return true
  }

  private back(): void {
    if (this.maintenance) { this.showMaintenance(false) } else { router.back() }
  }

  private showMaintenance(value: boolean): void {
    this.maintenance = value
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  build() {
    Column() {
      PageHeader({ title: this.maintenance ? '手动修正' : '世界资料与剧情记录', subtitle: this.storyTitle, back: true, onBack: () => this.back() })
      Scroll(this.scroller) {
        Column({ space: 10 }) {
          if (this.loading) { LoadingProgress().width(24).height(24) }
          if (this.status) { Text(this.status).fontSize(13).fontColor(AppTheme.muted).width('100%') }
          if (this.maintenance) {
            this.manualEntries()
          } else {
          Text('共享背景').fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ bottom: 2 })
          if (!this.loading && this.sources.length === 0 && !this.status) {
            Text('暂无原文，请先在故事库导入小说。').fontSize(13).fontColor(AppTheme.muted).width('100%')
          }
          if (this.sources.length > 1) {
            Select(this.sourceNames.map((name: string): SelectOption => { return { value: name } }))
              .selected(this.sourceIndex).value(this.sourceNames[this.sourceIndex] ?? '').width('100%')
              .height(44).font({ size: 14 }).fontColor(AppTheme.ink).backgroundColor(AppTheme.surface)
              .border({ width: 1, color: AppTheme.inputLine }).borderRadius(0).id('resourcesArchiveSource')
              .onSelect((index: number) => this.sourceIndex = index)
          }
          NavigationEntry({ title: '原作档案', controlId: 'resourcesCanon', disabled: this.loading || this.sources.length === 0,
            onOpen: () => this.openArchive() })
          NavigationEntry({ title: '背景原文与参考范围', controlId: 'resourcesSource', disabled: this.loading || this.storyId.length === 0,
            onOpen: () => router.pushUrl({ url: 'pages/NovelProgressPage', params: { conversationId: this.conversationId } }) })
          Text('本会话剧情').fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ top: 14, bottom: 2 })
          NavigationEntry({ title: '事件时间线', controlId: 'resourcesTimeline', disabled: this.loading || this.conversationId.length === 0,
            onOpen: () => router.pushUrl({ url: 'pages/NarrativeTimelinePage', params: { conversationId: this.conversationId } }) })
          NavigationEntry({ title: '场景与人物状态', controlId: 'resourcesScene', disabled: this.loading || this.conversationId.length === 0,
            onOpen: () => router.pushUrl({ url: 'pages/NarrativeScenePage', params: { conversationId: this.conversationId } }) })
          NavigationEntry({ title: '游玩档案', controlId: 'resourcesPlayManage', disabled: this.loading || this.conversationId.length === 0,
            onOpen: () => router.pushUrl({ url: 'pages/MemoryEditorialPage', params: { conversationId: this.conversationId } }) })
          NavigationEntry({ title: '手动修正', controlId: 'resourcesMaintenance', disabled: this.loading || this.conversationId.length === 0,
            onOpen: () => this.showMaintenance(true) })
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
          .id(this.maintenance ? 'resourcesManualTools' : 'resourcesOverview')
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  private manualEntries() {
    Text('共享背景').fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ bottom: 2 })
    NavigationEntry({ title: '背景对象目录', controlId: 'resourcesObjects', disabled: this.loading || this.storyId.length === 0,
      onOpen: () => router.pushUrl({ url: 'pages/StoryObjectsPage', params: { storyId: this.storyId, storyTitle: this.storyTitle } }) })
    Text('本会话剧情').fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ top: 14, bottom: 2 })
    NavigationEntry({ title: '手动参考事件', controlId: 'resourcesManualTimeline', disabled: this.loading || this.conversationId.length === 0,
      onOpen: () => router.pushUrl({ url: 'pages/NarrativeTimelinePage', params: { conversationId: this.conversationId, manual: true } }) })
    NavigationEntry({ title: '手动场景与知情', controlId: 'resourcesManualScene', disabled: this.loading || this.conversationId.length === 0,
      onOpen: () => router.pushUrl({ url: 'pages/NarrativeScenePage', params: { conversationId: this.conversationId, manual: true } }) })
  }

  private openArchive(): void {
    const source = this.sources[this.sourceIndex]
    if (source === undefined) { return }
    router.pushUrl({ url: 'pages/CanonKnowledgePage', params: { storyId: this.storyId, sourceId: source.id, name: this.storyTitle } })
  }

  private async load(): Promise<void> {
    try {
      this.store = new ConversationStore(getContext(this)); await this.store.init()
      const conversation = await this.store.getConversation(this.conversationId)
      if (conversation === undefined) { throw new Error('会话已不可用，请返回会话列表') }
      const progress = await this.store.getNovelProgress()
      const sources = await progress.listLibrarySources(conversation.storyId)
      const selected = await progress.get(this.conversationId)
      if (!this.active) { return }
      this.storyId = conversation.storyId
      this.sources = sources
      this.sourceNames = sources.map((source) => source.name)
      this.sourceIndex = Math.max(0, sources.findIndex((source: NovelSource) => source.id === selected?.sourceId))
    } catch (error) {
      if (this.active) { this.storyId = ''; this.conversationId = ''; this.status = error instanceof Error ? error.message : '资料读取失败，请重新进入' }
    } finally { if (this.active) { this.loading = false } }
  }
}
