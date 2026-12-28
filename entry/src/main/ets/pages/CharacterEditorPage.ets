import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { CharacterCardImport } from '../service/CharacterCardImport'
import { imageDisplaySource } from '../service/ImageDisplay'
import { PageHeader } from '../component/PageHeader'

interface CharacterEditorParams { characterId?: number; storyId?: string; importedJson?: string }

@Entry
@Component
struct CharacterEditorPage {
  @State characterId: number = 0
  @State name: string = ''
  @State aliases: string = ''
  @State personality: string = ''
  @State description: string = ''
  @State backgroundText: string = ''
  @State avatarUri: string = ''
  @State loading: boolean = true
  @State saving: boolean = false
  @State importing: boolean = false
  @State status: string = ''
  @State section: number = 0
  private sourceJson: string = ''
  private storyId: string = ''
  private store: StoryIndexStore | undefined

  aboutToAppear(): void { this.load() }
  build() {
    Column() {
      PageHeader({ title: this.importing ? '导入人物卡' : this.characterId > 0 ? '编辑人物卡' : '新建人物卡',
        back: true, onBack: () => { router.back() },
        action: this.saving ? '保存中' : '保存', actionId: 'characterSave', disabled: this.saving,
        onAction: () => { if (!this.loading) { this.save() } } })
      if (this.loading) { Column({ space: 12 }) {
          LoadingProgress().width(28).height(28).color(AppTheme.accent)
          Text('正在读取人物资料…').fontSize(13).fontColor(AppTheme.muted)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center) }
      else {
        Row({ space: 4 }) {
          Button('基本资料', { type: ButtonType.Normal }).id('characterBasicTab').layoutWeight(1).height(40).fontSize(14).borderRadius(0)
            .backgroundColor(this.section === 0 ? AppTheme.accentFill : AppTheme.surface).fontColor(this.section === 0 ? Color.White : AppTheme.accent)
            .onClick(() => { this.section = 0 })
          Button('性格与背景', { type: ButtonType.Normal }).id('characterDetailsTab').layoutWeight(1).height(40).fontSize(14).borderRadius(0)
            .backgroundColor(this.section === 1 ? AppTheme.accentFill : AppTheme.surface).fontColor(this.section === 1 ? Color.White : AppTheme.accent)
            .onClick(() => { this.section = 1 })
        }.width('100%').padding({ left: 20, right: 20, bottom: 8 })
        Scroll() {
          Column({ space: 12 }) {
            if (this.importing) { Text('导入资料已读取，检查后保存到人物库。').fontSize(13).fontColor(AppTheme.muted).width('100%') }
            if (this.section === 0) {
            Row() {
              if (this.avatarUri.length > 0) { Image(imageDisplaySource(this.avatarUri)).id('characterCoverPreview').width(80).height(108).objectFit(ImageFit.Cover).borderRadius(0) }
              else { Text(this.name.substring(0, 1) || '人').fontSize(32).fontColor(Color.White).textAlign(TextAlign.Center).width(80).height(108).backgroundColor('#416957').borderRadius(0) }
              Column({ space: 10 }) {
                Text('人物封面').fontSize(16).fontColor(AppTheme.ink)
                Button('选择图片', { type: ButtonType.Normal }).borderRadius(0).height(34).fontSize(13).fontColor(AppTheme.muted).backgroundColor(AppTheme.accentSoft).onClick(async () => await this.pickImage())
              }.margin({ left: 16 }).alignItems(HorizontalAlign.Start)
            }.width('100%')
            this.label('人物名称 · 必填')
            TextInput({ text: this.name, placeholder: '人物名称（必填）' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('characterName').height(44).borderRadius(0).onChange((value: string) => this.name = value)
            this.label('别名')
            TextInput({ text: this.aliases, placeholder: '可选，用逗号分隔' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(44).borderRadius(0).onChange((value: string) => this.aliases = value)
            this.label('简介与外观 · 可选')
            TextArea({ text: this.description, placeholder: '人物的形象和基本资料' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('characterDescription').height(120).borderRadius(0).onChange((value: string) => this.description = value)
            } else {
            Text('这些资料会随人物卡保存，供关联会话参考。切换分组会保留本次填写。')
              .fontSize(12).lineHeight(19).fontColor(AppTheme.muted).width('100%')
            this.label('性格、语气与习惯 · 可选')
            TextArea({ text: this.personality, placeholder: '性格、语气和习惯' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('characterPersonality').height(86).borderRadius(0).onChange((value: string) => this.personality = value)
            this.label('经历与人物关系 · 可选')
            TextArea({ text: this.backgroundText, placeholder: '背景、关系和长期设定' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('characterBackground').height(180).borderRadius(0).onChange((value: string) => this.backgroundText = value)
            }
            if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).width('100%') }
          }.width('100%').padding(20)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder label(text: string) { Text(text).fontSize(14).fontColor(AppTheme.muted).width('100%') }

  private async load(): Promise<void> {
    try {
      const params = router.getParams() as CharacterEditorParams
      this.storyId = params?.storyId ?? ''
      this.characterId = params?.characterId ?? 0
      let character: GlobalCharacter | undefined
      if (params?.importedJson !== undefined) { character = JSON.parse(params.importedJson) as GlobalCharacter; this.importing = true }
      else if (this.characterId > 0) {
        character = (await (await this.getStore()).listGlobalCharacters()).find((item: GlobalCharacter): boolean => item.id === this.characterId)
        if (character === undefined) { throw new Error('人物卡已删除，请返回人物库') }
      }
      if (character !== undefined) {
        this.name = character.name; this.aliases = character.aliases; this.personality = character.personality; this.description = character.description
        this.backgroundText = character.background; this.avatarUri = character.avatarUri; this.sourceJson = character.sourceJson
      }
    } catch (error) { this.status = `加载失败：${String(error)}` }
    finally { this.loading = false }
  }
  private async save(): Promise<void> {
    if (this.saving) { return }
    this.saving = true
    try {
      const store = await this.getStore()
      const id = await store.saveGlobalCharacter(new GlobalCharacter(this.characterId, this.name, this.aliases, this.description, this.personality, this.backgroundText, this.avatarUri, 0, 0, this.sourceJson))
      if (this.storyId.length > 0) { await store.linkCharacterToStory(this.storyId, id) }
      router.back()
    } catch (error) { this.status = `保存失败：${String(error)}` }
    finally { this.saving = false }
  }
  private async pickImage(): Promise<void> {
    try {
      const result = await new photoAccessHelper.PhotoViewPicker().select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1 })
      if (result.photoUris.length > 0) { this.avatarUri = await CharacterCardImport.copyImage(getContext(this), result.photoUris[0]) }
    } catch (error) { if (String(error).toLowerCase().indexOf('cancel') < 0) { this.status = `选择图片失败：${String(error)}` } }
  }
  private async getStore(): Promise<StoryIndexStore> { if (this.store === undefined) { this.store = new StoryIndexStore(getContext(this)); await this.store.init() }; return this.store }
}
