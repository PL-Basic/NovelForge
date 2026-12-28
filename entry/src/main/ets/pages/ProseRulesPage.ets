import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { ConversationStore } from '../service/ConversationStore'
import { ProseRule } from '../model/ProseRuleSession'

interface ProseRulesRoute { conversationId?: string }

@Entry
@Component
struct ProseRulesPage {
  @State loading: boolean = true
  @State busy: boolean = false
  @State rules: ProseRule[] = []
  @State status: string = ''
  @State version: number = 0
  @State formVersion: number = 0
  @State available: boolean = false
  private conversationId: string = ''
  private store: ConversationStore | undefined
  private operation: Promise<void> | undefined
  private beforeText: string = ''
  private afterText: string = ''
  private reason: string = ''
  private serial: number = 0

  aboutToAppear(): void {
    this.conversationId = (router.getParams() as ProseRulesRoute)?.conversationId ?? ''
    this.store = new ConversationStore(getContext(this)); this.operation = this.load()
  }
  aboutToDisappear(): void { this.release().catch(() => console.error('整理规则资源关闭失败')) }
  onBackPress(): boolean { return this.busy }
  private async release(): Promise<void> { await this.operation; await this.store?.close() }

  build() {
    Column() {
      PageHeader({ title: '整理规则', subtitle: `本会话 · 保存版本 ${this.version}`, back: true, disabled: this.busy || this.loading,
        onBack: () => router.back(), action: this.busy ? '保存中' : '保存', actionId: 'proseRulesSave',
        onAction: () => { this.operation = this.save() } })
      Text(this.status || '只生成建议，逐处确认后才修改正文。').id('proseRulesStatus').width('100%')
        .fontSize(12).fontColor(AppTheme.muted).padding({ left: 18, right: 18, bottom: 10 })
      if (this.loading) { LoadingProgress().layoutWeight(1) }
      else {
        Scroll() {
          Column({ space: 12 }) {
            Text('字面建议适合明确错词和个人措辞偏好。它不理解剧情；不要用它批量改人名、否定、数量或人物关系。对白、Markdown和已登记名称等保护区会保留原文。')
              .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
            ForEach([this.formVersion], (_version: number) => {
              Column({ space: 8 }) {
                TextInput({ text: this.beforeText, placeholder: '原词句 · 必填，最多1024字符' })
                  .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('proseRuleBefore').borderRadius(0)
                  .onChange((v: string) => { this.beforeText = v })
                TextInput({ text: this.afterText, placeholder: '替换为 · 留空表示建议删除' })
                  .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('proseRuleAfter').borderRadius(0)
                  .onChange((v: string) => { this.afterText = v })
                TextInput({ text: this.reason, placeholder: '修改理由 · 必填，最多512字符' })
                  .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('proseRuleReason').borderRadius(0)
                  .onChange((v: string) => { this.reason = v })
                Row({ space: 8 }) {
                  Button('添加建议', { type: ButtonType.Normal }).id('proseRuleAdd').height(36).fontSize(13).borderRadius(0)
                    .backgroundColor(AppTheme.accentFill).fontColor(Color.White)
                    .onClick(() => this.add())
                  Button('添加排版建议', { type: ButtonType.Normal }).id('proseRuleAddSpace').height(36).fontSize(13).borderRadius(0)
                    .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent)
                    .onClick(() => this.addSpace())
                }
              }.width('100%')
            }, (v: number) => `${v}`)
            Text(`当前草稿 ${this.rules.length}/64 条 · 添加或删除后需保存`).fontSize(12).fontColor(AppTheme.accent).width('100%')
            ForEach(this.rules, (rule: ProseRule) => {
              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  Text(rule.kind === 'literal' ? `${JSON.stringify(rule.before)} → ${JSON.stringify(rule.after)}` : '中文句末单空格建议')
                    .fontSize(14).fontColor(AppTheme.ink).layoutWeight(1).maxLines(3)
                  Button('删除', { type: ButtonType.Normal }).id(`proseRuleDelete_${rule.id}`).height(32).fontSize(12).borderRadius(0)
                    .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent)
                    .onClick(() => { this.rules = this.rules.filter((r: ProseRule) => r.id !== rule.id); this.status = '有未保存修改' })
                }.width('100%')
                Text(rule.reason).fontSize(12).fontColor(AppTheme.muted).width('100%')
                Text(`来源：${rule.sourceRef}`).fontSize(10).fontColor(AppTheme.muted).width('100%')
              }.width('100%').padding(10).border({ width: 1, color: AppTheme.line })
            }, (rule: ProseRule) => rule.id)
          }.width('100%').padding({ left: 18, right: 18, bottom: 24 }).enabled(!this.busy && this.available)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private add(): void {
    if (!this.beforeText || !this.reason.trim() || this.beforeText.length > 1024 || this.afterText.length > 1024 || this.reason.length > 512) {
      this.status = '请填写原词句和修改理由，并检查长度；草稿已保留'; return
    }
    if (this.rules.length >= 64) { this.status = '最多64条规则'; return }
    const rule: ProseRule = { id: `custom-${Date.now()}-${this.serial++}`, version: '1', sourceRef: 'user:pending',
      kind: 'literal', before: this.beforeText, after: this.afterText, reason: this.reason }
    this.rules = [...this.rules, rule]; this.beforeText = ''; this.afterText = ''; this.reason = ''; this.formVersion++
    this.status = '已加入草稿，保存后生效'
  }
  private addSpace(): void {
    if (this.rules.some((r: ProseRule) => r.kind === 'sentence-tail-space')) { this.status = '已有排版建议'; return }
    if (this.rules.length >= 64) { this.status = '最多64条规则'; return }
    const rule: ProseRule = { id: `space-${Date.now()}`, version: '1', sourceRef: 'user:pending', reason: '清理中文句末单个空格，保留双空格换行',
      kind: 'sentence-tail-space', before: '', after: '' }
    this.rules = [...this.rules, rule]; this.status = '有未保存修改'
  }
  private async load(): Promise<void> {
    try {
      const config = await (await this.store!.getProseToolsConfig()).get(this.conversationId)
      this.version = config.revision; this.rules = config.ruleSet.rules
      this.available = true
    } catch (error) { this.status = `读取失败：${String(error)}；请返回重试` }
    finally { this.loading = false }
  }
  private async save(): Promise<void> {
    if (this.busy || this.loading || !this.available || !this.store) { return }
    if (this.beforeText || this.afterText || this.reason) { this.status = '表单中还有未添加的建议，请先添加；草稿已保留'; return }
    this.busy = true; this.getUIContext().getFocusController().clearFocus()
    try {
      const saved = await (await this.store.getProseToolsConfig()).save(this.conversationId, this.version, this.rules)
      this.rules = saved.ruleSet.rules; this.version = saved.revision; this.status = '已保存，返回后重新生成预览'
    } catch (error) { this.status = `保存失败：${String(error)}；草稿已保留` }
    finally { this.busy = false }
  }
}
