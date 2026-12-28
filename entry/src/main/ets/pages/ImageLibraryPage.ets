import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { picker } from '@kit.CoreFileKit'
import { ImageLibraryStore } from '../service/ImageLibraryStore'
import { ImageLibraryItem, ImageLibrarySection, ImageSampleCategory } from '../model/ImageLibraryItem'
import { PageHeader } from '../component/PageHeader'
import { imageDisplaySource } from '../service/ImageDisplay'
import { deletionFailureMessage } from '../service/ResourceDeletion'

interface ImageLibraryParams { pickPrompt?: boolean; pickImage?: boolean }

@Entry
@Component
struct ImageLibraryPage {
  @State section: ImageLibrarySection = 'generated'
  @State items: ImageLibraryItem[] = []
  @State selected: ImageLibraryItem | undefined = undefined
  @State title: string = ''
  @State body: string = ''
  @State status: string = ''
  @State busy: boolean = false
  @State hasMore: boolean = false
  @State editing: boolean = false
  @State categories: ImageSampleCategory[] = []
  @State filterId: number = -1
  @State editCategoryId: number = 0
  @State managingCategories: boolean = false
  @State categoryTitle: string = ''
  @State categoryEditId: number = 0
  @State previewState: string = ''
  private store: ImageLibraryStore | undefined
  private work: Promise<void> = Promise.resolve()
  private leaving: boolean = false
  private confirming: boolean = false
  private pickPrompt: boolean = false
  private pickImage: boolean = false

  aboutToAppear(): void {
    this.store = new ImageLibraryStore(getContext(this))
    const params = router.getParams() as ImageLibraryParams
    this.pickPrompt = params?.pickPrompt === true
    this.pickImage = params?.pickImage === true
    if (this.pickPrompt) { this.section = 'text' }
    if (this.pickImage) { this.section = 'image' }
    this.run(async () => await this.reload())
  }

  aboutToDisappear(): void { this.leaving = true; this.finish() }
  private async finish(): Promise<void> { await this.work; try { await this.store?.close() } catch (_) { console.error('媒体库关闭失败') } }

  build() {
    Column() {
      PageHeader({ title: '生图资料库', back: true, disabled: this.busy, onBack: () => { router.back() } })
      Row({ space: 6 }) {
        this.tab('生成图片', 'generated')
        this.tab('图片样本', 'image')
        this.tab('文字样本', 'text')
      }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
      Row({ space: 8 }) {
        Select(this.categoryOptions(true)).id('mediaCategoryFilter').height(36).borderRadius(0).font({ size: 14 }).selected(this.categoryIndex(this.filterId, true))
          .value(this.categoryLabel(this.filterId)).layoutWeight(1).enabled(!this.busy)
          .onSelect((index: number) => this.run(async () => {
            this.filterId = index === 0 ? -1 : index === 1 ? 0 : this.categories[index - 2].id
            this.selected = undefined; this.editing = false; await this.reload()
          }))
        Button('管理分类', { type: ButtonType.Normal }).id('mediaCategoryManage').height(36).borderRadius(0).enabled(!this.busy)
          .onClick(() => this.managingCategories = !this.managingCategories)
      }.width('100%').padding({ left: 20, right: 20, bottom: 12 })
      Scroll() {
        Column({ space: 12 }) {
          if (this.managingCategories) { this.categoryManager() }
          if (this.section === 'image') {
            Button('导入图片样本', { type: ButtonType.Normal }).id('imageSampleImport').height(36).borderRadius(0).enabled(!this.busy)
              .onClick(() => this.run(async () => await this.importImage()))
          } else if (this.section === 'text') {
            Button('新建文字样本', { type: ButtonType.Normal }).id('textSampleNew').height(36).borderRadius(0).enabled(!this.busy)
              .onClick(() => { this.selected = undefined; this.title = ''; this.body = ''; this.editCategoryId = Math.max(0, this.filterId); this.editing = true })
          }
          if (this.editing) {
            Row({ space: 10 }) {
              Text('所属分类').fontSize(14)
              Select(this.categoryOptions(false)).id('mediaEditCategory').height(36).borderRadius(0).font({ size: 14 }).selected(this.categoryIndex(this.editCategoryId, false))
                .value(this.categoryLabel(this.editCategoryId)).layoutWeight(1).enabled(!this.busy)
                .onSelect((index: number) => this.editCategoryId = index === 0 ? 0 : this.categories[index - 1].id)
            }.width('100%')
            TextInput({ text: this.title, placeholder: '样本名称' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('mediaTitle').height(44).borderRadius(0).enabled(!this.busy)
              .onChange((value: string) => this.title = value)
            TextArea({ text: this.body, placeholder: this.section === 'text' ? '画面描述、风格或提示词模板' : '图片备注' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .id('mediaBody').height(160).borderRadius(0).enabled(!this.busy).onChange((value: string) => this.body = value)
            Row({ space: 8 }) {
              Button('保存', { type: ButtonType.Normal }).id('mediaSave').height(36).borderRadius(0).enabled(!this.busy)
                .onClick(() => this.run(async () => await this.save()))
              Button('取消', { type: ButtonType.Normal }).height(36).borderRadius(0).enabled(!this.busy)
                .onClick(() => { this.editing = false; this.selected = undefined })
            }
          }
          Text(this.status).id('mediaStatus').fontSize(13).fontColor(AppTheme.muted).width('100%')
          if (this.selected !== undefined && !this.editing) {
            this.detail(this.selected)
          }
          if (this.items.length === 0 && !this.busy) { Text('暂无资料').id('mediaEmpty').fontColor(AppTheme.muted).padding(20) }
          ForEach(this.items, (item: ImageLibraryItem) => {
            Row({ space: 12 }) {
              if (item.uri.length > 0) { Image(imageDisplaySource(item.uri)).width(76).height(76).objectFit(ImageFit.Cover) }
              Column({ space: 5 }) {
                Text(item.title).fontSize(16).fontColor(AppTheme.ink).maxLines(2)
                Text(item.uri.length > 0 ? (item.sample ? '图片样本' : '生成图片') : item.prompt).fontSize(12).fontColor(AppTheme.muted).maxLines(2)
                Text(item.categoryName).fontSize(12).fontColor(AppTheme.accent)
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Text('查看').fontSize(13).fontColor(AppTheme.accent)
            }.width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
              .id(`mediaItem${item.id}`).onClick(() => { if (!this.busy) { this.previewState = '正在加载图片…'; this.selected = item; this.editing = false } })
          }, (item: ImageLibraryItem) => `${item.id}-${item.title}-${item.sample}-${item.prompt}-${item.categoryId}-${item.categoryName}`)
          if (this.hasMore) {
            Button('加载更多', { type: ButtonType.Normal }).height(36).borderRadius(0).enabled(!this.busy)
              .onClick(() => this.run(async () => {
                const next = await this.store!.list(this.section, this.items[this.items.length - 1].id, this.filterId < 0 ? undefined : this.filterId)
                this.items = this.items.concat(next); this.hasMore = next.length === 20
              }))
          }
        }.width('100%').padding({ left: 14, right: 14, bottom: 22 })
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  private tab(label: string, section: ImageLibrarySection) {
    Button(label, { type: ButtonType.Normal }).id(`mediaTab-${section}`).height(36).fontSize(13).borderRadius(0).layoutWeight(1)
      .backgroundColor(this.section === section ? AppTheme.accentFill : AppTheme.accentSoft).fontColor(this.section === section ? Color.White : AppTheme.ink)
      .enabled(!this.busy).onClick(() => this.run(async () => {
        this.section = section; this.selected = undefined; this.editing = false; this.status = ''; await this.reload()
      }))
  }

  @Builder
  private detail(item: ImageLibraryItem) {
    Column({ space: 10 }) {
      Text(item.title).id('mediaDetailTitle').fontSize(18).fontWeight(FontWeight.Medium).width('100%')
      Text(`分类：${item.categoryName}`).id('mediaDetailCategory').fontSize(13).fontColor(AppTheme.accent).width('100%')
      if (item.uri.length > 0) {
        Image(imageDisplaySource(item.uri)).id('mediaPreview').width('100%').height(270).objectFit(ImageFit.Contain)
          .onComplete((event) => { if (event?.loadingStatus === 1 && event.width > 0 && event.height > 0) { this.previewState = '图片已显示' } })
          .onError(() => this.previewState = '图片显示失败，请重新打开；文件可能已损坏或不可访问')
        Text(this.previewState).id('mediaImageDisplayState').fontSize(12).fontColor(AppTheme.muted).width('100%')
      }
      if (item.prompt.length > 0) { Text(item.prompt).id('mediaPrompt').fontSize(14).width('100%') }
      if (item.notes.length > 0) { Text(item.notes).fontSize(13).width('100%') }
      if (this.pickImage && item.uri.length > 0 && item.sample) {
        Button('用作参考图', { type: ButtonType.Normal }).id('mediaUseReference').height(36).borderRadius(0).enabled(!this.busy)
          .onClick(() => { AppStorage.setOrCreate('imageReferenceId', item.id); router.back() })
      }
      Row({ space: 8 }) {
        Button('编辑', { type: ButtonType.Normal }).id('mediaEdit').height(34).borderRadius(0).fontSize(12).padding({ left: 6, right: 6 }).layoutWeight(1).enabled(!this.busy)
          .onClick(() => { this.title = item.title; this.body = item.uri.length > 0 ? item.notes : item.prompt; this.editCategoryId = item.categoryId; this.editing = true })
        if (this.section === 'generated' && !item.sample) {
          Button('加入图片样本', { type: ButtonType.Normal }).id('mediaPromote').height(34).borderRadius(0).fontSize(12).padding({ left: 6, right: 6 }).layoutWeight(1).enabled(!this.busy)
            .onClick(() => this.run(async () => { await this.store!.promote(item.id); this.selected = await this.store!.get(item.id); await this.reload(); this.status = '已加入图片样本库' }))
        }
        Button(this.section === 'text' ? '删除' : '移出列表', { type: ButtonType.Normal }).id('mediaRemove').height(34).borderRadius(0).fontSize(12).padding({ left: 6, right: 6 }).layoutWeight(1)
          .fontColor(AppTheme.danger).backgroundColor(AppTheme.errorBubble).enabled(!this.busy).onClick(() => this.confirmRemove(item))
      }.width('100%')
      if (item.prompt.length > 0) {
        Button('使用文字描述', { type: ButtonType.Normal }).id('mediaUsePrompt').height(36).borderRadius(0).enabled(!this.busy)
          .onClick(() => {
            if (this.pickPrompt) { AppStorage.setOrCreate('imagePromptSample', item.prompt); router.back() }
            else { router.pushUrl({ url: 'pages/ImagePage', params: { prompt: item.prompt } }) }
          })
        if (this.section === 'generated') {
          Button('另存文字样本', { type: ButtonType.Normal }).id('mediaSavePrompt').height(36).borderRadius(0).enabled(!this.busy)
            .onClick(() => this.run(async () => { await this.store!.saveText(`${item.title} · 描述`, item.prompt, 0, item.categoryId); this.status = '已保存到文字样本库' }))
        }
      }
      if (item.uri.length > 0) { Text('移出列表后仍保留图片文件').fontSize(12).fontColor(AppTheme.muted).width('100%') }
    }.width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
  }

  private confirmRemove(item: ImageLibraryItem): void {
    if (this.confirming || this.busy || this.leaving) { return }
    this.confirming = true
    const section = this.section
    AlertDialog.show({ title: section === 'text' ? '删除文字样本？' : '移出此列表？', message: item.title,
      cancel: () => { this.confirming = false },
      primaryButton: { value: '取消', action: () => { this.confirming = false } }, secondaryButton: { value: '确认', action: () => {
        this.confirming = false
        this.run(async () => {
          try { await this.store!.remove(item.id, section) } catch (error) { this.status = deletionFailureMessage(error); return }
          this.selected = undefined
          await this.refreshAfterDeletion(section === 'text' ? '文字样本已删除' : '已移出当前列表')
        })
      } } })
  }

  private async refreshAfterDeletion(message: string): Promise<void> {
    this.status = message
    try { await this.reload() }
    catch (_) { this.status = `${message}；列表刷新未完成，请重新进入资料库` }
  }

  private run(action: () => Promise<void>): void {
    if (this.busy || this.leaving) { return }
    this.busy = true
    this.work = this.perform(action)
  }
  private async perform(action: () => Promise<void>): Promise<void> {
    try { await action() } catch (error) { this.status = `操作失败：${error instanceof Error ? error.message : String(error)}` } finally { this.busy = false }
  }
  private async reload(): Promise<void> {
    this.categories = await this.store!.categories()
    if (this.filterId > 0 && !this.categories.some((category: ImageSampleCategory) => category.id === this.filterId)) { this.filterId = 0 }
    this.items = await this.store!.list(this.section, 0, this.filterId < 0 ? undefined : this.filterId); this.hasMore = this.items.length === 20
  }
  private async save(): Promise<void> {
    if (this.section === 'text') { await this.store!.saveText(this.title, this.body, this.selected?.id ?? 0, this.editCategoryId) }
    else if (this.selected !== undefined) { await this.store!.editImage(this.selected.id, this.title, this.body, this.editCategoryId) }
    else { throw new Error('请先选择图片') }
    this.editing = false; this.selected = undefined; await this.reload(); this.status = '已保存'
  }
  private async importImage(): Promise<void> {
    const options = new picker.DocumentSelectOptions(); options.fileSuffixFilters = ['图片|.png,.jpg,.jpeg,.webp']; options.maxSelectNumber = 1
    const uris = await new picker.DocumentViewPicker(getContext(this)).select(options)
    if (uris.length === 0) { return }
    this.editCategoryId = Math.max(0, this.filterId)
    this.selected = await this.store!.importSample(uris[0], '导入图片', '', this.editCategoryId)
    this.title = this.selected.title; this.body = ''; this.editing = true; await this.reload(); this.status = '图片已复制到应用内，可修改名称与备注'
  }

  private categoryOptions(all: boolean): SelectOption[] {
    const options: SelectOption[] = []
    if (all) { options.push({ value: '全部分类' }) }
    options.push({ value: '未分类' })
    for (const category of this.categories) { options.push({ value: category.title }) }
    return options
  }
  private categoryIndex(id: number, all: boolean): number {
    if (id < 0) { return 0 }; if (id === 0) { return all ? 1 : 0 }
    return this.categories.findIndex((category: ImageSampleCategory) => category.id === id) + (all ? 2 : 1)
  }
  private categoryLabel(id: number): string {
    return id < 0 ? '全部分类' : this.categories.find((category: ImageSampleCategory) => category.id === id)?.title ?? '未分类'
  }
  @Builder
  private categoryManager() {
    Column({ space: 8 }) {
      TextInput({ text: this.categoryTitle, placeholder: '分类名称' })
        .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('mediaCategoryTitle').height(42).borderRadius(0).enabled(!this.busy)
        .onChange((value: string) => this.categoryTitle = value)
      Row({ space: 8 }) {
        Button(this.categoryEditId === 0 ? '新建分类' : '保存名称', { type: ButtonType.Normal }).id('mediaCategorySave').height(34).borderRadius(0).enabled(!this.busy)
          .onClick(() => this.run(async () => {
            await this.store!.saveCategory(this.categoryTitle, this.categoryEditId)
            this.categoryEditId = 0; this.categoryTitle = ''; await this.reload()
            if (this.selected !== undefined) { this.selected = await this.store!.get(this.selected.id) }
            this.status = '分类已保存'
          }))
        if (this.categoryEditId > 0) {
          Button('取消改名', { type: ButtonType.Normal }).height(34).borderRadius(0).enabled(!this.busy)
            .onClick(() => { this.categoryEditId = 0; this.categoryTitle = '' })
        }
      }
      ForEach(this.categories, (category: ImageSampleCategory) => {
        Row({ space: 8 }) {
          Text(category.title).layoutWeight(1).maxLines(2)
          Button('改名', { type: ButtonType.Normal }).id(`mediaCategoryRename${category.id}`).height(32).borderRadius(0).enabled(!this.busy)
            .onClick(() => { this.categoryEditId = category.id; this.categoryTitle = category.title })
          Button('删除', { type: ButtonType.Normal }).id(`mediaCategoryDelete${category.id}`).height(32).borderRadius(0).enabled(!this.busy)
            .onClick(() => this.confirmDeleteCategory(category))
        }.width('100%')
      }, (category: ImageSampleCategory) => `${category.id}-${category.title}`)
    }.width('100%').padding(12).backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
  }
  private confirmDeleteCategory(category: ImageSampleCategory): void {
    if (this.confirming || this.busy || this.leaving) { return }
    this.confirming = true
    AlertDialog.show({ title: '删除分类？', message: `删除“${category.title}”后，样本保留并归入未分类。`,
      cancel: () => { this.confirming = false },
      primaryButton: { value: '取消', action: () => { this.confirming = false } }, secondaryButton: { value: '确认', action: () => {
        this.confirming = false
        this.run(async () => {
        try { await this.store!.deleteCategory(category.id) } catch (error) { this.status = deletionFailureMessage(error); return }
        if (this.editCategoryId === category.id) { this.editCategoryId = 0 }
        if (this.categoryEditId === category.id) { this.categoryEditId = 0; this.categoryTitle = '' }
        await this.refreshAfterDeletion('分类已删除，样本已归入未分类')
        if (this.selected !== undefined) {
          try { this.selected = await this.store!.get(this.selected.id) }
          catch (_) { this.selected = undefined }
        }
      }) } } })
  }
}
