import { AppTheme } from '../component/AppTheme'
import { router, promptAction } from '@kit.ArkUI'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { VocabularyTerm } from '../model/VocabularyTerm'
import { PageHeader } from '../component/PageHeader'

/** 本地词库维护页。启用的词会作为低优先级参考词库注入当前请求。 */
@Entry
@Component
struct VocabularyPage {
  @State terms: VocabularyTerm[] = []
  @State category: string = '通用'
  @State term: string = ''
  @State status: string = ''
  private store: StoryIndexStore | undefined

  aboutToAppear(): void { this.load() }

  build() {
    Column() {
      PageHeader({ title: '叙事词库', back: true, onBack: () => { router.back() } })
      Scroll() {
        Column() {
          Text('给叙事准备可选词语').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).alignSelf(ItemAlign.Start)
          Row() {
            TextInput({ text: this.category, placeholder: '分类，例如：动作、氛围' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0).padding({ left: 12, right: 12, top: 10, bottom: 10 }).layoutWeight(1).height(48)
              .onChange((value: string) => this.category = value)
            TextInput({ text: this.term, placeholder: '输入一个词语或短语' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0).padding({ left: 12, right: 12, top: 10, bottom: 10 }).layoutWeight(1).height(48).margin({ left: 8 })
              .onChange((value: string) => this.term = value)
          }.width('100%').margin({ top: 14 })
          Button('加入词库', { type: ButtonType.Normal }).borderRadius(0).width('100%').height(44).margin({ top: 10 }).fontColor(Color.White).backgroundColor(AppTheme.accentFill).borderRadius(0)
            .onClick(async () => await this.add())
          Text('已启用词语').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).alignSelf(ItemAlign.Start).margin({ top: 22, bottom: 8 })
          ForEach(this.terms, (item: VocabularyTerm) => {
            Row() {
              Column() {
                Text(item.term).fontSize(15).fontColor(AppTheme.ink)
                Text(item.category).fontSize(12).fontColor(AppTheme.muted).margin({ top: 4 })
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Button('删除', { type: ButtonType.Normal }).borderRadius(0).fontSize(12).fontColor(AppTheme.danger).backgroundColor(AppTheme.errorBubble).borderRadius(0)
                .onClick(async () => await this.remove(item))
            }.width('100%').padding(14).margin({ bottom: 8 }).backgroundColor(AppTheme.surface).borderRadius(0)
          }, (item: VocabularyTerm) => item.id.toString())
          if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.muted).margin({ top: 8, bottom: 16 }) }
        }.width('100%').padding(16)
      }.layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private async load(): Promise<void> { try { this.terms = await (await this.getStore()).listVocabularyTerms() } catch (error) { this.status = `读取失败：${String(error)}` } }
  private async add(): Promise<void> {
    try { await (await this.getStore()).addVocabularyTerm(this.category, this.term); this.term = ''; this.status = '已加入词库'; await this.load() }
    catch (error) { this.status = `加入失败：${String(error)}` }
  }
  private async remove(item: VocabularyTerm): Promise<void> {
    const choice = await promptAction.showDialog({ title: '删除词语', message: `确定删除“${item.term}”？`, buttons: [{ text: '取消', color: '#687386' }, { text: '删除', color: '#C04444' }] })
    if (choice.index !== 1) { return }
    try { await (await this.getStore()).deleteVocabularyTerm(item.id); this.status = '词语已删除'; await this.load() }
    catch (error) {
      if (String(error).toLowerCase().indexOf('cancel') < 0) { this.status = `删除失败：${String(error)}` }
    }
  }
  private async getStore(): Promise<StoryIndexStore> { if (this.store === undefined) { this.store = new StoryIndexStore(getContext(this)); await this.store.init() }; return this.store }
}
