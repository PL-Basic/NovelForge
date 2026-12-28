import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { ConversationStore } from '../service/ConversationStore'
import { Conversation } from '../model/Conversation'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { PageHeader } from '../component/PageHeader'
import { NavigationEntry } from '../component/NavigationEntry'
import { ConversationCharacterPicker } from '../component/ConversationCharacterPicker'

interface StoryConversationSetupParams {
  storyId?: string
  storyTitle?: string
}

/** 从故事卡进入新会话前的设置页。故事卡只决定知识库，会话设定独立保存。 */
@Entry
@Component
struct StoryConversationSetupPage {
  @State storyId: string = ''
  @State storyTitle: string = '故事'
  @State title: string = ''
  @State setup: string = ''
  @State opening: string = ''
  @State perspective: 'first' | 'second' | 'third' = 'third'
  @State perspectiveIndex: number = 2
  @State characters: GlobalCharacter[] = []
  private readonly perspectiveOptions: SelectOption[] = [{ value: '第一人称' }, { value: '第二人称' }, { value: '第三人称' }]
  @State creating: boolean = false
  @State status: string = ''
  @State step: number = 0
  @State selectedCharacterIds: number[] = []
  @State inheritedCharacterIds: number[] = []
  @State choosingCharacters: boolean = false
  @State loadingCharacters: boolean = false
  @State characterLoadError: string = ''
  private store: ConversationStore | undefined

  aboutToAppear(): void {
    const params = router.getParams() as StoryConversationSetupParams
    if (params !== undefined) {
      this.storyId = params.storyId ?? ''
      this.storyTitle = params.storyTitle ?? '故事'
    }
    this.title = `${this.storyTitle} · 新会话`
    this.loadCharacters()
  }
  onPageShow(): void { this.loadCharacters() }
  onBackPress(): boolean {
    if (this.choosingCharacters) { this.choosingCharacters = false; return true }
    if (this.step > 0) { this.step--; return true }
    return false
  }

  build() {
    Column() {
      if (this.choosingCharacters) {
        ConversationCharacterPicker({ characters: this.characters, selectedIds: $selectedCharacterIds, inheritedIds: this.inheritedCharacterIds,
          loading: this.loadingCharacters, loadError: this.characterLoadError,
          onDone: () => this.choosingCharacters = false, onReload: () => this.loadCharacters() })
      } else {
      PageHeader({ title: '新建故事会话', subtitle: this.storyTitle, back: true, onBack: () => { if (this.step > 0) { this.step-- } else { router.back() } } })
      Row({ space: 4 }) {
        this.stepItem(0, '1 起点')
        this.stepItem(1, '2 人物与视角')
        this.stepItem(2, '3 开场')
      }.width('100%').padding({ left: 20, right: 20, bottom: 8 })

      Scroll() {
        Column() {
          if (this.step === 0) {
          Text('会话名称').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).alignSelf(ItemAlign.Start)
          TextInput({ text: this.title, placeholder: '例如：雨夜初见' })
            .padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('storySetupTitle').height(46).margin({ top: 10 })
            .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
            .onChange((value: string) => this.title = value)

          Text('本次会话设定').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
            .alignSelf(ItemAlign.Start).margin({ top: 22 })
          TextArea({ text: this.setup, placeholder: '这一次，从哪里、什么时候开始？' })
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .id('storySetupContext').height(132).margin({ top: 10 }).backgroundColor(AppTheme.surface)
            .border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
            .onChange((value: string) => this.setup = value)

          NavigationEntry({ title: '故事资料', controlId: 'storySetupObjects',
            onOpen: () => router.pushUrl({ url: 'pages/StoryObjectsPage', params: { storyId: this.storyId, storyTitle: this.storyTitle } }) }).margin({ top: 20 })
          } else if (this.step === 1) {
          NavigationEntry({ title: '参与人物', detail: this.castSummary(), controlId: 'storySetupCharacters',
            onOpen: () => { this.choosingCharacters = true; this.loadCharacters() } })
          Text('叙述视角').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
            .alignSelf(ItemAlign.Start).margin({ top: 22, bottom: 8 })
          Select(this.perspectiveOptions).id('storySetupPerspective').selected(this.perspectiveIndex).value(this.perspectiveOptions[this.perspectiveIndex].value)
            .width('100%').height(44).backgroundColor(Color.Transparent)
            .border({ width: { bottom: 1 }, color: AppTheme.line }).borderRadius(0)
            .onSelect((index: number, _value: string) => {
              this.perspectiveIndex = index
              this.perspective = index === 0 ? 'first' : index === 1 ? 'second' : 'third'
            })

          } else {
          Text(`${this.title || '新会话'} · ${this.perspectiveOptions[this.perspectiveIndex].value}`)
            .id('storySetupSummary').fontSize(13).fontColor(AppTheme.accent).width('100%').lineHeight(21).margin({ top: 10 })
          NavigationEntry({ title: '参与人物', detail: this.castSummary(), controlId: 'storySetupReviewCharacters',
            onOpen: () => { this.choosingCharacters = true; this.loadCharacters() } }).margin({ top: 20 })
          Text('开场白 · 可选').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
            .alignSelf(ItemAlign.Start).margin({ top: 22 })
          TextArea({ text: this.opening, placeholder: '例如：旅馆的门缓缓打开，柜台后的老人抬头问：“你也在找那封信？”' })
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .id('storySetupOpening')
            .height(124).margin({ top: 10 }).backgroundColor(AppTheme.surface)
            .border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
            .onChange((value: string) => this.opening = value)

          }
        }.width('100%').padding(20)
      }.layoutWeight(1).width('100%').align(Alignment.Top)
      if (this.status.length > 0) { Text(this.status).id('storySetupStatus').fontSize(13).fontColor(AppTheme.danger).width('100%').padding({ left: 20, right: 20, bottom: 8 }) }
      Row({ space: 10 }) {
        if (this.step > 0) {
          Button('上一步', { type: ButtonType.Normal }).id('storySetupPrevious').height(44).width(90).fontSize(14).borderRadius(0)
            .backgroundColor(Color.Transparent).fontColor(AppTheme.muted).enabled(!this.creating).onClick(() => { this.step-- })
        }
        if (this.step < 2) {
          Button('下一步', { type: ButtonType.Normal }).id('storySetupNext').height(44).layoutWeight(1).fontSize(16).borderRadius(0)
            .backgroundColor(AppTheme.accentFill).fontColor(Color.White).onClick(() => { this.step++; this.status = '' })
        } else {
          Button(this.creating ? '正在创建…' : '开始故事', { type: ButtonType.Normal }).borderRadius(0).enabled(!this.creating)
            .id('storySetupStart').height(44).layoutWeight(1).fontSize(16).fontColor(Color.White)
            .backgroundColor(AppTheme.accentFill).onClick(async () => await this.createConversation())
        }
      }.width('100%').padding({ left: 20, right: 20, top: 10, bottom: 16 }).border({ width: { top: 1 }, color: AppTheme.line })
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  stepItem(index: number, label: string) {
    Text(label).id(`storySetupStep_${index}`).fontSize(13).fontColor(this.step === index ? AppTheme.accent : AppTheme.muted)
      .textAlign(TextAlign.Center).height(40).layoutWeight(1)
      .border({ width: { bottom: this.step === index ? 2 : 1 }, color: this.step === index ? AppTheme.accent : AppTheme.line })
  }

  private async createConversation(): Promise<void> {
    if (this.creating || this.storyId.length === 0) { return }
    this.creating = true
    try {
      const title = this.title.trim() || `${this.storyTitle} · 新会话`
      const conversation: Conversation = await (await this.getStore()).createConversation(title, this.storyId, this.setup.trim(), this.perspective, this.opening.trim(), 'god', 0, '', this.selectedCharacterIds)
      await router.replaceUrl({ url: 'pages/Index', params: { conversationId: conversation.id } })
    } catch (error) {
      this.status = `创建失败：${String(error)}`
    } finally {
      await this.store?.close(); this.store = undefined
      this.creating = false
    }
  }

  private async loadCharacters(): Promise<void> {
    if (this.loadingCharacters || !this.storyId) { return }
    this.loadingCharacters = true; this.characterLoadError = ''
    const indexStore = new StoryIndexStore(getContext(this))
    try {
      await indexStore.init()
      const characters = await indexStore.listGlobalCharacters()
      const inherited = await indexStore.listCharactersForStory(this.storyId)
      this.characters = characters
      this.inheritedCharacterIds = inherited.map((c: GlobalCharacter) => c.id)
      this.selectedCharacterIds = this.selectedCharacterIds.filter((id: number) => characters.some((c: GlobalCharacter) => c.id === id) && !this.inheritedCharacterIds.includes(id))
    } catch (error) { this.characterLoadError = `人物库读取失败：${String(error)}` }
    finally { await indexStore.close(); this.loadingCharacters = false }
  }

  private castSummary(): string {
    const names = this.characters.filter((c: GlobalCharacter) => this.selectedCharacterIds.includes(c.id)).map((c: GlobalCharacter) => c.name)
    const inherited = this.inheritedCharacterIds.length ? `背景已有 ${this.inheritedCharacterIds.length} 位` : ''
    const selected = names.length ? `本次加入 ${names.join('、')}` : '未选择'
    return inherited ? `${inherited} · ${selected}` : selected
  }


  private async getStore(): Promise<ConversationStore> {
    if (this.store === undefined) {
      this.store = new ConversationStore(getContext(this))
      await this.store.init()
    }
    return this.store
  }
}
