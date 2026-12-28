import { DirectHistoryButton, DirectHistoryDrawer } from '../component/DirectHistoryDrawer'
import { KeyboardAvoidMode, promptAction, router } from '@kit.ArkUI'
import { BottomNav } from '../component/BottomNav'
import { ConversationStore } from '../service/ConversationStore'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { loadAiConnectionConfig } from '../service/SavedAiConnection'
import { directDraft, saveDirectDraft } from '../model/DirectChatLaunch'
import { AppTheme } from '../component/AppTheme'
import { WorkspaceRow } from '../component/WorkspaceRow'
import { ConversationCharacterPicker } from '../component/ConversationCharacterPicker'
import { preferences } from '@kit.ArkData'
import { DirectChatTurn, DirectOperation, DirectThread, readDirectThread } from '../service/DirectChatTurn'
import { ChatMessage } from '../model/ChatMessage'
import { ChatMessageDataSource } from '../model/ChatMessageDataSource'
import { DirectMessage } from '../component/DirectMessage'

interface HomeRouteParams { storyMode?: boolean; directId?: string }

@Entry
@Component
struct HomePage {
  @State thread: DirectThread = new DirectThread()
  @State waiting: boolean = false
  private blankDraft: string = ''
  private turn: DirectChatTurn | undefined
  private messages: ChatMessageDataSource = new ChatMessageDataSource()
  private directScroller: Scroller = new Scroller()
  private disposed: boolean = false
  @State historyOpen: boolean = false
  @State historyBusy: boolean = false
  @State title: string = ''
  @State opening: string = ''
  @State perspective: 'first' | 'second' | 'third' = 'third'
  @State perspectiveIndex: number = 2
  @State characters: GlobalCharacter[] = []
  private perspectiveOptions: SelectOption[] = [{ value: '第一人称' }, { value: '第二人称' }, { value: '第三人称' }]
  @State storyMode: boolean = false
  @State addToLibrary: boolean = false
  @State creating: boolean = false
  @State status: string = ''
  @State draft: string = ''
  @State model: string = ''
  @State compact: boolean = false
  private editor: TextAreaController = new TextAreaController()
  private active: boolean = false
  @State selectedCharacterIds: number[] = []
  @State choosingCharacters: boolean = false
  @State loadingCharacters: boolean = false
  @State characterLoadError: string = ''

  aboutToAppear(): void {
    const params = router.getParams() as HomeRouteParams
    this.storyMode = params?.storyMode ?? false
    if (params?.directId) { this.openDirect(params.directId) }
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
  }

  onPageShow(): void {
    this.active = true
    this.refreshModel()
    if (this.storyMode) { this.loadCharacters() }
  }

  onPageHide(): void { this.active = false }
  aboutToDisappear(): void { this.disposed = true; this.turn?.stop() }

  private async refreshModel(): Promise<void> {
    try { this.model = (await loadAiConnectionConfig(getContext(this)))?.model ?? '' }
    catch (_) { this.model = ''; this.status = '连接读取失败，请检查设置' }
  }

  private manageAI(): void {
    router.pushUrl({ url: 'pages/SettingsPage', params: { section: 'chat' } })
  }

  @Builder
  modeButton(story: boolean, label: string) {
    Text(label).id(story ? 'newStoryMode' : 'newDirectMode')
      .height(48).constraintSize({ minWidth: 48 }).textAlign(TextAlign.Center)
      .fontSize(17).fontWeight(this.storyMode === story ? FontWeight.Bold : FontWeight.Regular)
      .fontColor(this.storyMode === story ? AppTheme.ink : AppTheme.muted)
      .border({ width: { bottom: 2 }, color: this.storyMode === story ? AppTheme.accent : Color.Transparent })
      .enabled(!this.creating).onClick(() => {
        if (story === this.storyMode) { return }
        this.storyMode = story; this.status = ''
        if (story) { this.loadCharacters() }
      })
  }

  private history(show: boolean): void {
    if (this.historyBusy) { return }
    this.getUIContext().getFocusController().clearFocus()
    this.getUIContext().animateTo({ duration: 190, curve: Curve.EaseOut }, () => { this.historyOpen = show })
  }

  private showThread(next: DirectThread, replying: boolean = false): void {
    this.thread = next
    this.messages.setMessages(next.messages)
    const last = next.messages.length - 1
    if (last < 0) { return }
    setTimeout(() => {
      if (this.disposed || this.storyMode || this.thread.id !== next.id) { return }
      try {
        const align = next.messages[last].role === 'assistant' && replying ? ScrollAlign.START : ScrollAlign.END
        this.directScroller.scrollToIndex(last, false, align)
      } catch (_) { /* The list may have been unmounted. */ }
    }, 50)
  }

  private async openDirect(id: string): Promise<void> {
    if (this.creating || this.historyBusy) { return }
    if (this.historyOpen) { this.history(false) }
    this.status = ''
    if (!id) {
      this.showThread(new DirectThread())
      this.draft = this.blankDraft
      return
    }
    this.creating = true
    const store = new ConversationStore(getContext(this))
    try {
      const next = await readDirectThread(store, id)
      if (this.disposed) { return }
      this.showThread(next)
      this.draft = directDraft(id)
    } catch (_) { this.status = '打开直聊失败，请重试' }
    finally { this.creating = false; await store.close() }
  }

  onBackPress(): boolean {
    if (this.historyOpen) { this.history(false); return true }
    if (this.choosingCharacters) { this.choosingCharacters = false; return true }
    return false
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      this.mainContent()
      if (this.historyOpen) {
        DirectHistoryDrawer({ busy: $historyBusy, currentId: this.thread.id, onClose: () => this.history(false),
          onNewChat: () => this.openDirect(''), onSelect: (id: string) => this.openDirect(id) })
      }
    }.width('100%').height('100%')
  }

  @Builder
  mainContent() {
    Column() {
      if (this.choosingCharacters) {
        ConversationCharacterPicker({ characters: this.characters, selectedIds: $selectedCharacterIds,
          loading: this.loadingCharacters, loadError: this.characterLoadError,
          onDone: () => this.choosingCharacters = false, onReload: () => this.loadCharacters() })
      } else {
        Row({ space: 10 }) {
          if (!this.storyMode) {
            DirectHistoryButton({ disabled: this.creating, onOpen: () => this.history(true) })
          }
          this.modeButton(false, '直聊')
          this.modeButton(true, '写故事')
          Blank()
          if (!this.storyMode && this.thread.id) {
            Button({ type: ButtonType.Normal }) {
              Image($rawfile('icons/plus.svg')).width(21).height(21).fillColor(AppTheme.accent)
            }.id('directNew').accessibilityText('新建对话').width(44).height(44).borderRadius(0).padding(0)
              .backgroundColor(Color.Transparent).enabled(!this.creating).onClick(() => this.openDirect(''))
          }
          Button('设置', { type: ButtonType.Normal }).id('pageAction').height(48).padding(0).width(48)
            .fontSize(15).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0)
            .enabled(!this.creating).onClick(() => router.pushUrl({ url: 'pages/SettingsPage' }))
        }.width('100%').padding({ left: this.storyMode ? 20 : 6, right: 16, top: 6 })
        if (this.storyMode) {
          Scroll() {
            Column({ space: 14 }) {
              Row({ space: 12 }) {
                Button('从世界卡开始', { type: ButtonType.Normal }).id('homeWorldCards')
                  .layoutWeight(1).height(44).fontSize(14).borderRadius(0).backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent)
                  .onClick(() => router.pushUrl({ url: 'pages/WorldCardsPage' }))
                Button('从故事库开始', { type: ButtonType.Normal }).id('homeStoryLibrary')
                  .layoutWeight(1).height(44).fontSize(14).borderRadius(0).backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent)
                  .onClick(() => router.pushUrl({ url: 'pages/StoryLibraryPage' }))
              }.width('100%')
              Text('新故事').fontSize(17).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').margin({ top: 6 })
              TextInput({ text: this.title, placeholder: '故事名称（可选）' }).id('newStoryTitle')
                .height(48).fontSize(16).backgroundColor(AppTheme.surface).borderRadius(0).padding({ left: 14, right: 14 })
                .border({ width: 1, color: AppTheme.line }).onChange((value: string) => this.title = value)
              WorkspaceRow({ title: '参与人物', detail: this.castSummary(), controlId: 'newStoryCharacters', compact: true,
                onOpen: () => { this.choosingCharacters = true; this.loadCharacters() } })
              TextArea({ text: this.opening, placeholder: '开场白（可选）' })
                .id('newStoryOpening').height(108).fontSize(15).lineHeight(24).backgroundColor(AppTheme.surface)
                .padding({ left: 14, right: 14, top: 12, bottom: 12 }).border({ width: 1, color: AppTheme.line }).borderRadius(0)
                .onChange((value: string) => this.opening = value)
              Row() {
                Text('叙述视角').fontSize(15).fontColor(AppTheme.ink).layoutWeight(1)
                Select(this.perspectiveOptions).id('newStoryOptions').selected(this.perspectiveIndex).value(this.perspectiveOptions[this.perspectiveIndex].value)
                  .height(44).borderRadius(0).backgroundColor(Color.Transparent).onSelect((index: number) => {
                    this.perspectiveIndex = index; this.perspective = index === 0 ? 'first' : index === 1 ? 'second' : 'third'
                  })
              }.width('100%')
              Row() {
                Text('同时加入故事库').fontSize(15).fontColor(AppTheme.ink).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.addToLibrary }).selectedColor(AppTheme.accent).onChange((value: boolean) => this.addToLibrary = value)
              }.width('100%').height(44)
              if (this.status) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).width('100%') }
              Button(this.creating ? '正在创建…' : '开始故事', { type: ButtonType.Normal }).id('startStoryChat')
                .width('100%').height(48).borderRadius(0).fontSize(17).backgroundColor(AppTheme.accentFill).fontColor(Color.White)
                .enabled(!this.creating).onClick(() => this.createStory())
            }.width('100%').padding(20)
          }.layoutWeight(1).width('100%').align(Alignment.Top)
        } else {
          this.directLanding()
        }
        BottomNav({ selected: 'home' }).enabled(!this.creating)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
      .enabled(!this.historyOpen)
      .onAreaChange((_old: Area, area: Area) => { this.compact = Number(area.height) < 460 })
  }

  @Builder
  directLanding() {
    Column() {
      if (this.thread.messages.length) {
        List({ scroller: this.directScroller, initialIndex: this.thread.messages.length - 1 }) {
          LazyForEach(this.messages, (item: ChatMessage) => {
            ListItem() {
              DirectMessage({ item: item, busy: this.creating,
                onSave: (message: ChatMessage, value: string) => this.editDirect(message, value),
                onRegenerate: (message: ChatMessage) => this.regenerate(message),
                onDelete: (message: ChatMessage, following: boolean) => this.changeDirect(message, following) })
            }
          }, (item: ChatMessage) => `${item.id}:${item.timestamp}`)
        }.width('100%').layoutWeight(1).cachedCount(6, false).id('directMessages')
      } else {
        Column({ space: 12 }) {
          if (!this.compact) {
            Image($r('app.media.novel_forge_mark')).width(82).height(72).objectFit(ImageFit.Contain).id('homeLogo')
            Text('NovelForge').fontSize(27).fontWeight(FontWeight.Bold).fontColor(AppTheme.ink)
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).clip(true)
      }
      if (this.waiting) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color(AppTheme.accent)
          Text('正在回复…').fontColor(AppTheme.muted).fontSize(14)
        }.width('100%').height(38).id('directWaiting')
      } else if (!this.creating && this.thread.messages.length > 0 && this.thread.messages[this.thread.messages.length - 1]?.role === 'user') {
        Button('继续生成', { type: ButtonType.Normal }).height(40).fontSize(14).fontColor(AppTheme.accent)
          .backgroundColor(Color.Transparent).borderRadius(0).id('directRetry').onClick(() => this.sendDirect('retry'))
      }
      if (this.status) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).width('100%').margin({ bottom: 8 }) }
      Column() {
        TextArea({ text: this.draft, placeholder: '发送消息', controller: this.editor }).id('directComposer')
          .width('100%').constraintSize({ minHeight: 52, maxHeight: this.compact ? 80 : 158 })
          .fontSize(16).lineHeight(24).fontColor(AppTheme.ink).placeholderColor(AppTheme.muted)
          .backgroundColor(Color.Transparent).borderRadius(0).barState(BarState.Auto)
          .padding({ left: 14, right: 14, top: 14, bottom: 10 }).enabled(!this.creating || this.waiting)
          .onChange((value: string) => {
            this.draft = value; this.status = ''
            if (this.thread.id) { saveDirectDraft(this.thread.id, value) } else { this.blankDraft = value }
          })
        Row({ space: 12 }) {
          Text(this.model ? this.model + '  ▾' : '添加 AI').id('homeModel')
            .fontSize(14).fontColor(AppTheme.accent).height(44).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).enabled(!this.creating)
            .onClick(() => this.manageAI())
          if (this.waiting) {
            Button({ type: ButtonType.Normal }) {
              Row().width(14).height(14).backgroundColor(Color.White)
            }.id('directStop').accessibilityText('停止生成').width(44).height(44).padding(0).borderRadius(0)
              .backgroundColor(AppTheme.accentFill).onClick(() => this.turn?.stop())
          } else {
            Button({ type: ButtonType.Normal }) {
              Image($rawfile('icons/arrow_up.svg')).width(22).height(22)
            }.id('directSend').accessibilityText('发送').width(44).height(44).padding(0).borderRadius(0)
              .backgroundColor(AppTheme.accentFill).opacity(this.draft.trim().length > 0 && !this.creating ? 1 : 0.4)
              .enabled(!this.creating && this.draft.trim().length > 0).onClick(() => this.sendDirect())
          }
        }.width('100%').padding({ left: 14, right: 8, bottom: 8 })
      }.width('100%').backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine })
    }.width('100%').constraintSize({ maxWidth: 700 }).padding({ left: 16, right: 16, bottom: 14 }).layoutWeight(1)
  }

  private async sendDirect(op: DirectOperation = 'send', original?: ChatMessage, revision: string = ''): Promise<void> {
    if (this.creating || this.historyOpen || this.storyMode) { return }
    const items = this.thread.messages
    const text = op === 'retry' ? items[items.length - 1]?.content : op === 'edit' ? revision : this.draft
    if (!text?.trim()) { return }
    this.creating = true; this.status = ''
    const turn = new DirectChatTurn()
    this.turn = turn
    const store = new ConversationStore(getContext(this))
    let shown = false
    const fresh = !this.thread.id
    try {
      if (original && items.some((m: ChatMessage) => m.id > original.id && m.role === 'user')) {
        if (!await this.confirmChange('从这里重新生成？', '这条消息之后的对话将被撤回。')) { return }
      }
      const connection = await loadAiConnectionConfig(getContext(this))
      if (!this.active) { return }
      if (!connection) { this.manageAI(); return }
      const prefs = await preferences.getPreferences(getContext(this), 'ChatUi')
      const budget = await prefs.get('reply_output_tokens', '16384') as string
      if (!this.active) { return }
      this.editor.stopEditing()
      this.status = await turn.run(store, this.thread, connection, budget, text, (next: DirectThread) => {
        if (this.disposed) { return }
        if (!shown && op === 'send') {
          this.draft = ''
          if (fresh) { this.blankDraft = '' }
          saveDirectDraft(next.id, '')
        }
        this.showThread(next, shown)
        this.waiting = !shown
        shown = true
      }, op, original)
    } catch (error) {
      if (turn.savedId && !shown && !this.disposed) {
        if (op === 'send') {
          this.draft = ''; saveDirectDraft(turn.savedId, '')
          if (fresh) { this.blankDraft = '' }
        }
        try { this.showThread(await readDirectThread(store, turn.savedId)) }
        catch (_) { this.status = '消息已保存，请从侧栏重新打开'; return }
      }
      this.status = turn.stopped ? '已停止' : (turn.savedId ? '消息已保存，回复未完成：' : '发送失败：') + String(error)
    } finally {
      this.waiting = false; this.creating = false; this.turn = undefined
      await store.close()
    }
  }

  private async confirmChange(title: string, message: string): Promise<boolean> {
    try {
      const choice = await promptAction.showDialog({ title: title, message: message,
        buttons: [{ text: '取消', color: AppTheme.muted }, { text: '确定', color: AppTheme.danger }] })
      return choice.index === 1
    } catch (_) { return false }
  }

  private regenerate(item: ChatMessage): void {
    const history = this.thread.messages
    for (let i = history.findIndex((m: ChatMessage) => m.id === item.id) - 1; i >= 0; i--) {
      if (history[i].role === 'user') { this.sendDirect('edit', history[i], history[i].content); return }
    }
    this.status = '找不到原消息'
  }

  private editDirect(item: ChatMessage, text: string): void {
    if (item.role === 'user') { this.sendDirect('edit', item, text) }
    else { this.changeDirect(item, false, text.trim()) }
  }

  private async changeDirect(item: ChatMessage, following: boolean, text?: string): Promise<void> {
    if (this.creating || !this.thread.id) { return }
    this.creating = true; this.status = ''
    const store = new ConversationStore(getContext(this))
    const id = this.thread.id
    try {
      if (text !== undefined) {
        await store.updateMessageContent(id, item.id, text, item.content)
      } else {
        if (!await this.confirmChange(following ? '回退到上一条消息？' : '删除消息？',
          following ? '这条消息和之后的内容将被删除。' : '仅删除这条消息。')) { return }
        if (following) { await store.deleteMessagesFrom(id, item.id) }
        else { await store.deleteMessage(id, item.id) }
      }
      this.showThread(await readDirectThread(store, id))
    } catch (error) { this.status = '更新失败：' + String(error) }
    finally { this.creating = false; await store.close() }
  }

  private async createStory(): Promise<void> {
    if (this.creating) { return }
    this.creating = true; this.status = ''
    try {
      const store = new ConversationStore(getContext(this))
      let conversationId = ''
      try {
        const conversation = await store.createConversation(this.title.trim() || '新故事', undefined, '', this.perspective,
          this.opening.trim(), 'god', 0, '', this.selectedCharacterIds, '', false, this.addToLibrary)
        conversationId = conversation.id
      } finally { await store.close() }
      await router.pushUrl({ url: 'pages/Index', params: { conversationId: conversationId } })
      this.title = ''; this.opening = ''; this.selectedCharacterIds = []; this.addToLibrary = false
      this.perspective = 'third'; this.perspectiveIndex = 2
    } catch (error) {
      this.status = '创建失败：' + String(error)
    } finally { this.creating = false }
  }

  private async loadCharacters(): Promise<void> {
    if (this.loadingCharacters) { return }
    this.loadingCharacters = true; this.characterLoadError = ''
    const indexStore = new StoryIndexStore(getContext(this))
    try {
      await indexStore.init()
      this.characters = await indexStore.listGlobalCharacters()
      this.selectedCharacterIds = this.selectedCharacterIds.filter((id: number) => this.characters.some((c: GlobalCharacter) => c.id === id))
    } catch (error) { this.characterLoadError = `人物库读取失败：${String(error)}` }
    finally { await indexStore.close(); this.loadingCharacters = false }
  }

  private castSummary(): string {
    const names = this.characters.filter((c: GlobalCharacter) => this.selectedCharacterIds.includes(c.id)).map((c: GlobalCharacter) => c.name)
    return names.length ? `已选 ${names.length} 位 · ${names.join('、')}` : '未选择'
  }

}
