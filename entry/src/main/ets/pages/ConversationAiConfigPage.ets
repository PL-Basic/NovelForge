import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { ConversationAiAgent, AI_BUBBLE_COLORS } from '../model/ConversationAiAgent'
import { ConversationAiControl } from '../model/ConversationAiControl'
import { ConversationStore } from '../service/ConversationStore'
import { PageHeader } from '../component/PageHeader'

interface ConversationAiConfigRouteParams { conversationId?: string }

@Entry
@Component
struct ConversationAiConfigPage {
  @State agents: ConversationAiAgent[] = []
  @State aiControl: ConversationAiControl = new ConversationAiControl('')
  @State loading: boolean = true
  @State saving: boolean = false
  @State status: string = ''
  @State showStoryTools: boolean = false
  @State showAppearance: boolean = false
  private conversationId: string = ''
  private store: ConversationStore | undefined

  aboutToAppear(): void {
    const params = router.getParams() as ConversationAiConfigRouteParams
    if (params !== undefined) { this.conversationId = params.conversationId ?? '' }
    this.load()
  }

  build() {
    Column() {
      PageHeader({ title: 'AI 分工', back: true, onBack: () => { router.back() },
        action: this.saving ? '保存中' : '保存', disabled: this.saving, actionId: 'conversationAiSave', onAction: () => { if (!this.loading) { this.save() } } })
      if (this.loading) {
        LoadingProgress().layoutWeight(1)
      } else {
        Scroll() {
          Column({ space: 12 }) {
            Row() {
              Text('故事资料与写作设置').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
              Text(this.showStoryTools ? '收起 −' : '展开 +').fontSize(14).fontColor(AppTheme.accent)
            }.width('100%').height(48).onClick(() => { this.showStoryTools = !this.showStoryTools })
            if (this.showStoryTools) {
            Button('聊天资料助手', { type: ButtonType.Normal }).borderRadius(0).width('100%').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('openContextAssistant')
              .onClick(() => router.pushUrl({ url: 'pages/ContextAssistantPage' }))
            Button('写作方案与短样文', { type: ButtonType.Normal }).borderRadius(0).width('100%').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('openWritingStyle')
              .onClick(() => router.pushUrl({ url: 'pages/WritingStylePage', params: { conversationId: this.conversationId } }))
            Button('管理本会话人物', { type: ButtonType.Normal }).borderRadius(0).width('100%').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('openConversationCast')
              .onClick(() => router.pushUrl({ url: 'pages/CharacterLibraryPage', params: { conversationId: this.conversationId } }))
            Button('背景原文与参考范围', { type: ButtonType.Normal }).borderRadius(0).width('100%').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('openNovelProgress')
              .onClick(() => router.pushUrl({ url: 'pages/NovelProgressPage', params: { conversationId: this.conversationId } }))
            Button('事件时间线', { type: ButtonType.Normal }).borderRadius(0).width('100%').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('openNarrativeTimeline')
              .onClick(() => router.pushUrl({ url: 'pages/NarrativeTimelinePage', params: { conversationId: this.conversationId } }))
            Button('场景与人物状态', { type: ButtonType.Normal }).borderRadius(0).width('100%').backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
              .onClick(() => router.pushUrl({ url: 'pages/NarrativeScenePage', params: { conversationId: this.conversationId } }))
            }
            Text('几位 AI 参与？').fontSize(23).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).alignSelf(ItemAlign.Start)
            Row({ space: 20 }) {
              ForEach([1, 2, 3], (count: number) => {
                Button(`${count} 位${this.agents.length === count ? ' ✓' : ''}`, { type: ButtonType.Normal }).height(48).fontSize(17)
                  .fontColor(this.agents.length === count ? AppTheme.accent : AppTheme.muted).backgroundColor(Color.Transparent).borderRadius(0)
                  .onClick(() => this.changeAgentCount(count))
              })
            }.width('100%')
            if (this.agents.length > 1) { this.controlEditor() }
            Row() {
              Text('头像与气泡颜色').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
              Text(this.showAppearance ? '收起 −' : '展开 +').fontSize(14).fontColor(AppTheme.accent)
            }.width('100%').height(48).onClick(() => { this.showAppearance = !this.showAppearance })
            ForEach(this.agents, (agent: ConversationAiAgent, index: number) => {
              this.agentEditor(agent, index)
            }, (agent: ConversationAiAgent) => `${agent.slotIndex}`)
            if (this.status.length > 0) { Text(this.status).fontSize(13).fontColor(AppTheme.danger).width('100%') }
          }.width('100%').padding({ left: 18, right: 18, top: 18, bottom: 30 }).align(Alignment.Top)
        }.layoutWeight(1).width('100%')
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  controlEditor() {
    Column({ space: 10 }) {
      Text('协作轮次').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).alignSelf(ItemAlign.Start)
      Text('多位 AI 会分别发起请求，按实际用量计费。')
        .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
      Row() {
        Text('最大协作轮数').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
        Select(this.roundOptions()).selected(this.aiControl.maxRounds - 1).value(`${this.aiControl.maxRounds} 轮`)
          .width(130).height(38).backgroundColor(Color.Transparent).border({ width: { bottom: 1 }, color: AppTheme.line }).borderRadius(0)
          .onSelect((index: number, _value: string) => this.updateControl('maxRounds', index + 1))
      }.width('100%')
      Row() {
        Text('每轮最多回复').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
        Select(this.replyOptions()).selected(this.aiControl.maxRepliesPerRound - 1).value(`${this.aiControl.maxRepliesPerRound} 条`)
          .width(130).height(38).backgroundColor(Color.Transparent).border({ width: { bottom: 1 }, color: AppTheme.line }).borderRadius(0)
          .onSelect((index: number, _value: string) => this.updateControl('maxRepliesPerRound', index + 1))
      }.width('100%')
      Row() {
        Text('每轮结束后手动继续').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.aiControl.manualContinue })
          .selectedColor('#2D8A73').onChange((isOn: boolean) => this.updateControl('manualContinue', isOn))
      }.width('100%')
    }.width('100%').padding({ top: 16, bottom: 20 })
      .border({ width: { bottom: 1 }, color: AppTheme.line })
  }

  @Builder
  agentEditor(agent: ConversationAiAgent, index: number) {
    Column({ space: 9 }) {
      Row() {
        Text(`AI ${index + 1}`).fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
        Text(agent.enabled ? '已启用' : '已停用').fontSize(12).fontColor(agent.enabled ? AppTheme.accent : AppTheme.muted)
      }.width('100%')
      if (this.agents.length > 1) {
        TextInput({ text: agent.model, placeholder: '留空跟随当前连接；或填写该服务支持的模型' })
          .padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(44)
          .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
          .onChange((value: string) => this.updateAgent(index, 'model', value))
      } else {
        Text('使用聊天页顶部所选的 AI 和模型。要换服务或模型，返回聊天点“切换 AI”。')
          .fontSize(12).fontColor(AppTheme.muted).lineHeight(20).width('100%')
      }
      TextInput({ text: agent.roleName, placeholder: '角色名，例如：旁白、冷静的侦探' })
        .padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(44)
        .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
        .onChange((value: string) => this.updateAgent(index, 'roleName', value))
      if (this.showAppearance) {
      TextInput({ text: agent.avatarUri, placeholder: '头像图片 URI（可留空）' })
        .padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(44)
        .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
        .onChange((value: string) => this.updateAgent(index, 'avatarUri', value))
      Row() {
        Text('气泡颜色').fontSize(13).fontColor(AppTheme.muted)
        Select(this.colorOptions()).selected(this.colorIndex(agent.bubbleColor)).value(this.colorLabel(agent.bubbleColor))
          .layoutWeight(1).height(40).margin({ left: 12 }).backgroundColor(Color.Transparent).borderRadius(0)
          .onSelect((colorIndex: number, _value: string) => this.updateAgent(index, 'bubbleColor', AI_BUBBLE_COLORS[colorIndex]))
      }.width('100%')
      }
    }.width('100%').padding({ top: 16, bottom: 20 })
      .border({ width: { bottom: 1 }, color: AppTheme.line })
  }

  private async load(): Promise<void> {
    if (this.conversationId.length === 0) { this.status = '缺少会话编号'; this.loading = false; return }
    try {
      const agents = await (await this.getStore()).listConversationAiAgents(this.conversationId)
      this.aiControl = await (await this.getStore()).getConversationAiControl(this.conversationId)
      if (agents.length > 0) {
        this.agents = agents
      } else {
        this.agents = [new ConversationAiAgent(0, this.conversationId, 0, '', '叙事引擎', '', AI_BUBBLE_COLORS[0])]
      }
    } catch (error) { this.status = `读取 AI 配置失败：${String(error)}` }
    finally { this.loading = false }
  }

  private changeAgentCount(count: number): void {
    const next: ConversationAiAgent[] = []
    for (let index = 0; index < count; index++) {
      if (index < this.agents.length) {
        next.push(this.agents[index])
      } else {
        const role = index === 0 ? '叙事引擎' : index === 1 ? '角色回应' : '旁白'
        next.push(new ConversationAiAgent(0, this.conversationId, index, '', role, '', AI_BUBBLE_COLORS[index % AI_BUBBLE_COLORS.length]))
      }
    }
    this.agents = next
  }

  private updateAgent(index: number, field: string, value: string): void {
    const next: ConversationAiAgent[] = []
    for (let itemIndex = 0; itemIndex < this.agents.length; itemIndex++) {
      const current = this.agents[itemIndex]
      if (itemIndex !== index) { next.push(current); continue }
      next.push(new ConversationAiAgent(current.id, current.conversationId, current.slotIndex,
        field === 'model' ? value : current.model,
        field === 'roleName' ? value : current.roleName,
        field === 'avatarUri' ? value : current.avatarUri,
        field === 'bubbleColor' ? value : current.bubbleColor,
        current.enabled))
    }
    this.agents = next
  }

  private updateControl(field: string, value: number | boolean): void {
    const current = this.aiControl
    this.aiControl = new ConversationAiControl(
      this.conversationId,
      field === 'maxRounds' ? value as number : current.maxRounds,
      field === 'maxRepliesPerRound' ? value as number : current.maxRepliesPerRound,
      field === 'manualContinue' ? value as boolean : current.manualContinue
    )
  }

  private async save(): Promise<void> {
    if (this.saving) { return }
    this.saving = true
    this.status = ''
    try {
      await (await this.getStore()).replaceConversationAiAgents(this.conversationId, this.agents, this.aiControl)
      router.back()
    } catch (error) { this.status = `保存 AI 配置失败：${String(error)}` }
    finally { this.saving = false }
  }

  private colorOptions(): SelectOption[] {
    return [{ value: '蓝色' }, { value: '绿色' }, { value: '紫色' }, { value: '金色' }, { value: '红色' }]
  }
  private roundOptions(): SelectOption[] {
    return [{ value: '1 轮' }, { value: '2 轮' }, { value: '3 轮' }, { value: '4 轮' }, { value: '5 轮' }, { value: '6 轮' }, { value: '7 轮' }, { value: '8 轮' }, { value: '9 轮' }, { value: '10 轮' }, { value: '11 轮' }, { value: '12 轮' }, { value: '13 轮' }, { value: '14 轮' }, { value: '15 轮' }, { value: '16 轮' }, { value: '17 轮' }, { value: '18 轮' }, { value: '19 轮' }, { value: '20 轮' }]
  }
  private replyOptions(): SelectOption[] {
    return [{ value: '1 条' }, { value: '2 条' }, { value: '3 条' }]
  }
  private colorLabel(color: string): string { const index = this.colorIndex(color); return String(this.colorOptions()[index].value) }
  private colorIndex(color: string): number { const index = AI_BUBBLE_COLORS.indexOf(color); return index >= 0 ? index : 0 }
  private async getStore(): Promise<ConversationStore> { if (this.store === undefined) { this.store = new ConversationStore(getContext(this)); await this.store.init() }; return this.store }
}
