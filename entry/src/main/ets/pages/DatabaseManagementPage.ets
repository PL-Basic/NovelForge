import { Conversation } from '../model/Conversation'
import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { NavigationEntry } from '../component/NavigationEntry'
import { PageHeader } from '../component/PageHeader'
import { LibrarySource } from '../model/NovelProgress'
import { StoryDataRow, storyCatalogRows } from '../service/DatabaseCatalog'
import { ConversationStore } from '../service/ConversationStore'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'

interface DatabaseParams { storyId?: string }

@Entry
@Component
struct DatabaseManagementPage {
  @State storyId: string = ''
  @State rows: StoryDataRow[] = []
  @State direct: Conversation[] = []
  @State sources: LibrarySource[] = []
  @State query: string = ''
  @State loading: boolean = true
  @State busy: boolean = false
  @State status: string = ''
  private revision: number = 0

  aboutToAppear(): void {
    const params = router.getParams() as DatabaseParams
    this.storyId = params?.storyId ?? ''
  }
  onPageShow(): void { this.load() }
  onPageHide(): void { this.revision++ }

  build() {
    Column() {
      PageHeader({ title: this.storyId ? this.rows[0]?.title ?? '故事数据' : '数据库管理', back: true,
        onBack: () => router.back(), action: '刷新', disabled: this.busy, onAction: () => this.load() })
      if (this.status) { Text(this.status).width('100%').fontSize(14).fontColor(AppTheme.muted).padding(16) }
      if (this.loading) {
        LoadingProgress().width(32).height(32).color(AppTheme.accent)
      } else if (this.storyId) {
        if (this.rows.length) {
          Scroll() {
            Column() { this.detail(this.rows[0]) }.padding({ left: 20, right: 20, bottom: 32 }).width('100%').enabled(!this.busy)
          }.layoutWeight(1).width('100%')
        } else if (!this.status) { Text('故事已不存在').fontColor(AppTheme.muted) }
      } else {
        TextInput({ text: this.query, placeholder: '搜索故事或直聊' }).height(44).borderRadius(0)
          .backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).onChange((value: string) => this.query = value)
        List() {
          ListItem() { NavigationEntry({ title: '人物库', controlId: 'dataCharacters', onOpen: () => router.pushUrl({ url: 'pages/CharacterLibraryPage' }) }) }
          ListItem() { NavigationEntry({ title: '世界卡', controlId: 'dataWorlds', onOpen: () => router.pushUrl({ url: 'pages/WorldCardsPage' }) }) }
          ListItem() { this.caption(`故事 · ${this.filtered().length}`) }
          ForEach(this.filtered(), (row: StoryDataRow) => {
            ListItem() {
              NavigationEntry({ title: (row.archived ? '已归档 · ' : '') + row.title, controlId: `data-${row.id}`,
                detail: `${row.conversations} 个会话 · ${row.messages} 条消息 · ${row.objects} 项资料` + (row.novels ? ` · ${row.novels} 份原作` : ''),
                onOpen: () => router.pushUrl({ url: 'pages/DatabaseManagementPage', params: { storyId: row.id } }) })
            }
          }, (row: StoryDataRow) => `${row.id}-${row.title}-${row.archived}-${row.conversations}-${row.messages}-${row.objects}-${row.novels}`)
          ListItem() { this.caption(`直聊 · ${this.filteredDirect().length}`) }
          ForEach(this.filteredDirect(), (item: Conversation) => {
            ListItem() {
              NavigationEntry({ title: item.title, detail: `${item.messageCount} 条消息`, controlId: 'dataDirect-' + item.id,
                onOpen: () => router.pushUrl({ url: 'pages/HomePage', params: { directId: item.id } }) })
            }
          }, (item: Conversation) => item.id + ':' + item.title + ':' + item.messageCount)
        }.layoutWeight(1).width('100%').padding({ left: 20, right: 20, bottom: 24 })
      }
    }.height('100%').width('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  caption(label: string) {
    Text(label).fontSize(13).fontColor(AppTheme.muted).width('100%').padding({ top: 22, bottom: 8 })
  }

  @Builder
  detail(row: StoryDataRow) {
    this.caption('小说原作')
    if (!this.sources.length) { Text('暂无已完成的原作').fontSize(15).width('100%').fontColor(AppTheme.muted) }
    ForEach(this.sources, (source: LibrarySource) => {
      if (source.ready) {
        NavigationEntry({ title: '整理原作', detail: `${source.name} · ${source.length} 字`, controlId: `dataCanon-${source.id}`,
          onOpen: () => router.pushUrl({ url: 'pages/CanonKnowledgePage', params: { storyId: source.storyId, sourceId: source.id, name: source.name } }) })
      } else if (source.canRepair) {
        Text(`${source.name} · 索引不完整`).fontSize(14).fontColor(AppTheme.muted).width('100%')
      } else {
        Text(`${source.name} · 索引不完整，缺少原文副本，请重新导入`).fontSize(14).fontColor(AppTheme.danger).width('100%')
      }
    }, (source: LibrarySource) => `${source.id}-${source.ready}-${source.canRepair}-${source.length}`)
    if (this.sources.some((item: LibrarySource) => item.canRepair)) {
      NavigationEntry({ title: '补建缺失索引', controlId: 'dataRepair', onOpen: () => this.manage(false) })
    }
    if (row.hidden > 0) {
      NavigationEntry({ title: `恢复本书的导入记录（${row.hidden}）`, controlId: 'dataRestore', onOpen: () => this.manage(true) })
    }
    if (row.imports > row.hidden) {
      NavigationEntry({ title: '全部导入记录', controlId: 'dataHistory', onOpen: () => router.pushUrl({ url: 'pages/ImportRecordsPage' }) })
    }
    this.caption('会话与资料')
    ForEach(this.direct, (item: Conversation) => {
      NavigationEntry({ title: '直聊 · ' + item.title, detail: `${item.messageCount} 条消息`, controlId: 'dataDirect-' + item.id,
        onOpen: () => router.pushUrl({ url: 'pages/HomePage', params: { directId: item.id } }) })
    }, (item: Conversation) => item.id + ':' + item.title + ':' + item.messageCount)
    if (!this.direct.length || row.conversations > this.direct.length) {
      NavigationEntry({ title: '故事会话', detail: `${row.conversations - this.direct.length} 条故事线`, controlId: 'dataChats',
        onOpen: () => this.open('pages/ConversationListPage', row) })
    }
    NavigationEntry({ title: '故事资料', detail: `${row.objects} 项`, controlId: 'dataObjects', onOpen: () => this.open('pages/StoryObjectsPage', row) })
    NavigationEntry({ title: '旧版基础设定', controlId: 'dataLegacy', onOpen: () => this.open('pages/StoryDatabasePage', row) })
  }

  private open(url: string, row: StoryDataRow): void {
    router.pushUrl({ url: url, params: { storyId: row.id, storyTitle: row.title } })
  }
  private filtered(): StoryDataRow[] {
    const query = this.query.trim().toLowerCase()
    return this.rows.filter((row: StoryDataRow) => row.title.toLowerCase().includes(query))
  }
  private filteredDirect(): Conversation[] {
    const query = this.query.trim().toLowerCase()
    return this.direct.filter((chat: Conversation) => chat.title.toLowerCase().includes(query))
  }
  private async load(message: string = ''): Promise<void> {
    const version = ++this.revision
    this.loading = true; this.status = message
    const store = new ConversationStore(getContext(this))
    try {
      const rows = await store.listStoryData(this.storyId)
      const sources: LibrarySource[] = this.storyId ? await (await store.getNovelProgress()).listLibrarySources(this.storyId, true) : []
      const direct = await store.listConversations(this.storyId || undefined, 0, 'direct')
      if (version === this.revision) {
        this.rows = this.storyId ? rows : storyCatalogRows(rows, direct)
        this.sources = sources; this.direct = direct
      }
    } catch (error) {
      if (version === this.revision) { this.rows = []; this.sources = []; this.direct = []; this.status = `读取失败：${String(error)}` }
    } finally {
      if (version === this.revision) { this.loading = false }
      await store.close()
    }
  }
  private async manage(restore: boolean): Promise<void> {
    if (this.busy || !this.storyId) { return }
    this.busy = true
    this.status = restore ? '正在恢复记录…' : '正在补建原文索引…'
    try {
      const coordinator = NovelImportCoordinator.getInstance(getContext(this))
      if (restore) { await coordinator.restoreHistory(this.storyId) }
      else { await coordinator.ensureNovelEvidence(this.storyId) }
      await this.load(restore ? '导入记录已恢复' : '索引已检查')
    } catch (error) { this.status = `操作失败：${String(error)}` }
    finally { this.busy = false }
  }
}
