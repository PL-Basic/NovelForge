import { PasteCardForm } from '../component/PasteCardForm'
import { pastedCardJson } from '../model/PastedCardJson'
import { router, promptAction } from '@kit.ArkUI'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { CharacterCardImport, parseCharacterCardJson } from '../service/CharacterCardImport'
import { imageDisplaySource } from '../service/ImageDisplay'
import { BottomNav } from '../component/BottomNav'
import { PageHeader } from '../component/PageHeader'
import { LibraryEmptyState } from '../component/LibraryEmptyState'
import { AppTheme } from '../component/AppTheme'
import { ConversationStore } from '../service/ConversationStore'
import { ConversationCastCard } from '../service/ConversationCastStore'
import { deletionFailureMessage } from '../service/ResourceDeletion'

interface CharacterLibraryParams { storyId?: string; storyTitle?: string; conversationId?: string }

/** 与故事库一致的卡片网格；编辑表单在独立页面中打开。 */
@Entry
@Component
struct CharacterLibraryPage {
  @State characters: GlobalCharacter[] = []
  @State query: string = ''
  @State linkedIds: number[] = []
  @State storyId: string = ''
  @State storyTitle: string = ''
  @State loading: boolean = true
  @State importing: boolean = false
  @State pasting: boolean = false
  @State pastedText: string = ''
  @State pasteError: string = ''
  @State status: string = ''
  @State conversationId: string = ''
  @State inheritedIds: number[] = []
  @State linking: boolean = false
  @State deleting: boolean = false
  private store: StoryIndexStore | undefined
  private conversations: ConversationStore | undefined

  aboutToAppear(): void {
    const params = router.getParams() as CharacterLibraryParams
    if (params !== undefined) { this.conversationId = params.conversationId ?? ''; this.storyId = this.conversationId ? '' : params.storyId ?? ''; this.storyTitle = params.storyTitle ?? '' }
    this.load()
  }
  onPageShow(): void { if (!this.loading) { this.load() } }

  build() {
    Column() {
      if (this.pasting) {
        PageHeader({ title: '粘贴人物卡', back: true, onBack: () => this.closePaste() })
        PasteCardForm({ kind: '人物卡', text: $pastedText, error: this.pasteError, busy: this.importing,
          onChange: () => { this.pasteError = '' }, onPreview: () => { this.previewPastedCard() } })
      } else {
        PageHeader({ title: this.conversationId ? '选择人物卡' : '人物库', subtitle: this.conversationId ? '当前会话' : this.storyId.length > 0 ? `选择加入：${this.storyTitle}` : '',
          back: this.storyId.length > 0 || this.conversationId.length > 0, onBack: () => { router.back() }, action: '新建人物', onAction: () => this.openEditor() })
        Row({ space: 12 }) {
          Button(this.importing ? '导入中…' : '导入文件', { type: ButtonType.Normal }).id('importCharacter')
            .height(44).layoutWeight(1).fontSize(14).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft)
            .enabled(!this.importing).onClick(() => this.importCard())
          Button('粘贴 JSON', { type: ButtonType.Normal }).id('characterPasteJson').height(44).layoutWeight(1).fontSize(14).borderRadius(0)
            .fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft).enabled(!this.importing).onClick(() => { this.pasting = true })
        }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
        TextInput({ text: this.query, placeholder: '搜索姓名或别名' }).id('characterSearch').height(44).fontSize(14)
          .width('calc(100% - 40vp)').borderRadius(0).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line })
          .padding({ left: 12, right: 12 }).margin({ bottom: 10 }).onChange((value: string) => this.query = value)
        if (this.loading) {
          Column({ space: 12 }) {
            LoadingProgress().width(28).height(28).color(AppTheme.accent)
            Text('正在读取人物库…').fontSize(13).fontColor(AppTheme.muted)
          }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column() {
              if (this.visibleCards().length === 0) {
                LibraryEmptyState({ title: this.query.trim() ? '没有匹配的人物' : '人物库为空', description: this.query.trim() ? '换个名字试试' : '新建人物或导入 JSON、PNG 人物卡', icon: 'icons/edit.svg' })
              } else {
                Grid() {
                  ForEach(this.visibleCards(), (item: GlobalCharacter) => {
                    GridItem() {
                      Column() {
                        Stack() {
                          if (item.avatarUri.length > 0) {
                            Image(imageDisplaySource(item.avatarUri)).id(`characterCoverImage_${item.id}`).width('100%').height(156).objectFit(ImageFit.Cover).borderRadius(0)
                          } else {
                            Column() {
                              Text(item.name.substring(0, 1)).fontSize(36).fontColor(Color.White).fontWeight(FontWeight.Bold)
                            }.width('100%').height(156).justifyContent(FlexAlign.Center).backgroundColor(this.coverColor(item.id)).borderRadius(0)
                          }
                          if (this.isLinked(item.id)) {
                            Text('已关联')
                            .fontSize(11).fontColor(Color.White).backgroundColor('#CC263142')
                            .padding({ left: 8, right: 8, top: 4, bottom: 4 }).borderRadius(0).position({ x: 8, y: 8 })
                          }
                        }.width('100%').height(156).borderRadius(0).clip(true).id(`characterCard_${item.id}`).onClick(() => this.openEditor(item.id))
                        Text(item.name).fontSize(16).fontColor(AppTheme.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                          .margin({ top: 10 }).width('100%').onClick(() => this.openEditor(item.id))
                        Text(item.personality || item.description || '暂无简介').fontSize(12).fontColor(AppTheme.muted)
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').margin({ top: 5 })
                        Row({ space: 4 }) {
                          Button('编辑', { type: ButtonType.Normal }).borderRadius(0).height(44).layoutWeight(1).padding({ left: 2, right: 2 })
                            .fontSize(12).fontColor(AppTheme.muted).backgroundColor(Color.Transparent).onClick(() => this.openEditor(item.id))
                          Button('删除', { type: ButtonType.Normal }).borderRadius(0).height(44).layoutWeight(1).padding({ left: 2, right: 2 })
                            .id(`characterDelete_${item.id}`)
                            .fontSize(12).fontColor(AppTheme.danger).backgroundColor(Color.Transparent).enabled(!this.deleting && !this.linking).onClick(async () => await this.remove(item))
                        }.width('100%').margin({ top: 10 })
                        if (this.storyId.length > 0 || this.conversationId.length > 0) {
                          Button(this.inheritedIds.indexOf(item.id) >= 0 ? '来自关联故事' : this.conversationId ? (this.isLinked(item.id) ? '移出会话' : '加入会话') : this.isLinked(item.id) ? '移出此世界' : '加入此世界', { type: ButtonType.Normal }).borderRadius(0)
                            .id(`characterLink_${item.id}`).enabled(!this.linking && this.inheritedIds.indexOf(item.id) < 0)
                            .width('100%').height(44).fontSize(13).margin({ top: 8 }).padding({ left: 2, right: 2 })
                            .fontColor(this.isLinked(item.id) ? AppTheme.muted : AppTheme.accent)
                            .backgroundColor(Color.Transparent)
                            .onClick(async () => await this.toggleLink(item))
                        }
                      }.width('100%').padding({ top: 4, bottom: 14 }).backgroundColor(Color.Transparent).borderRadius(0)
                        .border({ width: { bottom: 1 }, color: AppTheme.line })
                    }
                  }, (item: GlobalCharacter) => `${item.id}:${item.updatedAt}:${item.avatarUri}:${this.isLinked(item.id)}:${this.inheritedIds.includes(item.id)}`)
                }.columnsTemplate('1fr 1fr').columnsGap(12).rowsGap(12).width('100%')
                  .height(Math.ceil(this.visibleCards().length / 2) * (this.storyId.length > 0 || this.conversationId.length > 0 ? 354 : 302))
              }
              if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ top: 8, bottom: 16 }) }
            }.width('100%').padding({ left: 20, right: 20, top: 4, bottom: 20 }).align(Alignment.Top)
          }.layoutWeight(1).width('100%')
        }
        if (this.storyId.length === 0 && this.conversationId.length === 0) { BottomNav({ selected: 'characters' }) }
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private visibleCards(): GlobalCharacter[] {
    const query = this.query.trim().toLowerCase()
    return query ? this.characters.filter((card: GlobalCharacter) => card.name.toLowerCase().includes(query) || card.aliases.toLowerCase().includes(query)) : this.characters
  }

  private async load(): Promise<void> {
    this.loading = true
    try {
      const store = await this.getStore()
      this.characters = await store.listGlobalCharacters()
      if (this.conversationId) {
        if (this.conversations === undefined) { this.conversations = new ConversationStore(getContext(this)) }
        const cards = await (await this.conversations.getCast()).list(this.conversationId)
        this.linkedIds = cards.map((c: ConversationCastCard) => c.id); this.inheritedIds = cards.filter((c: ConversationCastCard) => c.inherited).map((c: ConversationCastCard) => c.id)
      } else if (this.storyId.length > 0) { this.linkedIds = (await store.listCharactersForStory(this.storyId)).map((item: GlobalCharacter): number => item.id) }
    } catch (error) { this.status = `读取失败：${String(error)}` }
    finally { this.loading = false }
  }
  private openEditor(characterId: number = 0): void { router.pushUrl({ url: 'pages/CharacterEditorPage', params: { characterId: characterId, storyId: this.storyId } }) }
  private closePaste(): void {
    if (this.importing) { return }
    this.pasting = false
    this.pasteError = ''
  }

  onBackPress(): boolean {
    if (!this.pasting) { return false }
    this.closePaste()
    return true
  }

  private async previewPastedCard(): Promise<void> {
    if (this.importing) { return }
    this.importing = true
    try {
      const character = parseCharacterCardJson(pastedCardJson(this.pastedText))
      await this.openImportedCard(character)
      this.pasting = false
      this.pastedText = ''
      this.pasteError = ''
    } catch (error) {
      this.pasteError = error instanceof SyntaxError ? 'JSON 格式有误，请检查引号、逗号和大括号。' : String(error)
    } finally { this.importing = false }
  }

  private async openImportedCard(character: GlobalCharacter): Promise<void> {
    await router.pushUrl({ url: 'pages/CharacterEditorPage', params: { importedJson: JSON.stringify(character), storyId: this.storyId } })
  }

  private async importCard(): Promise<void> {
    this.importing = true
    try {
      const character = await CharacterCardImport.select(getContext(this))
      if (character !== undefined) { await this.openImportedCard(character) }
    } catch (error) { if (String(error).toLowerCase().indexOf('cancel') < 0) { this.status = `导入失败：${String(error)}` } }
    finally { this.importing = false }
  }
  private async remove(item: GlobalCharacter): Promise<void> {
    if (this.deleting || this.linking || this.loading) { return }
    this.deleting = true
    try {
      const choice = await promptAction.showDialog({ title: '删除人物', message: `删除“${item.name}”？它与所有世界观的关联也会解除。`, buttons: [{ text: '取消', color: '#687386' }, { text: '删除', color: '#C04444' }] })
      if (choice.index !== 1) { return }
      await (await this.getStore()).deleteGlobalCharacter(item.id); this.status = '人物已删除'; await this.load()
    } catch (error) { if (String(error).toLowerCase().indexOf('cancel') < 0) { this.status = deletionFailureMessage(error) } }
    finally { this.deleting = false }
  }
  private isLinked(id: number): boolean { return this.linkedIds.indexOf(id) >= 0 }
  private async toggleLink(item: GlobalCharacter): Promise<void> {
    if (this.linking || this.deleting) { return }; this.linking = true
    try {
      const store = await this.getStore()
      if (this.conversationId && this.conversations !== undefined) {
        await (await this.conversations.getCast()).setLinked(this.conversationId,item.id,!this.isLinked(item.id))
      } else if (this.isLinked(item.id)) { await store.unlinkCharacterFromStory(this.storyId, item.id) } else { await store.linkCharacterToStory(this.storyId, item.id) }
      this.status = this.isLinked(item.id) ? `已移出${item.name}` : `已加入${item.name}`; await this.load()
    } catch (error) { this.status = `关联失败：${String(error)}` }
    finally { this.linking = false }
  }
  private coverColor(id: number): string { return ['#416957', '#445B86', '#785B75', '#896744', '#4E7880'][id % 5] }
  private async getStore(): Promise<StoryIndexStore> { if (this.store === undefined) { this.store = new StoryIndexStore(getContext(this)); await this.store.init() }; return this.store }
}
