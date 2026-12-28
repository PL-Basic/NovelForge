import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { ConversationStore } from '../service/ConversationStore'
import { ProseMessageTask, ProseMessageReceipt } from '../service/ProseMessageStore'
import { ProseRuleProposal, ProseRuleSession } from '../model/ProseRuleSession'

interface ProseToolsRoute { conversationId?: string; messageId?: number }

@Entry
@Component
struct ProseToolsPage {
  @State busy: boolean = false
  @State ready: boolean = false
  @State proposals: ProseRuleProposal[] = []
  @State selected: string[] = []
  @State status: string = '正在读取正文…'
  @State original: string = ''
  @State afterText: string = ''
  @State canUndo: boolean = false
  @State versionLabel: string = ''
  private conversationId: string = ''
  private messageId: number = 0
  private store: ConversationStore | undefined
  private task: ProseMessageTask | undefined
  private receipt: ProseMessageReceipt | null = null
  private operation: Promise<void> | undefined
  private requestKey: string = ''
  private undoKey: string = ''
  private serial: number = 0

  aboutToAppear(): void {
    const params = router.getParams() as ProseToolsRoute
    this.conversationId = params?.conversationId ?? ''; this.messageId = params?.messageId ?? 0
    this.store = new ConversationStore(getContext(this))
  }
  onPageShow(): void { this.operation = this.load() }
  aboutToDisappear(): void { this.release().catch(() => console.error('整理正文资源关闭失败')) }
  onBackPress(): boolean { return this.busy }
  private async release(): Promise<void> { await this.operation; await this.store?.close() }

  build() {
    Column() {
      PageHeader({ title: '文字整理', subtitle: this.versionLabel || '本地建议 · 逐处确认', back: true, disabled: this.busy,
        onBack: () => router.back(), action: '规则管理', actionId: 'proseOpenRules',
        onAction: () => router.pushUrl({ url: 'pages/ProseRulesPage', params: { conversationId: this.conversationId } }) })
      Text(this.status).id('proseToolsStatus').fontSize(12).fontColor(AppTheme.muted).width('100%')
        .padding({ left: 18, right: 18, bottom: 8 })
      Row({ space: 8 }) {
        Button('重新预览', { type: ButtonType.Normal }).id('proseReload').height(36).fontSize(12).borderRadius(0)
          .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent)
          .enabled(!this.busy).onClick(() => { this.operation = this.load() })
        Button(`保存所选 ${this.selected.length} 处`, { type: ButtonType.Normal }).id('proseCommit').height(36).fontSize(12).borderRadius(0)
          .backgroundColor(AppTheme.accentFill).fontColor(Color.White)
          .enabled(this.ready && !this.busy && this.selected.length > 0).onClick(() => { this.operation = this.save() })
        Button('撤销上次整理', { type: ButtonType.Normal }).id('proseUndo').height(36).fontSize(12).borderRadius(0)
          .backgroundColor(AppTheme.accentSoft).fontColor(AppTheme.accent)
          .enabled(this.canUndo && !this.busy).onClick(() => { this.operation = this.undo() })
      }.width('100%').padding({ left: 18, right: 18, bottom: 8 })
      Scroll() {
        Column({ space: 10 }) {
          Text('未勾选时保留原文。规则不判断文笔与剧情，保存后也不会把正文自动认证为事实。离开或重新预览会清空选择。')
            .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
          ForEach(this.proposals, (proposal: ProseRuleProposal, index: number) => {
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                Checkbox({ name: proposal.candidate.id }).id(`prosePick_${index}`)
                  .select(this.selected.indexOf(proposal.candidate.id) >= 0).enabled(this.ready && !this.busy && proposal.eligibility === 'available')
                  .onChange((value: boolean) => this.pick(proposal, value))
                Text(`位置 ${proposal.candidate.start + 1}～${proposal.candidate.end} · ${proposal.eligibility === 'available' ? '可选' : '保留原文'}`)
                  .fontSize(12).fontColor(AppTheme.ink).layoutWeight(1)
              }.width('100%')
              Text(`原：${JSON.stringify(proposal.candidate.before)}`).fontSize(14).fontColor(AppTheme.ink).width('100%')
              Text(`改：${JSON.stringify(proposal.candidate.after)}`).fontSize(14).fontColor(AppTheme.accent).width('100%')
              Text(`${proposal.candidate.reason} · ${proposal.reason}`).fontSize(12).fontColor(AppTheme.muted).width('100%')
              Text(`来源：${proposal.sourceRef}`).fontSize(10).fontColor(AppTheme.muted).width('100%')
            }.padding(10).width('100%').border({ width: 1, color: AppTheme.line })
          }, (proposal: ProseRuleProposal) => proposal.candidate.id)
          Text('原文').fontSize(15).fontColor(AppTheme.ink).width('100%')
          Text(this.original).id('proseOriginal').fontSize(14).lineHeight(22).width('100%').padding(10).backgroundColor(AppTheme.surface)
          Text('所选修改后的全文预览').fontSize(15).fontColor(AppTheme.ink).width('100%')
          Text(this.afterText).id('proseAfter').fontSize(14).lineHeight(22).width('100%').padding(10).backgroundColor(AppTheme.accentSoft)
        }.width('100%').padding({ left: 18, right: 18, bottom: 24 })
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  private newRequestKey(kind: string): string { return `${kind}-${Date.now()}-${this.serial++}` }
  private async load(): Promise<void> {
    if (this.busy || !this.store) { return }
    this.busy = true; this.ready = false; this.selected = []; this.requestKey = ''; this.undoKey = ''; this.canUndo = false
    this.task = undefined; this.receipt = null; this.proposals = []; this.original = ''; this.afterText = ''
    try {
      const edits = await this.store.getProseEdits()
      const task = await edits.captureForTools(this.conversationId, this.messageId)
      const preview = await new ProseRuleSession(task.input).preview()
      this.task = task; this.proposals = preview.proposals; this.original = preview.text; this.afterText = preview.text
      this.receipt = await edits.currentUndo(this.conversationId, this.messageId); this.canUndo = this.receipt !== null
      this.versionLabel = `正文 v${task.revision} · 规则 ${task.input.ruleSet.version}`; this.ready = true
      this.status = preview.proposals.length ? '请选择需要应用的建议' : '没有匹配的建议，可在规则管理中添加'
    } catch (error) { this.status = `读取失败：${String(error)}；未修改正文` }
    finally { this.busy = false }
  }
  private pick(proposal: ProseRuleProposal, value: boolean): void {
    if (this.busy || !this.ready || !this.task || proposal.eligibility !== 'available') { return }
    this.selected = this.selected.filter((id: string) => id !== proposal.candidate.id)
    if (value) { this.selected = [...this.selected, proposal.candidate.id] }
    this.requestKey = ''; this.operation = this.previewSelected()
  }
  private async previewSelected(): Promise<void> {
    if (!this.task) { return }
    // Serialize preview calculation so rapid selection cannot display an older result.
    this.busy = true
    try { this.afterText = (await new ProseRuleSession(this.task.input).accept(this.selected, this.task.input.binding)).finalText }
    catch (error) { this.ready = false; this.status = `预览失败：${String(error)}；请重新预览` }
    finally { this.busy = false }
  }
  private async confirmText(text: string): Promise<void> {
    const rows = await this.store!.getMessages(this.conversationId)
    if (rows.find((row) => row.id === this.messageId)?.content !== text) { throw new Error('正文回读不一致') }
  }
  private async save(): Promise<void> {
    if (this.busy || !this.ready || !this.task || !this.store || !this.selected.length) { return }
    this.busy = true; if (!this.requestKey) { this.requestKey = this.newRequestKey('edit') }
    try {
      const result = await (await this.store.getProseEdits()).commit(this.task, this.selected, this.requestKey)
      if (!result.changed || result.receipt === null) { this.status = '没有可应用的修改，正文未变'; return }
      await this.confirmText(result.receipt.text)
      this.receipt = result.receipt; this.canUndo = true; this.ready = false
      this.original = result.receipt.text; this.afterText = result.receipt.text; this.versionLabel = `正文 v${result.receipt.revision}`
      this.status = '已保存并回读确认，返回会话即可看到；可撤销上次整理'
    } catch (error) { this.status = `保存未确认：${String(error)}；选择保留，可重试或重新预览` }
    finally { this.busy = false }
  }
  private async undo(): Promise<void> {
    if (this.busy || !this.store || !this.receipt || !this.canUndo) { return }
    this.busy = true; if (!this.undoKey) { this.undoKey = this.newRequestKey('undo') }
    try {
      const receipt = this.receipt
      const result = await (await this.store.getProseEdits()).undo(this.conversationId, receipt.requestKey, receipt.token, receipt.revision, this.undoKey)
      if (result.receipt === null) { throw new Error('未获得撤销结果') }
      await this.confirmText(result.receipt.text)
      this.canUndo = false; this.ready = false; this.selected = []; this.original = result.receipt.text; this.afterText = result.receipt.text
      this.versionLabel = `正文 v${result.receipt.revision}`; this.status = '已撤销并回读确认；重新预览可继续整理'
    } catch (error) { this.status = `撤销未确认：${String(error)}；可重试或重新预览` }
    finally { this.busy = false }
  }
}
