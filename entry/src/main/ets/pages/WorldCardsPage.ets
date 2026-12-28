import { PasteCardForm } from '../component/PasteCardForm'
import { pastedCardJson } from '../model/PastedCardJson'
import { router } from '@kit.ArkUI'
import { deletionFailureMessage } from '../service/ResourceDeletion'
import { WorldCard, worldCardSetup, copyWorldCard, parseWorldCardJson } from '../model/WorldCard'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { ConversationStore } from '../service/ConversationStore'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { WorldCardImport } from '../service/WorldCardImport'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'

class WorldBookOption {
  storyId: string = ''
  sourceId: string = ''
  name: string = ''
}

@Entry
@Component
struct WorldCardsPage {
  @State cards: WorldCard[] = []
  @State draft: WorldCard = new WorldCard()
  @State characters: GlobalCharacter[] = []
  @State charactersLoaded: boolean = false
  @State editing: boolean = false
  @State busy: boolean = false
  @State searching: boolean = false
  @State loaded: boolean = false
  @State more: boolean = false
  @State query: string = ''
  @State pasting: boolean = false
  @State pastedText: string = ''
  @State pasteError: string = ''
  @State status: string = ''
  @State books: WorldBookOption[] = []
  private store: ConversationStore | undefined
  private original: string = ''
  private confirmingDelete: boolean = false

  aboutToAppear(): void { this.load() }
  aboutToDisappear(): void {
    this.store?.close().catch(() => { console.error('世界库关闭失败') }); this.store = undefined
  }
  private async getStore(): Promise<ConversationStore> {
    if (this.store === undefined) { this.store = new ConversationStore(getContext(this)); await this.store.init() }
    return this.store
  }
  private async load(append: boolean = false): Promise<void> {
    if (this.busy) { return }; this.busy = true; this.searching = true
    try {
      const store = await this.getStore()
      // Discard a page if the user has changed the search while it was loading.
      let query = this.query
      let extend = append
      while (true) {
        const cards = await store.listWorldCards(extend ? this.cards.length : 0, query)
        if (query === this.query) {
          this.cards = extend ? [...this.cards, ...cards] : cards
          this.more = cards.length === 30; this.loaded = true
          break
        }
        query = this.query; extend = false
      }
    } catch (_) { this.status = '世界卡读取失败，请返回重试' } finally { this.busy = false; this.searching = false }
  }
  private async edit(card?: WorldCard): Promise<void> {
    this.draft = card === undefined ? new WorldCard() : copyWorldCard(card)
    this.original = JSON.stringify(this.draft); this.editing = true; this.status = ''
    this.charactersLoaded = false
    const index = new StoryIndexStore(getContext(this))
    try { await index.init(); this.characters = await index.listGlobalCharacters(); this.charactersLoaded = true }
    catch (_) { this.characters = []; this.status = '人物库读取失败，可先保存世界，稍后再选人物' }
    finally { await index.close() }
    await this.loadBooks()
  }
  build() {
    Column() {
      PageHeader({ title: this.pasting ? '粘贴世界卡' : this.editing ? this.draft.id ? '编辑世界' : '新建世界' : '世界卡', back: true,
        onBack: () => this.leave(), action: this.editing || this.pasting ? '' : '新建世界', disabled: this.busy,
        onAction: () => { if (this.loaded) { this.edit() } else { this.load() } } })
      if (this.pasting) {
        PasteCardForm({ kind: '世界卡', text: $pastedText, error: this.pasteError, busy: this.busy,
          onChange: () => { this.pasteError = '' }, onPreview: () => { this.previewPastedCard() } })
      } else if (!this.editing) {
        Row({ space: 12 }) {
          Button('导入文件', { type: ButtonType.Normal }).id('worldImport').height(44).layoutWeight(1).fontSize(14).backgroundColor(AppTheme.accentSoft)
            .fontColor(AppTheme.accent).borderRadius(0).enabled(!this.busy).onClick(() => this.importCard())
          Button('粘贴 JSON', { type: ButtonType.Normal }).id('worldPasteJson').height(44).layoutWeight(1).fontSize(14).backgroundColor(AppTheme.accentSoft)
            .fontColor(AppTheme.accent).borderRadius(0).enabled(!this.busy).onClick(() => { this.pasting = true })
        }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
        TextInput({ text: this.query, placeholder: '搜索世界名称' })
          .border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('worldSearch').enabled(!this.busy || this.searching).height(44).width('calc(100% - 40vp)')
          .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => { this.query = value; this.load() })
        List() {
          if (!this.cards.length && this.loaded) {
            ListItem() {
              Text(this.query.trim() ? '没有找到匹配的世界卡' : '还没有世界卡').fontSize(16).lineHeight(28).fontColor(AppTheme.muted).padding({ top: 28, bottom: 28 })
            }
          }
          ForEach(this.cards, (card: WorldCard, index: number) => {
            ListItem() {
              Column({ space: 10 }) {
                Text(card.name).fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').maxLines(2)
                if (card.description || card.scenario) { Text(card.description || card.scenario).fontSize(14).lineHeight(22).fontColor(AppTheme.muted).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%') }
                if (card.novelSourceId) { Text(`全书背景 · ${card.novelName}`).fontSize(13).fontColor(AppTheme.accent).width('100%') }
                Row() {
                  Text(`${card.characterIds.length} 位关联人物`).fontSize(12).fontColor(AppTheme.muted).layoutWeight(1)
                  Button('编辑', { type: ButtonType.Normal }).id(`worldEdit_${index}`).height(44).backgroundColor(Color.Transparent)
                    .fontColor(AppTheme.muted).borderRadius(0).enabled(!this.busy).onClick(() => this.edit(card))
                  Button('进入世界', { type: ButtonType.Normal }).id(`worldStart_${index}`).height(44).backgroundColor(Color.Transparent)
                    .fontColor(AppTheme.accent).borderRadius(0).enabled(!this.busy).onClick(() => this.start(card))
                }.width('100%')
              }.width('100%').padding({ top: 22, bottom: 16 }).border({ width: { bottom: 1 }, color: AppTheme.line })
            }
          }, (card: WorldCard) => `${card.id}:${card.updatedAt}`)
          if (this.more) {
            ListItem() {
              Button('加载更多世界', { type: ButtonType.Normal }).id('worldLoadMore').height(48).backgroundColor(Color.Transparent)
                .fontColor(AppTheme.accent).borderRadius(0).enabled(!this.busy).onClick(() => this.load(true))
            }
          }
        }.width('100%').layoutWeight(1).padding({ left: 20, right: 20 })
      } else {
        Scroll() {
          Column({ space: 12 }) {
            this.label('世界名称')
            TextInput({ text: this.draft.name, placeholder: '例如：雾港来信' })
              .border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('worldName').height(48).maxLength(120)
              .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => this.change('name', value))
            this.label('小说世界书 · 可选')
            Text(this.draft.novelSourceId ? `已关联：${this.draft.novelName || '小说原文'}` : '未关联小说').id('worldBookSelection')
              .fontSize(14).fontColor(AppTheme.ink).width('100%')
            Select([{ value: '不使用小说世界书' }, ...this.books.map((book: WorldBookOption): SelectOption => { return { value: book.name } })])
              .id('worldBookSource').value(this.draft.novelName || '选择已导入的小说').height(48).width('100%')
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
              .onSelect((index: number) => this.selectBook(index - 1))
            Row() {
              Button('导入整本 TXT', { type: ButtonType.Normal }).id('worldBookImport').height(44).backgroundColor(Color.Transparent)
                .borderRadius(0).fontColor(AppTheme.accent).onClick(() => this.importBook())
              Button('刷新书库', { type: ButtonType.Normal }).id('worldBookRefresh').height(44).backgroundColor(Color.Transparent)
                .borderRadius(0).fontColor(AppTheme.accent).onClick(() => this.loadBooks())
            }.width('100%')
            this.label('世界背景')
            TextArea({ text: this.draft.description, placeholder: '时代、地点、势力，以及这个世界发生了什么' })
              .border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('worldDescription').height(160).maxLength(24000)
              .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => this.change('description', value))
            this.label('世界规则与叙事要求 · 可选')
            TextArea({ text: this.draft.rules, placeholder: '例如：魔法需要付出代价；用第二人称与我互动' })
              .border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('worldRules').height(110).maxLength(12000)
              .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => this.change('rules', value))
            this.label('起始场景 · 可选')
            TextArea({ text: this.draft.scenario, placeholder: '故事从哪里开始，你和其他人物正在做什么' })
              .border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('worldScenario').height(110).maxLength(12000)
              .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => this.change('scenario', value))
            this.label('开场白 · 可选')
            TextArea({ text: this.draft.opening, placeholder: '进入世界后显示的第一段故事' })
              .border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('worldOpening').height(130).maxLength(12000)
              .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => this.change('opening', value))
            this.label('关联人物')
            if (this.charactersLoaded && this.draft.characterIds.some((id: number) => !this.characters.some((character: GlobalCharacter) => character.id === id))) {
              Button('移除已删除人物的关联', { type: ButtonType.Normal }).id('worldRemoveMissingCharacters').height(44)
                .backgroundColor(Color.Transparent).borderRadius(0).fontColor(AppTheme.accent).onClick(() => {
                  const next = copyWorldCard(this.draft)
                  next.characterIds = next.characterIds.filter((id: number) => this.characters.some((character: GlobalCharacter) => character.id === id))
                  this.draft = next
                })
            }
            if (!this.characters.length) { Text('人物库为空').fontSize(13).fontColor(AppTheme.muted).width('100%') }
            ForEach(this.characters, (character: GlobalCharacter, index: number) => {
              Text(`${this.draft.characterIds.indexOf(character.id) >= 0 ? '✓ ' : '＋ '}${character.name}`).id(`worldCharacter_${index}`).fontSize(15)
                .fontColor(AppTheme.accent).width('100%').padding({ top: 12, bottom: 12 }).onClick(() => this.toggleCharacter(character.id))
            }, (character: GlobalCharacter) => `${character.id}`)
            if (this.draft.id) {
              Button('删除世界卡', { type: ButtonType.Normal }).id('worldDelete').height(48).backgroundColor(Color.Transparent).borderRadius(0)
                .fontColor(AppTheme.danger).onClick(() => this.confirmDelete())
            }
          }.width('100%').padding(20).enabled(!this.busy)
        }.width('100%').layoutWeight(1)
        Row() {
          Button('保存世界', { type: ButtonType.Normal }).id('worldSave').height(52).layoutWeight(1).backgroundColor(Color.Transparent)
            .borderRadius(0).fontColor(AppTheme.accent).enabled(!this.busy).onClick(() => this.save(false))
          Button('保存并进入', { type: ButtonType.Normal }).id('worldSaveStart').height(48).layoutWeight(1).backgroundColor(AppTheme.accentFill)
            .borderRadius(0).fontColor(Color.White).enabled(!this.busy).onClick(() => this.save(true))
        }.width('100%').border({ width: { top: 1 }, color: AppTheme.line })
      }
      if (this.status) { Text(this.status).id('worldStatus').fontSize(13).fontColor(AppTheme.muted).width('100%').padding(12) }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  label(text: string) { Text(text).fontSize(14).fontColor(AppTheme.ink).width('100%').margin({ top: 8 }) }
  private change(field: string, value: string): void {
    const next = copyWorldCard(this.draft)
    if (field === 'name') { next.name = value } else if (field === 'description') { next.description = value }
    else if (field === 'rules') { next.rules = value } else if (field === 'scenario') { next.scenario = value }
    else if (field === 'opening') { next.opening = value }
    this.draft = next
  }
  private toggleCharacter(id: number): void {
    const selected = this.draft.characterIds.indexOf(id) >= 0
    if (!selected && this.draft.characterIds.length >= 24) { this.status = '最多关联 24 位人物'; return }
    const next = copyWorldCard(this.draft)
    next.characterIds = selected ? next.characterIds.filter((item: number) => item !== id) : [...next.characterIds, id]
    this.draft = next
  }
  private async previewPastedCard(): Promise<void> {
    if (this.busy) { return }
    try {
      const card = parseWorldCardJson(pastedCardJson(this.pastedText))
      this.busy = true
      this.pasting = false
      this.pastedText = ''
      this.pasteError = ''
      await this.edit(card)
    } catch (error) {
      this.pasteError = error instanceof SyntaxError ? 'JSON 格式有误，请检查引号、逗号和大括号。' : String(error)
    } finally { this.busy = false }
  }
  private async importCard(): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { const card = await WorldCardImport.select(getContext(this)); if (card !== undefined) { await this.edit(card); this.status = '检查资料后保存；人物请从本机人物库选择。' } }
    catch (error) { this.status = `导入未完成：${String(error)}` } finally { this.busy = false }
  }
  private async save(enter: boolean): Promise<void> {
    if (this.busy) { return }; this.busy = true
    let saved = false
    try {
      const card = await (await this.getStore()).saveWorldCard(this.draft)
      this.draft = card; this.original = JSON.stringify(card); saved = true
      this.query = ''; this.status = '世界已保存'
      if (enter) { await this.openConversation(card) }
      this.editing = false
    } catch (error) {
      this.status = (saved ? '世界已保存，进入失败：' : '保存未完成：') + String(error)
    } finally { this.busy = false }
    if (saved) { await this.load() }
  }
  private async start(card: WorldCard): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { await this.openConversation(card) } catch (error) { this.status = `进入失败：${String(error)}。可编辑世界重新选择人物。` } finally { this.busy = false }
  }
  private async openConversation(card: WorldCard): Promise<void> {
    const conversation = await (await this.getStore()).createWorldConversation(card)
    await router.pushUrl({ url: 'pages/Index', params: { conversationId: conversation.id } })
  }
  private async loadBooks(): Promise<void> {
    try {
      const coordinator = NovelImportCoordinator.getInstance(getContext(this))
      const tasks = await coordinator.listTasks()
      const progress = await (await this.getStore()).getNovelProgress()
      const books: WorldBookOption[] = []
      for (const source of await progress.listLibrarySources()) {
        const book = new WorldBookOption(); book.storyId = source.storyId; book.sourceId = source.id; book.name = source.name
        books.push(book)
      }
      this.books = books
      const pending = tasks.filter((task) => task.status === 'queued' || task.status === 'processing' || task.status === 'paused')
      if (pending.length) { this.status = '小说索引建立中，完成后请刷新书库' }
    } catch (error) { this.status = `书库读取失败：${String(error)}` }
  }
  private selectBook(index: number): void {
    const next = copyWorldCard(this.draft); const book = this.books[index]
    next.novelStoryId = book?.storyId ?? ''; next.novelSourceId = book?.sourceId ?? ''; next.novelName = book?.name ?? ''
    this.draft = next
  }
  private async importBook(): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try {
      const task = await NovelImportCoordinator.getInstance(getContext(this)).importText()
      if (task !== undefined) { this.status = '整本小说已加入导入队列。完成后点“刷新书库”，再选择它作为世界书。' }
    } catch (error) { this.status = `导入未完成：${String(error)}` } finally { this.busy = false }
  }
  private confirmDelete(): void {
    if (this.busy || this.confirmingDelete) { return }
    this.confirmingDelete = true
    const id = this.draft.id
    AlertDialog.show({ title: '删除世界卡？', message: '已有会话和聊天记录会保留。', cancel: () => { this.confirmingDelete = false },
      primaryButton: { value: '取消', action: () => { this.confirmingDelete = false } },
      secondaryButton: { value: '删除', action: () => { this.confirmingDelete = false; this.remove(id) } } })
  }
  private async remove(id: string): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try { await (await this.getStore()).deleteWorldCard(id); this.editing = false; this.status = '世界卡已删除' }
    catch (error) { this.status = deletionFailureMessage(error) } finally { this.busy = false }
    await this.load()
  }
  private leave(): void {
    if (this.busy) { return }
    if (this.pasting) { this.pasting = false; this.pasteError = ''; return }
    if (!this.editing) { router.back(); return }
    if (this.original !== JSON.stringify(this.draft)) {
      AlertDialog.show({ title: '放弃未保存的修改？', message: '已保存的世界不会改变。', primaryButton: { value: '继续编辑', action: () => {} },
        secondaryButton: { value: '放弃修改', action: () => { this.editing = false; this.status = '' } } })
    } else { this.editing = false; this.status = '' }
  }
  onBackPress(): boolean { this.leave(); return true }
}
