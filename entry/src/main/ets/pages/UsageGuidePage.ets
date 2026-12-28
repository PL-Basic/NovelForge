import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { GuideTopic, usageGuide } from '../model/UsageGuide'

@Entry
@Component
struct UsageGuidePage {
  @State query: string = ''
  @State current: number = -1
  private readonly articleScroll: Scroller = new Scroller()
  private readonly directoryScroll: Scroller = new Scroller()

  @State matches: GuideTopic[] = usageGuide

  private search(value: string): void {
    this.query = value
    const keyword = value.trim().toLowerCase()
    this.matches = usageGuide.filter((topic: GuideTopic) => [topic.group, topic.title, topic.path,
      ...topic.steps, topic.result, topic.issue, topic.example].join(' ').toLowerCase().includes(keyword))
    this.directoryScroll.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  private back(): void {
    if (this.current >= 0) { this.current = -1 } else { router.back() }
  }

  onBackPress(): boolean {
    if (this.current < 0) { return false }
    this.back()
    return true
  }

  private open(index: number): void {
    if (this.current >= 0) { this.articleScroll.scrollTo({ xOffset: 0, yOffset: 0 }) }
    this.current = index
  }

  build() {
    Column() {
      PageHeader({ title: '操作手册', back: true, onBack: () => this.back(), action: this.current < 0 ? '' : '目录',
        onAction: () => { this.current = -1 } })
      if (this.current < 0) {
        TextInput({ text: this.query, placeholder: '搜索操作或问题' }).id('guideSearch').height(46)
          .backgroundColor(AppTheme.surface).borderRadius(0).width('calc(100% - 40vp)')
          .onChange((value: string) => { this.search(value) })
        Scroll(this.directoryScroll) {
          Column() {
            if (!this.matches.length) {
              Text('没有匹配的文档，试试其他关键词。').fontSize(14).fontColor(AppTheme.muted).margin({ top: 32 })
            }
            ForEach(this.matches, (item: GuideTopic, index: number) => {
              if (index === 0 || this.matches[index - 1]?.group !== item.group) {
                Text(item.group).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.accent).width('100%').margin({ top: 24, bottom: 6 })
              }
              Row() {
                Text(item.title).fontSize(16).fontColor(AppTheme.ink).layoutWeight(1)
                Text('›').fontSize(22).fontColor(AppTheme.muted)
              }.width('100%').constraintSize({ minHeight: 52 }).border({ width: { bottom: 1 }, color: AppTheme.line })
                .id('guideTopic_' + usageGuide.findIndex((topic: GuideTopic) => topic.title === item.title)).onClick(() => this.open(usageGuide.findIndex((topic: GuideTopic) => topic.title === item.title)))
            }, (item: GuideTopic, index: number) => item.title + ':' + index + ':' + this.query)
          }.width('100%').padding({ left: 20, right: 20, bottom: 32 })
        }.layoutWeight(1).align(Alignment.Top).width('100%')
      } else {
        Scroll(this.articleScroll) {
          Column() {
            ForEach([usageGuide[this.current]], (item: GuideTopic) => {
            Column({ space: 14 }) {
              Text(item.group).fontSize(13).fontColor(AppTheme.accent)
              Text(item.title).fontSize(23).fontWeight(FontWeight.Bold).fontColor(AppTheme.ink)
              Text(item.path).fontSize(14).lineHeight(23).fontColor(AppTheme.accent).padding(14).width('100%')
                .backgroundColor(AppTheme.accentSoft).borderRadius(0)
              this.heading('操作步骤')
              ForEach(item.steps, (step: string, index: number) => {
                Row({ space: 8 }) {
                  Text((index + 1) + '.').fontSize(16).lineHeight(26).fontColor(AppTheme.accent)
                  Text(step).fontSize(16).lineHeight(26).fontColor(AppTheme.ink).layoutWeight(1)
                }.width('100%').alignItems(VerticalAlign.Top)
              }, (step: string) => step)
              if (item.example) {
                this.heading('JSON 示例')
                Text(item.example).copyOption(CopyOptions.InApp).fontSize(14).lineHeight(23).fontColor(AppTheme.ink)
                  .wordBreak(WordBreak.BREAK_ALL).width('100%').padding(14).backgroundColor(AppTheme.surface).borderRadius(0)
              }
              this.heading('操作结果')
              Text(item.result).fontSize(16).lineHeight(26).fontColor(AppTheme.ink)
              this.heading('常见问题')
              Text(item.issue).fontSize(16).lineHeight(26).fontColor(AppTheme.ink)
              Divider().color(AppTheme.line).margin({ top: 12 })
              if (this.current > 0) { this.neighbor('上一篇', this.current - 1) }
              if (this.current + 1 < usageGuide.length) { this.neighbor('下一篇', this.current + 1) }
            }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 20, right: 20, top: 12, bottom: 32 })
          }, (item: GuideTopic) => item.title)
          }.width('100%')
        }.layoutWeight(1).width('100%').align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  heading(label: string) {
    Text(label).fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).margin({ top: 10 })
  }

  @Builder
  neighbor(label: string, index: number) {
    Text(label + '  ' + usageGuide[index].title).width('100%').constraintSize({ minHeight: 44 })
      .fontColor(AppTheme.accent).fontSize(15).onClick(() => this.open(index))
  }
}
