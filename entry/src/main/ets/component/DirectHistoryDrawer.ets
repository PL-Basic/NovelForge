import { promptAction } from '@kit.ArkUI'
import { Conversation } from '../model/Conversation'
import { directHistoryGroup, saveDirectDraft } from '../model/DirectChatLaunch'
import { ConversationStore } from '../service/ConversationStore'
import { AppTheme } from './AppTheme'

@Component
export struct DirectHistoryButton {
  @Prop disabled: boolean = false
  onOpen: () => void = () => {}

  build() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 6 }) {
        Row().height(2).width(21).backgroundColor(AppTheme.ink)
        Row().height(2).width(14).backgroundColor(AppTheme.ink)
      }.alignItems(HorizontalAlign.Start)
    }.height(44).width(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .id('directHistoryOpen').accessibilityText('打开直聊历史').enabled(!this.disabled)
      .opacity(this.disabled ? 0.4 : 1).onClick(() => this.onOpen())
  }
}

class DirectHistorySource implements IDataSource {
  private items: Conversation[] = []
  private listeners: DataChangeListener[] = []

  totalCount(): number { return this.items.length }
  getData(index: number): Conversation { return this.items[index] }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.push(listener) }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener) => item !== listener)
  }
  update(items: Conversation[]): void {
    this.items = items
    for (const listener of this.listeners) { listener.onDataReloaded() }
  }
}

@Component
export struct DirectHistoryDrawer {
  @Prop currentId: string = ''
  @Link busy: boolean
  onClose: () => void = () => {}
  onSelect: (id: string) => void = () => {}
  onNewChat: () => void = () => {}
  onRenamed: (title: string) => void = () => {}
  @State empty: boolean = true
  private rows: DirectHistorySource = new DirectHistorySource()
  @State query: string = ''
  @State loading: boolean = true
  @State errorText: string = ''
  @State editId: string = ''
  @State editTitle: string = ''
  private all: Conversation[] = []
  private now: number = Date.now()
  private store: ConversationStore | undefined
  private closed: boolean = false
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.store = new ConversationStore(getContext(this))
    this.load()
  }
  aboutToDisappear(): void {
    this.closed = true
    this.store?.close()
  }

  build() {
    Row() {
      Column() {
        Row({ space: 10 }) {
          Image($r('app.media.novel_forge_mark')).width(32).height(30).objectFit(ImageFit.Contain)
          Text('NovelForge').fontSize(20).fontWeight(FontWeight.Bold).fontColor(AppTheme.ink).layoutWeight(1)
          Button('×', { type: ButtonType.Normal }).width(44).height(44).fontSize(24).padding(0).borderRadius(0)
            .fontColor(AppTheme.muted).backgroundColor(Color.Transparent).accessibilityText('关闭侧栏')
            .id('directHistoryClose').onClick(() => this.onClose())
        }.width('100%').padding({ left: 18, right: 6, top: 8, bottom: 10 })
        TextInput({ text: this.query, placeholder: '搜索直聊' }).id('directHistorySearch').height(44)
          .fontSize(15).fontColor(AppTheme.ink).placeholderColor(AppTheme.muted).backgroundColor(AppTheme.surfaceMuted)
          .width('calc(100% - 32vp)').borderRadius(0).padding({ left: 12, right: 12 })
          .onChange((value: string) => { this.query = value; this.filter(); this.scroller.scrollEdge(Edge.Top) })
        Row({ space: 12 }) {
          Image($rawfile('icons/plus.svg')).width(20).height(20).fillColor(AppTheme.accent)
          Text('新建对话').fontSize(16).fontColor(AppTheme.accent).fontWeight(FontWeight.Medium)
        }.width('100%').height(54).padding({ left: 20 }).id('directHistoryNew').onClick(() => this.onNewChat())
        if (this.editId) {
          Row({ space: 6 }) {
            TextInput({ text: this.editTitle, placeholder: '对话名称' }).layoutWeight(1).height(44).borderRadius(0)
              .backgroundColor(AppTheme.surfaceMuted).fontColor(AppTheme.ink).fontSize(15).id('directRenameInput')
              .onChange((value: string) => this.editTitle = value).onSubmit(() => this.rename())
            Button('保存', { type: ButtonType.Normal }).height(44).padding(4).borderRadius(0).fontSize(14)
              .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(this.editTitle.trim().length > 0)
              .id('directRenameSave').onClick(() => this.rename())
            Button('取消', { type: ButtonType.Normal }).height(44).padding(4).borderRadius(0).fontSize(14)
              .backgroundColor(Color.Transparent).fontColor(AppTheme.muted).onClick(() => this.editId = '')
          }.width('100%').padding({ left: 16, right: 12, bottom: 8 })
        }
        if (this.errorText) { Text(this.errorText).fontSize(14).fontColor(AppTheme.danger).padding(12) }
        if (this.loading) {
          LoadingProgress().width(28).height(28).color(AppTheme.accent)
        } else if (this.empty && !this.errorText) {
          Text(this.query.trim() ? '没有匹配的直聊' : '暂无直聊').fontSize(14).fontColor(AppTheme.muted).padding(24)
        }
        List({ scroller: this.scroller }) {
          LazyForEach(this.rows, (item: Conversation, index: number) => {
            ListItem() {
              Column() {
                if (index === 0 || this.group(index) !== this.group(index - 1)) {
                  Text(this.group(index)).fontSize(12).fontColor(AppTheme.muted).width('100%')
                    .padding({ left: 12, top: 14, bottom: 6 })
                }
                Row() {
                  Text(item.title || '新对话').layoutWeight(1).height(48).fontSize(15).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 12 })
                    .fontColor(item.id === this.currentId ? AppTheme.accent : AppTheme.ink)
                    .fontWeight(item.id === this.currentId ? FontWeight.Medium : FontWeight.Regular)
                    .id(`directOpen_${item.id}`).onClick(() => { if (item.id === this.currentId) { this.onClose() } else { this.onSelect(item.id) } })
                  Button('···', { type: ButtonType.Normal }).width(44).height(44).padding(0).borderRadius(0)
                    .fontSize(18).fontColor(AppTheme.muted).backgroundColor(Color.Transparent)
                    .id(`directMore_${item.id}`).accessibilityText(`管理对话：${item.title}`).onClick(() => this.actions(item))
                }.width('100%').backgroundColor(item.id === this.currentId ? AppTheme.accentSoft : Color.Transparent)
              }.width('100%')
            }
          }, (item: Conversation, index: number) => {
            // 日期标题取决于筛选后的上一条记录。
            const previous: number = index === 0 ? 0 : this.rows.getData(index - 1).updatedAt
            return `${item.id}:${index}:${item.updatedAt}:${previous}:${item.title}`
          })
        }.width('100%').padding({ left: 8, right: 8, bottom: 16 }).layoutWeight(1)
      }.width('83%').constraintSize({ maxWidth: 360 }).height('100%').backgroundColor(AppTheme.surface)
        .id('directHistoryDrawer').enabled(!this.busy)
        .parallelGesture(PanGesture({ direction: PanDirection.Left, distance: 20 }).onActionEnd((event: GestureEvent) => {
          if (!this.busy && event.offsetX < -60) { this.onClose() }
        }))
        .transition(TransitionEffect.move(TransitionEdge.START))
      Row().layoutWeight(1).height('100%').id('directHistoryMask')
        .accessibilityText('关闭直聊历史').onClick(() => { if (!this.busy) { this.onClose() } })
    }.width('100%').height('100%').backgroundColor('#55000000').transition(TransitionEffect.OPACITY)
  }

  private group(index: number): string { return directHistoryGroup(this.rows.getData(index)?.updatedAt ?? this.now, this.now) }
  private filter(): void {
    const key = this.query.trim().toLowerCase()
    const matches: Conversation[] = this.all.filter((item: Conversation) => item.title.toLowerCase().includes(key))
    this.empty = matches.length === 0
    this.rows.update(matches)
  }
  private async load(): Promise<void> {
    try {
      const list = await this.store!.listConversations(undefined, 0, 'direct')
      if (this.closed) { return }
      this.all = list; this.filter()
    } catch (_) { if (!this.closed) { this.errorText = '直聊历史读取失败，请重新打开' } }
    finally { if (!this.closed) { this.loading = false } }
  }
  private async actions(item: Conversation): Promise<void> {
    if (this.busy) { return }
    this.errorText = ''
    let selected = -1
    try {
      const result = await promptAction.showActionMenu({ title: item.title, buttons: [
        { text: '重命名', color: AppTheme.accent }, { text: '删除对话', color: AppTheme.danger }
      ] })
      selected = result.index
    } catch (_) { return }
    if (this.closed || this.busy) { return }
    if (selected === 0) { this.editTitle = item.title; this.editId = item.id; return }
    if (selected !== 1) { return }
    try {
      const choice = await promptAction.showDialog({ title: '删除直聊？', message: `「${item.title}」及其消息将永久删除。`,
        buttons: [{ text: '取消', color: AppTheme.muted }, { text: '删除', color: AppTheme.danger }] })
      if (choice.index !== 1 || this.closed || this.busy) { return }
    } catch (_) { return }
    this.busy = true
    try {
      await this.store!.deleteConversationData(item.id)
      saveDirectDraft(item.id, '')
      if (this.editId === item.id) { this.editId = '' }
      this.all = this.all.filter((row: Conversation) => row.id !== item.id); this.filter()
      if (item.id === this.currentId) { this.busy = false; this.onNewChat() }
    } catch (_) { this.errorText = '删除失败，请重试' }
    finally { this.busy = false }
  }
  private async rename(): Promise<void> {
    const id = this.editId; const title = this.editTitle.trim()
    if (this.busy || !id || !title) { return }
    this.busy = true; this.errorText = ''
    try {
      await this.store!.renameConversation(id, title)
      if (id === this.currentId) { this.onRenamed(title) }
      this.editId = ''; await this.load()
    } catch (_) { this.errorText = '改名失败，请重试' }
    finally { this.busy = false }
  }
}
