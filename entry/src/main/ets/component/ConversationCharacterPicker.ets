import { router } from '@kit.ArkUI'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { CharacterCardImport } from '../service/CharacterCardImport'
import { AppTheme } from './AppTheme'
import { PageHeader } from './PageHeader'

/** A draft cast selection. Membership is persisted only when the conversation is created. */
@Component
export struct ConversationCharacterPicker {
  @Prop characters: GlobalCharacter[] = []
  @Prop inheritedIds: number[] = []
  @Link selectedIds: number[]
  @Prop loading: boolean = false
  @Prop loadError: string = ''
  @State search: string = ''
  @State importing: boolean = false
  @State status: string = ''
  private listScroller: Scroller = new Scroller()
  onDone: () => void = () => {}
  onReload: () => void = () => {}

  build() {
    Column() {
      PageHeader({ title: '加入人物卡', subtitle: `已选 ${this.selectedIds.length} 位${this.inheritedIds.length ? ` · 背景已有 ${this.inheritedIds.length} 位` : ''}`,
        back: true, onBack: this.onDone, action: '完成', actionId: 'castPickerDone', onAction: this.onDone })
      Column({ space: 12 }) {
        TextInput({ text: this.search, placeholder: '搜索人物名称或别名' }).id('castPickerSearch')
          .height(44).fontSize(15).backgroundColor(AppTheme.surface).borderRadius(0)
          .padding({ left: 12, right: 12 }).border({ width: 1, color: AppTheme.inputLine })
          .onChange((value: string) => { this.search = value; this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 }) })
        Row({ space: 24 }) {
          Button('新建人物卡', { type: ButtonType.Normal }).id('castPickerCreate').height(40).borderRadius(0)
            .padding(0).fontSize(14).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .onClick(() => router.pushUrl({ url: 'pages/CharacterEditorPage' }))
          Button(this.importing ? '读取中…' : '导入人物卡', { type: ButtonType.Normal }).id('castPickerImport').height(40).borderRadius(0)
            .padding(0).fontSize(14).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).enabled(!this.importing)
            .onClick(() => this.importCard())
        }.width('100%')
        if (this.loadError) {
          Text(this.loadError).fontSize(13).fontColor(AppTheme.danger).width('100%')
          Button('重新读取人物库', { type: ButtonType.Normal }).id('castPickerReload').borderRadius(0)
            .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).onClick(this.onReload)
        }
        if (this.status) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).width('100%') }
      }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
      if (this.loading) { Text('正在读取人物库…').fontSize(13).fontColor(AppTheme.muted).padding(20) }
      List({ scroller: this.listScroller }) {
        ForEach(this.matches(), (character: GlobalCharacter) => {
          ListItem() {
            Row({ space: 16 }) {
              Column({ space: 5 }) {
                Text(character.name).fontSize(17).fontColor(AppTheme.ink).width('100%')
                if (this.inheritedIds.includes(character.id)) {
                  Text('背景已有关联').fontSize(12).fontColor(AppTheme.muted)
                } else if (character.aliases || character.description) {
                  Text(character.aliases || character.description).fontSize(12).lineHeight(19).fontColor(AppTheme.muted)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Text(this.inheritedIds.includes(character.id) ? '已有' : this.selectedIds.includes(character.id) ? '已选 ✓' : '加入 ＋')
                .id(`castPickerSelection_${character.id}`)
                .fontSize(13).fontColor(this.inheritedIds.includes(character.id) ? AppTheme.muted : AppTheme.accent)
            }.width('100%').constraintSize({ minHeight: 72 }).padding({ top: 16, bottom: 16 })
              .border({ width: { bottom: 1 }, color: AppTheme.line }).id(`castPickerCharacter_${character.id}`)
              .accessibilityText(`${character.name}，${this.inheritedIds.includes(character.id) ? '背景已有关联' : this.selectedIds.includes(character.id) ? '已选择，点击移除' : '点击加入'}`)
              .onClick(() => this.toggle(character.id))
          }
        }, (character: GlobalCharacter) => `${character.id}:${character.updatedAt}`)
        if (!this.loading && !this.loadError && this.matches().length === 0) {
          ListItem() {
            Text(this.characters.length ? '没有匹配的人物' : '人物库还没有卡片，可以先新建或导入。')
              .fontSize(14).fontColor(AppTheme.muted).width('100%').padding({ top: 24, bottom: 24 })
          }
        }
      }.id('castPickerList').width('100%').layoutWeight(1).padding({ left: 20, right: 20 }).edgeEffect(EdgeEffect.None)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private matches(): GlobalCharacter[] {
    const query = this.search.trim().toLocaleLowerCase()
    return query ? this.characters.filter((c: GlobalCharacter) => `${c.name}\n${c.aliases}`.toLocaleLowerCase().includes(query)) : this.characters
  }

  private toggle(id: number): void {
    if (this.inheritedIds.includes(id)) { return }
    this.selectedIds = this.selectedIds.includes(id) ? this.selectedIds.filter((value: number) => value !== id) : [...this.selectedIds, id]
  }

  private async importCard(): Promise<void> {
    if (this.importing) { return }
    this.importing = true; this.status = ''
    try {
      const character = await CharacterCardImport.select(getContext(this))
      if (character) { await router.pushUrl({ url: 'pages/CharacterEditorPage', params: { importedJson: JSON.stringify(character) } }) }
    } catch (error) {
      if (!String(error).toLowerCase().includes('cancel')) { this.status = `导入失败：${String(error)}` }
    } finally { this.importing = false }
  }
}
