import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiConnectionProfile, AiCredential, aiModelsForAccount } from '../service/AiConnectionProfiles'
import { fetchAiModels } from '../service/AiModelCatalog'
import { requireAiConnectionConfig } from '../service/SavedAiConnection'
import { ChatMessage } from '../model/ChatMessage'
import { ReplyDraft } from '../model/ReplyDraft'
import { MessageItem } from '../component/MessageItem'
import { ConversationStore } from '../service/ConversationStore'
import { Conversation } from '../model/Conversation'
import { AiCompletionResult, AiClient, AiConfig, ChatCompletionMessage } from '../service/AiClient'
import { callContext,ordinaryCallContext,narrativeCallContext } from '../service/AiCallContext'
import { KnowledgeTurnService,LocalKnowledgeFallback } from '../service/KnowledgeTurnService'
import { KnowledgeLoopSettings } from '../model/KnowledgeLoopSettings'
import { StoryContextBuilder } from '../service/StoryContextBuilder'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { KeyboardAvoidMode, promptAction, router } from '@kit.ArkUI'
import { preferences } from '@kit.ArkData'
import { MessageActionRequest } from '../model/MessageActionRequest'
import { SpeechService } from '../service/SpeechService'
import { ConversationAiAgent } from '../model/ConversationAiAgent'
import { ConversationAiControl } from '../model/ConversationAiControl'
import { MultiAiCoordinator, CollaborationTurn } from '../service/MultiAiCoordinator'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { NarrativeContextPacket } from '../model/NarrativeScene'
import { ReplyPromptSection } from '../model/AiReplyInspection'
import { buildNarrativeRequestMessages } from '../service/NarrativeRequestMessages'
import { buildNarrativeRequestConfig, managedPromptSections, ordinaryPromptSections } from '../service/NarrativeRequestConfig'
import { ChatMessageDataSource } from '../model/ChatMessageDataSource'
import { ReplyLengthRange } from '../service/ReplyLengthPolicy'
import { DEFAULT_REPLY_OUTPUT_TOKENS, replyOutputConnectionOptions, replyOutputBudgetLabel } from '../service/ReplyOutputBudget'
import { RagStore } from '../service/RagStore'
import { NovelImportCoordinator } from '../service/NovelImportCoordinator'
import { OrdinaryContextPacket } from '../model/NovelProgress'
import { CloudAutoMemoryProvider } from '../service/AutomaticNarrativeMemory'
import { automaticMemoryOnSendConfig } from '../service/AutomaticMemorySettingsStore'
import { WorldbookDirector } from '../service/WorldbookDirector'
import { worldbookMessages, worldbookConfig } from '../service/WorldbookRequest'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { WorkspaceRow } from '../component/WorkspaceRow'
import { PlotBeat, PlotCheckpoint, nextPlotBeat } from '../model/PlotPacing'
import { ConversationCastCard } from '../service/ConversationCastStore'
import { compileWritingStyle } from '../model/WritingStyleProfile'
import { ContextAssistantService } from '../service/ContextAssistantService'
import { ContextSelection } from '../model/ContextAssistant'
import { imageDisplaySource } from '../service/ImageDisplay'
import { choiceComposerDraft } from '../model/MessageBubble'
import { conversationSystemPanelEnabled } from '../model/ConversationSystemPanel'

interface ConversationRouteParams {

  conversationId?: string
}

@Entry
@Component
struct Index {
  @State messages: ChatMessage[] = []
  @State sending: boolean = false
  @State mutating: boolean = false
  @State loading: boolean = true
  @State title: string = ''

  @State storyCardTitle: string = ''
  @State currentStoryId: string = ''
  @State conversationSetup: string = ''
  @State conversationPerspective: 'first' | 'second' | 'third' = 'third'
  @State userAvatar: string = ''
  @State assistantAvatar: string = ''
  @State aiAgentCount: number = 1
  @State collaborationStopRequested: boolean = false
  @State canContinueCollaboration: boolean = false
  @State primaryAiRole: string = ''
  @State chatBackgroundColor: string = ''
  @State chatBackgroundImage: string = ''
  @State bubbleTransparency: number = 0
  @State plotPacingEnabled: boolean = false
  @State plotPacingSeed: number = 0
  @State savingPlotPacing: boolean = false
  @State showSystemPanel:boolean=false
  @State savingSystemPanel:boolean=false
  @State replyLength: string = 'medium'
  @State replyMinChars: string = '600'
  @State replyMaxChars: string = '1200'
  @State replyOutputTokens: string = '16384'
  @State dialogueRewrite:boolean=true
  @State @Watch('handleActionRequest') actionRequest: MessageActionRequest = new MessageActionRequest()
  @State statusMessage: string = ''
  @State playSaveLabel: string = '当前游玩线：消息会自动保存'
  @State castSummary: string = '尚未关联人物'
  @State workspace: string = ''
  @State chatToolsExpanded: boolean = false
  @State connectionProfiles: AiConnectionProfile[] = []
  @State activeConnectionId: string = ''
  @State switchingConnection: boolean = false
  @State choosingConnection: boolean = false
  @State choosingModel: boolean = false
  @State accountModels: string[] = []
  @State modelQuery: string = ''
  private credentials: AiCredential[] = []
  private conversationId: string = ''
  private conversationStore: ConversationStore | undefined
  private storyIndexStore: StoryIndexStore | undefined
  private ragStore: RagStore | undefined
  private inputController: TextAreaController = new TextAreaController()
  // Keep keystrokes outside reactive state so TextArea is not rebuilt on each key.
  private draftText: string = ''
  private draftRevision: number = 0
  private selectedChoiceText:string=''
  private listScroller: ListScroller = new ListScroller()
  private messageDataSource: ChatMessageDataSource = new ChatMessageDataSource()
  private collaborationCoordinator: MultiAiCoordinator = new MultiAiCoordinator()
  private activeClient: AiClient | undefined
  private activeMemoryProvider: CloudAutoMemoryProvider | undefined
  private activeWorldbookDirector: WorldbookDirector | undefined
  private activeKnowledge:KnowledgeTurnService|undefined
  private knowledgeWarning:string=''
  private activeContextAssistant: ContextAssistantService | undefined
  private disposed: boolean = false
  private returningFromProseTools: boolean = false

  aboutToAppear(): void {
    // Resize the page above the keyboard.
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    this.loadConversation()
  }

  onPageShow(): void {
    if (this.conversationId.length > 0 && !this.sending) {
      this.loadChatUiPreferences().catch((error: Error) => { this.statusMessage = '设置读取失败：' + error.message })
      this.refreshAiConfig()
      if (this.returningFromProseTools) {
        this.returningFromProseTools = false
        this.refreshAfterProseTools()
      }
    }
  }

  aboutToDisappear(): void {
    this.disposed = true
    if (this.sending) { this.stopGeneration() }
    this.releaseStore()
  }

  private releaseStore(): void {
    if (this.disposed && !this.sending && !this.loading && !this.mutating && !this.switchingConnection) {
      this.conversationStore?.close()
      this.conversationStore = undefined
    }
  }

  private stopGeneration(): void {
    this.collaborationStopRequested = true
    this.activeMemoryProvider?.cancel()
    this.activeWorldbookDirector?.cancel()
    this.activeKnowledge?.cancel()
    this.activeContextAssistant?.cancel()
    this.activeClient?.cancel()
    this.collaborationCoordinator.stop()
    this.statusMessage = '正在停止，已保存的消息会保留…'
  }

  private checkGenerationActive(): void {
    if (this.collaborationStopRequested) { throw new Error('本轮已停止') }
  }

  build() {
    Column() {
        PageHeader({ title: this.title, subtitle: this.chatContextLabel(), back: true, onBack: () => { router.back() },
          action: '设置', onAction: () => { router.pushUrl({ url: 'pages/SettingsPage', params: { conversationId: this.conversationId } }) } })
      Column() {
        Row({ space: 12 }) {
          if (!this.loading && !this.activeConnectionId) {
            Button('添加 AI 连接', { type: ButtonType.Normal }).id('chatSetupConnection')
              .layoutWeight(1).height(38).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
              .fontSize(14).fontColor(AppTheme.accent).enabled(!this.sending && !this.mutating)
              .onClick(() => router.pushUrl({ url: 'pages/SettingsPage', params: { section: 'chat', conversationId: this.conversationId } }))
          } else {
          Text(this.connectionProfiles.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)?.model || '尚未选择 AI')
            .id('chatModelSummary').fontSize(12).fontColor(AppTheme.muted).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          Button(this.showSystemPanel?'面板：开':'面板：关',{type:ButtonType.Normal}).id('chatSystemPanelToggle')
            .height(36).fontSize(12).padding({left:4,right:4}).borderRadius(0).backgroundColor(Color.Transparent)
            .fontColor(this.showSystemPanel?AppTheme.accent:AppTheme.muted)
            .enabled(!this.loading&&!this.sending&&!this.mutating&&!this.savingSystemPanel).onClick(()=>{this.toggleSystemPanel()})
          Button(this.chatToolsExpanded ? '收起 ▴' : '工具 ▾', { type: ButtonType.Normal })
            .id('chatToolsToggle').height(44).fontSize(13).padding({ left: 6, right: 6 }).borderRadius(0)
            .fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .onClick(() => {
              this.chatToolsExpanded = !this.chatToolsExpanded
              if (!this.chatToolsExpanded) { this.choosingConnection = false; this.choosingModel = false; this.workspace = '' }
            })
        }.width('100%').padding({ left: 20, right: 20 })
        if (this.chatToolsExpanded) {
      Text(this.playSaveLabel).id('chatPlaySaveStatus').fontSize(11).fontColor(AppTheme.muted).width('100%')
        .padding({ left: 20, right: 20, top: 4, bottom: 4 })
      Row({ space: 12 }) {
        Text('AI').fontSize(12).fontColor(AppTheme.muted)
        Column({ space: 3 }) {
          Text(this.connectionProfiles.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)?.name ?? '尚未添加')
            .id('chatCurrentAi').fontSize(15).fontColor(AppTheme.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.connectionProfiles.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)?.model ?? '')
            .id('chatSelectedModel').fontSize(11).fontColor(AppTheme.muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button('模型 ↓', { type: ButtonType.Normal }).id('chatQuickModel').height(44).fontSize(14)
          .padding(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0)
          .enabled(!this.sending && !this.mutating && !this.switchingConnection && !this.loading && this.activeConnectionId.length > 0)
          .onClick(() => this.openModelPicker())
        Button(this.choosingConnection ? '收起 −' : '切换 AI ↓', { type: ButtonType.Normal }).id('chatQuickConnection').height(44).fontSize(14)
          .padding(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0)
          .enabled(!this.sending && !this.mutating && !this.switchingConnection && !this.loading)
          .onClick(() => {
            this.getUIContext().getFocusController().clearFocus()
            this.workspace = ''; this.choosingModel = false; this.choosingConnection = !this.choosingConnection
          })
      }.width('100%').padding({ left: 20, right: 20 }).border({ width: { bottom: 1 }, color: AppTheme.line })
      if (this.choosingModel) {
        Column() {
          Text(this.connectionProfiles.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)?.model ?? '')
            .id('chatCurrentModel').fontSize(13).fontColor(AppTheme.muted).width('100%')
          Row() {
            TextInput({ text: this.modelQuery, placeholder: '搜索或填写模型名称' })
              .border({ width: 1, color: AppTheme.inputLine }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('chatModelSearch').layoutWeight(1).height(44)
              .backgroundColor(AppTheme.surface).borderRadius(0).onChange((value: string) => this.modelQuery = value)
            Button('使用', { type: ButtonType.Normal }).id('chatUseTypedModel').height(44).backgroundColor(Color.Transparent)
              .borderRadius(0).fontColor(AppTheme.accent).enabled(!this.switchingConnection && this.modelQuery.trim().length > 0)
              .onClick(() => this.switchModel(this.modelQuery))
          }.width('100%')
          List() {
            ForEach(this.accountModels.filter((model: string) => model.toLowerCase().indexOf(this.modelQuery.toLowerCase()) >= 0), (model: string, index: number) => {
              ListItem() {
                Text(model).id(`chatAccountModel_${index}`).fontSize(14).fontColor(AppTheme.accent).width('100%').padding({ top: 12, bottom: 12 })
                  .onClick(() => this.switchModel(model))
              }
            }, (model: string) => model)
          }.width('100%').height(140).enabled(!this.switchingConnection)
          Button(this.switchingConnection ? '正在读取…' : '从此账号刷新模型列表', { type: ButtonType.Normal }).id('chatRefreshAccountModels').height(44)
            .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.switchingConnection)
            .onClick(() => this.refreshAccountModels())
        }.width('100%').padding({ left: 20, right: 20 })
      }
      if (this.choosingConnection) {
        Scroll() {
          Column() {
            ForEach(this.connectionProfiles, (profile: AiConnectionProfile, index: number) => {
              Row({ space: 10 }) {
                Column({ space: 4 }) {
                  Text(profile.name).fontSize(16).fontColor(AppTheme.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(profile.model).fontSize(12).fontColor(AppTheme.muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text(profile.id === this.activeConnectionId ? '✓ 使用中' : '使用 →').fontSize(13).fontColor(AppTheme.accent)
              }.width('100%').padding({ top: 12, bottom: 12 }).id(`chatQuickChoice_${index}`)
                .border({ width: { bottom: 1 }, color: AppTheme.line }).enabled(!this.switchingConnection && !this.sending)
                .onClick(() => this.switchConnection(this.connectionProfiles.findIndex((item: AiConnectionProfile) => item.id === profile.id)))
            }, (profile: AiConnectionProfile, index: number) => `${profile.id}:${index}:${profile.name}:${profile.model}`)
            Button('添加 / 管理 AI →', { type: ButtonType.Normal }).id('chatManageConnections').height(48).fontSize(14)
              .padding(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).alignSelf(ItemAlign.Start)
              .enabled(!this.switchingConnection && !this.sending)
              .onClick(() => { this.choosingConnection = false; router.pushUrl({ url: 'pages/SettingsPage', params: { section: 'chat', conversationId: this.conversationId } }) })
          }.width('100%').padding({ left: 20, right: 20 })
        }.width('100%').constraintSize({ maxHeight: 240 }).align(Alignment.Top)
      }
      Row({ space: 4 }) {

        Button(this.workspace === 'cast' ? '人物与世界 ▴' : '人物与世界 ▾', { type: ButtonType.Normal })
          .id('chatWorldTools').fontSize(13).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .height(44).layoutWeight(1).borderRadius(0).padding({ left: 4, right: 4 })
          .onClick(() => this.toggleWorkspace('cast'))
        Button(this.workspace === 'writing' ? '写作与回复 ▴' : '写作与回复 ▾', { type: ButtonType.Normal })
          .id('chatWritingTools').fontSize(13).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .height(44).layoutWeight(1).borderRadius(0).padding({ left: 4, right: 4 })
          .onClick(() => this.toggleWorkspace('writing'))
        Button('场景生图', { type: ButtonType.Normal }).borderRadius(0).id('chatImage')
          .fontSize(13).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .height(44).layoutWeight(1).padding({ left: 4, right: 4 }).enabled(!this.loading)
          .onClick(() => this.openImagePage())
      }.width('100%').padding({ left: 12, right: 12, bottom: 6 }).backgroundColor(AppTheme.paper)
      if (this.workspace.length > 0) {
        Scroll() {
          Column() {
            if (this.workspace === 'cast') {
              WorkspaceRow({ title: '会话人物', detail: this.castSummary, controlId: 'chatCharacters', detailId: 'chatCastSummary', compact: true, disabled: this.loading || this.sending,
                onOpen: () => router.pushUrl({ url: 'pages/CharacterLibraryPage', params: { conversationId: this.conversationId } }) })
              if (this.currentStoryId.length > 0) {
                WorkspaceRow({ title: '世界资料与剧情记录', controlId: 'chatWorldRecords', compact: true, disabled: this.loading || this.sending,
                  onOpen: () => router.pushUrl({ url: 'pages/ConversationResourcesPage', params: { conversationId: this.conversationId, storyId: this.currentStoryId, storyTitle: this.storyCardTitle } }) })
              }
              WorkspaceRow({ title: this.plotPacingEnabled ? '随机剧情 · 开' : '随机剧情 · 关',
                controlId: 'chatPlotPacing', compact: true,
                disabled: this.loading || this.sending || this.savingPlotPacing,
                onOpen: () => { this.updatePlotPacing(false) } })
              if (this.plotPacingEnabled) {
                WorkspaceRow({ title: '更换随机种子', detail: `当前 ${this.plotPacingSeed}`,
                  controlId: 'chatPlotSeed', compact: true, disabled: this.loading || this.sending || this.savingPlotPacing,
                  onOpen: () => { this.updatePlotPacing(true) } })
              }
              WorkspaceRow({ title: `叙述偏好 · 第${this.perspectiveShort()}人称`, controlId: 'chatPerspective', compact: true, disabled: this.loading || this.sending,
                onOpen: () => { this.cyclePerspective() } })
            } else {
              WorkspaceRow({title:'AI 调用记录',controlId:'chatAiCalls',compact:true,disabled:this.loading||this.sending,
                onOpen:()=>router.pushUrl({url:'pages/AiCallsPage',params:{conversationId:this.conversationId}})})
              WorkspaceRow({title:'按需查资料',controlId:'chatKnowledgeSettings',compact:true,disabled:this.sending,
                onOpen:()=>router.pushUrl({url:'pages/KnowledgeSettingsPage',params:{conversationId:this.conversationId}})})
              WorkspaceRow({ title: '回复控制', detail: `${this.currentReplyLabel()} · ${replyOutputBudgetLabel(this.replyOutputTokens)}`, controlId: 'chatReplySettings', compact: true, disabled: this.sending,
                onOpen: () => router.pushUrl({ url: 'pages/SettingsPage', params: { section: 'reply', conversationId: this.conversationId } }) })
              WorkspaceRow({ title: '会话外观', controlId: 'chatAppearance', compact: true, disabled: this.loading,
                onOpen: () => router.pushUrl({ url: 'pages/SettingsPage', params: { section: 'appearance', conversationId: this.conversationId } }) })
              WorkspaceRow({ title: `AI 分工 · ${this.aiAgentCount} 位`, controlId: 'chatAiConfig', compact: true, disabled: this.loading || this.sending,
                onOpen: () => this.openAiConfig() })
            }
            Button('收起工具', { type: ButtonType.Normal }).id('chatToolsClose').height(34).width('100%').fontSize(12)
              .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0).onClick(() => { this.workspace = '' })
          }.width('100%').padding({ left: 20, right: 20 })
        }.width('100%').constraintSize({ maxHeight: 280 }).align(Alignment.Top)
      }
        }
      }.width('100%').id('chatControls').backgroundColor(AppTheme.paper)
      Divider().color(AppTheme.line).strokeWidth(1)

      if (this.loading) {
        Column() {
          LoadingProgress()
            .color(AppTheme.accent)
            .width(30)
            .height(30)
          Text('正在打开对话...')
            .fontSize(14)
            .fontColor(AppTheme.muted)
            .margin({ top: 12 })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.messages.length === 0) {
        Column() {
          Text('写下第一句')
            .fontSize(27)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.ink)
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
      } else {
        List({ scroller: this.listScroller, initialIndex: Math.max(0, this.messages.length - 1) }) {
          LazyForEach(
            this.messageDataSource,
            (item: ChatMessage, _index: number) => {
              ListItem() {
              MessageItem({
                message: item,
                userAvatar: this.userAvatar,
                assistantAvatar: this.assistantAvatar,
                bubbleTransparency: this.bubbleTransparency,
                showSystemPanel:this.showSystemPanel,
                busy: this.sending || this.mutating,
                canRegenerate: this.canRegenerateMessage(item),
                actionRequest: $actionRequest
              })
              }
            },
            // The timestamp changes whenever a message is edited. Including it
            // in the key forces LazyForEach to recreate the bubble instead of
            // reusing a component that still holds the old text.
            (item: ChatMessage, _index: number) => `${item.id}_${item.timestamp}`
          )
        }
        .layoutWeight(1)
        .height(0)
        .width('100%')
        .cachedCount(10, false)
        .backgroundColor(Color.Transparent)
      }

      if (this.statusMessage.length > 0) {
        Row() {
          Text(this.statusMessage)
            .id('chatStatus')
            .fontSize(12)
            .fontColor(this.statusMessage.startsWith('本轮未完成') || this.statusMessage.startsWith('消息未保存') ? '#B43E3E' : '#687386')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 5, bottom: 2 })
      }

      if (this.sending) {
        Row() {
          LoadingProgress()
            .color('#3B73F5')
            .width(18)
            .height(18)
          Text('正在处理本轮请求…')
            .fontSize(13)
            .fontColor(AppTheme.muted)
            .margin({ left: 8 })
            Button('停止生成', { type: ButtonType.Normal }).borderRadius(0).id('chatStop')
              .fontSize(12).fontColor(AppTheme.danger).backgroundColor(AppTheme.errorBubble)
              .height(30).margin({ left: 12 })
              .onClick(() => { this.stopGeneration() })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 5, bottom: 2 })
      }

      if (!this.loading && !this.sending && !this.canContinueCollaboration && this.messages.length > 0 &&
        this.messages[this.messages.length - 1].role === 'user') {
        Button('继续生成上一条回复', { type: ButtonType.Normal }).id('chatResumeReply')
          .height(36).fontSize(13).fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft)
          .enabled(!this.mutating && !this.switchingConnection)
          .onClick(() => this.resumeUnanswered())
      }
      if (!this.sending && this.canContinueCollaboration) {
        Button('继续协作', { type: ButtonType.Normal }).id('chatContinue').borderRadius(0)
          .fontSize(13).fontColor(AppTheme.accent).backgroundColor(AppTheme.accentSoft)
          .height(32).margin({ top: 4, bottom: 4 }).enabled(!this.mutating && !this.loading)
          .onClick(async () => { await this.sendMessage(undefined, undefined, true) })
      }

      Row() {
        Row() {
          TextArea({ text: this.draftText, placeholder: '写下对白或下一步行动', controller: this.inputController })
          .fontSize(16)
          .fontColor(AppTheme.ink)
          .placeholderColor(AppTheme.muted)
          .style(TextContentStyle.DEFAULT)
          .backgroundColor(AppTheme.surfaceMuted)
          .borderRadius(0)
          .minLines(1)
          // Bound the editor viewport, not the text paragraph. maxLines can
          // clip the paragraph on device, leaving nothing below it to scroll.
          .barState(BarState.Auto)
          .lineHeight(24)
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .onChange((value: string) => {
            // Keep the draft outside @State so every keystroke does not rebuild TextArea.
            this.draftText = value

            this.draftRevision++
          })
          .constraintSize({ minHeight: 48, maxHeight: 168, minWidth: 0, maxWidth: '100%' })
          .layoutWeight(1)
          .width('100%')
          .id('chatComposer')
          .onFocus(() => { this.workspace = ''; this.choosingConnection = false; this.choosingModel = false; this.chatToolsExpanded = false })
        }
        .layoutWeight(1)
        .constraintSize({ minWidth: 0, maxWidth: '100%' })
        .alignItems(VerticalAlign.Center)
        Text(this.sending ? '发送中' : '发送')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor(AppTheme.accentFill)
          .borderRadius(0)
          .height(48)
          .width(60)
          .textAlign(TextAlign.Center)
          .id('chatSend')
          .enabled(!this.sending && !this.mutating && !this.loading && !this.switchingConnection)
          .opacity(this.sending || this.mutating || this.loading || this.switchingConnection ? 0.55 : 1)
          .margin({ left: 6 })
          .onClick(async () => {
            await this.sendMessage()
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
      .alignItems(VerticalAlign.Bottom)
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .border({ width: { top: 1 }, color: AppTheme.line })
      .backgroundColor(AppTheme.surface)
    }
    .width('100%')
    .height('100%')
    .id('chatSurface')

    .backgroundColor(this.chatBackgroundColor || AppTheme.chatBackground)
    .backgroundImage(this.chatBackgroundImage.trim().length > 0 ? imageDisplaySource(this.chatBackgroundImage) : '')
    .backgroundImageSize(ImageSize.Cover)
    .backgroundImagePosition(Alignment.Center)
  }

  private toggleWorkspace(section: string): void {
    this.choosingConnection = false
    this.choosingModel = false
    // A tall tools panel and the keyboard must not compete for the editor's viewport.
    this.getUIContext().getFocusController().clearFocus()
    this.workspace = this.workspace === section ? '' : section
  }

  private currentReplyLabel(): string {
    try { return ReplyLengthRange.parse(this.replyMinChars, this.replyMaxChars).label() }
    catch (_) { return '范围待修正' }
  }

  private openImagePage(): void {
    const recent = this.messages.filter((message: ChatMessage): boolean => !message.isError).slice(-4)
    let prompt = 'Create an illustration matching the recent story scene, characters, environment, and current plot.\n'
    for (let index = 0; index < recent.length; index++) {
      prompt += `${recent[index].role === 'user' ? 'User' : 'Narrator'}: ${recent[index].content}\n`
    }
    if (this.draftText.trim().length > 0) { prompt += `Additional visual requirements: ${this.draftText.trim()}` }
    router.pushUrl({ url: 'pages/ImagePage', params: { prompt: prompt.substring(0, 6000), storyId: this.currentStoryId } })
  }

  private openImagePageForMessage(message: ChatMessage): void {
    let prompt = 'Create a scene illustration from the recent conversation.\n'
    prompt += `重点消息：${message.content}\n`
    const messageIndex = this.messages.findIndex((item: ChatMessage): boolean => item.id === message.id)
    const start = Math.max(0, messageIndex - 2)
    const end = Math.min(this.messages.length, messageIndex + 3)
    for (let index = start; index < end; index++) {
      if (this.messages[index].id !== message.id && !this.messages[index].isError) {
        prompt += (this.messages[index].role === 'user' ? 'User: ' : 'Narrator: ') + this.messages[index].content + '\n'
      }
    }
    router.pushUrl({ url: 'pages/ImagePage', params: { prompt: prompt.substring(0, 6000), storyId: this.currentStoryId } })
  }

  private async loadConversation(): Promise<void> {
    const routeParams = router.getParams() as ConversationRouteParams

    try {
      const store = await this.getStore()
      if (!routeParams?.conversationId) { await router.replaceUrl({ url: 'pages/HomePage' }); return }
      this.conversationId = routeParams.conversationId
      const conversation = await store.getConversation(this.conversationId)
      if (!conversation || conversation.deletedAt !== 0) { throw new Error('会话不存在或已删除') }
      this.title = conversation.title
      if (conversation.directChat) {
        await router.replaceUrl({ url: 'pages/HomePage', params: { directId: conversation.id } })
        return
      }
      this.currentStoryId = conversation.storyId
      this.conversationSetup = conversation.setup
      this.conversationPerspective = conversation.perspective
      await this.loadChatUiPreferences()
      this.replaceMessages(await store.getMessages(this.conversationId))
      await this.refreshPlaySaveStatus(store)
      await this.refreshAiConfig()
      const stories = await store.listStories(true)
      this.storyCardTitle = stories.find((story) => story.id === conversation.storyId)?.title ?? ''
    } catch (error) {
      this.statusMessage = '操作失败：' + String(error)
      return
    } finally {
      this.loading = false
      this.releaseStore()
    }
  }

  private async resumeUnanswered(): Promise<void> {
    const last = this.messages[this.messages.length - 1]
    if (last?.role === 'user' && !last.isError) { await this.sendMessage(last.content, last.id, false, true) }
  }

  private async sendMessage(revisedContent?: string, revisedMessageId?: number, continuing: boolean = false, resume: boolean = false): Promise<void> {
    const users = this.messages.filter((m: ChatMessage): boolean => m.role === 'user' && !m.isError)
    const content = (continuing ? users[users.length - 1]?.content ?? '' : revisedContent ?? this.draftText).trim()
    if (content.length === 0 || this.sending || this.mutating || this.loading || this.switchingConnection || this.savingPlotPacing || this.conversationId.length === 0) {
      return
    }
    // Acquire before the first await: repeat taps must never open a second turn.
    this.sending = true
    this.collaborationStopRequested = false
    this.statusMessage = '正在保存消息…'
    const submittedRevision = this.draftRevision
    const fromComposer = !continuing && revisedContent === undefined
    let inputSaved = false
    let memoryWarning = ''
    let runningControl: ConversationAiControl | undefined

    try {
      const store = await this.getStore()
      await this.loadChatUiPreferences()
      const currentConversation = await store.getConversation(this.conversationId)
      if (!currentConversation || currentConversation.deletedAt !== 0) { throw new Error('会话不存在或已删除') }
      if (currentConversation.directChat) { throw new Error('请在首页打开直聊') }
      const replyRange = ReplyLengthRange.parse(this.replyMinChars, this.replyMaxChars)
      // Validate the selected connection before withdrawing any existing branch.
      const connection = await requireAiConnectionConfig(getContext(this))
      const storedAgents = await store.listConversationAiAgents(this.conversationId)
      const aiAgents = storedAgents.filter((a: ConversationAiAgent): boolean => a.enabled)
      if (storedAgents.length > 0 && aiAgents.length === 0) { throw new Error('请至少启用一个 AI') }
      this.checkGenerationActive()
      if (resume || continuing) {
        // Resume never appends/edits a user bubble or consumes the composer draft.
      } else if (revisedMessageId !== undefined) {
        const edited = this.messages.find((m: ChatMessage) => m.id === revisedMessageId)
        if (edited === undefined || edited.role !== 'user') { throw new Error('待编辑的用户消息已不存在，请重新打开会话') }
        const visible = this.messages.filter((m: ChatMessage) => m.id > 0)
        const head = visible[visible.length - 1]
        if (visible.some((m: ChatMessage) => m.id > edited.id && m.role === 'user')) {
          const choice = await promptAction.showDialog({ title: '从这条消息重新生成？',
            message: '这条消息之后的回复和后续对话都会撤回。即使生成失败，后文也不能恢复。',
            buttons: [{ text: '取消', color: AppTheme.muted }, { text: '撤回并生成', color: AppTheme.danger }] })
          if (choice.index !== 1) { this.statusMessage = ''; return }
        }
        this.checkGenerationActive()
        await store.editMessageAndWithdraw(this.conversationId, revisedMessageId, content, edited.content, head.id)
      } else {
        await store.appendMessage(this.conversationId, new ChatMessage(content, 'user', Date.now()))
      }
      inputSaved = !continuing && !resume
      // A saved old bubble never consumes the independent composer draft.
      // Text entered while persistence was pending also belongs to the next turn.
      if (fromComposer && this.draftRevision === submittedRevision) {
        this.clearInputDraft()
        this.inputController.stopEditing()
      }
      this.replaceMessages(await store.getMessages(this.conversationId))
      if (resume) {
        const last = this.messages[this.messages.length - 1]
        if (!last || last.id !== revisedMessageId || last.role !== 'user' || last.isError || last.content !== revisedContent) {
          throw new Error('会话已更新，已重新载入')
        }
        inputSaved = true
      }
      this.checkGenerationActive()
      if (this.title === '新故事') {
        this.title = this.makeTitle(content)
        await store.renameConversation(this.conversationId, this.title)
      }
      const primaryAgent: ConversationAiAgent | undefined = aiAgents.length > 0 ? aiAgents[0] : undefined
      if (aiAgents.length > 1) { connection.model = primaryAgent?.model.trim() || connection.model }
      if (aiAgents.length > 1) {
        runningControl = await store.getConversationAiControl(this.conversationId)
        if (continuing) {
          if (!runningControl.canContinue(this.messages, aiAgents.length)) { throw new Error('原协作已结束或消息已改变，请发送新消息') }
        } else {
          const latestUsers = this.messages.filter((m: ChatMessage): boolean => m.role === 'user' && !m.isError)
          runningControl.begin(latestUsers[latestUsers.length - 1])
          await store.saveConversationAiControl(runningControl)
        }
      } else if (continuing) { throw new Error('当前不是多 AI 协作会话') }
      this.checkGenerationActive()
      const assistantStore = await store.getContextAssistant()
      const assistantSettings = await assistantStore.settings()
      const knowledgeSettings=await(await store.getKnowledgeSettings()).get(this.conversationId);this.knowledgeWarning=''
      const scenes = await store.getNarrativeScene()
      const managed = await scenes.isManaged(this.conversationId)
      // 所有游玩入口都整理实际聊天；整本小说作为世界书也必须积累独立游玩线。
      if (currentConversation !== undefined) {
        this.statusMessage = '正在整理故事…'
        await NovelImportCoordinator.getInstance(getContext(this)).ensureNovelEvidence(currentConversation.storyId)
        const automatic = await store.getAutomaticMemory()
        await automatic.ensureSource(this.conversationId)
        this.checkGenerationActive()
        const memorySettings = await (await store.getAutomaticMemorySettings()).settings()
        const memoryConnections = memorySettings.profileId ? await AiConnectionStore.get(getContext(this)).load() : undefined
        let memoryConfig: AiConfig | undefined
        try { memoryConfig = automaticMemoryOnSendConfig(memorySettings, connection, memoryConnections) }
        catch (_) { memoryWarning = '自动整理所选连接不可用，请在设置中重新选择；聊天原文已保留。' }
        this.checkGenerationActive()
        if (memoryConfig !== undefined) {
          memoryConfig.audit=(await store.getAiCalls()).bind(callContext(await (await store.getNarrativeMemory()).capture(this.conversationId)))
          this.activeMemoryProvider = new CloudAutoMemoryProvider(memoryConfig, undefined, memorySettings)
          const prepared = await automatic.prepare(this.conversationId, this.activeMemoryProvider, await this.getRagStore(),
            (_message: string) => { if (!this.collaborationStopRequested) { this.statusMessage = '正在整理故事…' } })
          this.activeMemoryProvider = undefined
          this.checkGenerationActive()
          memoryWarning = prepared.deferred ? prepared.warning || '部分剧情记忆稍后整理，可到游玩档案继续处理，聊天可以继续。' : ''
        }
        if (memoryWarning) { this.statusMessage = memoryWarning }
      }
      const narrativeMemory = await store.getNarrativeMemory()
      const runHead = managed ? await narrativeMemory.capture(this.conversationId) : undefined
      const latestInput = this.messages.filter((m: ChatMessage): boolean => m.role === 'user' && !m.isError).slice(-1)[0]
      const runInput = runHead === undefined || latestInput === undefined ? undefined : await narrativeMemory.messageDependency(this.conversationId, latestInput.id)
      let contextSelection: ContextSelection | undefined
      if (assistantSettings.enabled && managed && !knowledgeSettings.enabled) {
        this.statusMessage = '资料助手正在选择本轮相关资料…'
        this.activeContextAssistant = new ContextAssistantService(assistantStore,(await store.getAiCalls()).bind(callContext(await narrativeMemory.capture(this.conversationId))))
        contextSelection = await this.activeContextAssistant.select(this.conversationId, content, await AiConnectionStore.get(getContext(this)).load())
        this.activeContextAssistant = undefined
        this.checkGenerationActive()
        if(contextSelection?.local){memoryWarning=[memoryWarning,contextSelection.reason].filter((item)=>item.length>0).join('；')}
        else if(contextSelection?.fallbackUsed){memoryWarning=[memoryWarning,'主资料模型拒绝，已由备用模型完成资料选择'].filter((item)=>item.length>0).join('；')}
      }
      let packet: NarrativeContextPacket | undefined
      let ordinaryPacket: OrdinaryContextPacket | undefined
      let storyContext: string = ''
      if (managed && aiAgents.length <= 1) {
        this.statusMessage = '正在准备故事背景…'
        packet = await scenes.compile(this.conversationId, undefined, runInput, content, contextSelection, true)
        packet=await this.addKnowledgeToNarrative(store,packet,knowledgeSettings,connection)
        storyContext = packet.context
      } else if (!managed && currentConversation !== undefined && aiAgents.length<=1) {
        this.statusMessage = '正在准备故事背景…'
        ordinaryPacket = await this.buildOrdinaryTurn(store,content,connection)
        storyContext = ordinaryPacket.context
      }
      const vocabulary = await (await this.getStoryIndexStore()).listVocabularyTerms()
      let vocabularyContext = ''
      for (let vocabularyIndex = 0; vocabularyIndex < vocabulary.length; vocabularyIndex++) {
        vocabularyContext += `${vocabulary[vocabularyIndex].term}\n`
      }
      const writingProfile = await (await store.getWritingStyle()).get(this.conversationId)
      const sections = managed ? managedPromptSections(storyContext,
        currentConversation?.perspective ?? this.conversationPerspective, packet?.userId != null) :
        ordinaryPromptSections(storyContext, ordinaryPacket?.perspective ?? this.conversationPerspective, vocabularyContext,
          'god', '',
          ordinaryPacket?.setup ?? this.conversationSetup)
      const config: AiConfig = {
        apiKey: connection.apiKey,
        baseUrl: connection.baseUrl,
        model: connection.model,
        connectionOptions: replyOutputConnectionOptions(connection.connectionOptions,this.replyOutputTokens),
        writingStyle: compileWritingStyle(writingProfile),
        dialogueRewrite:this.dialogueRewrite,
        modelContexts:connection.modelContexts,onContextWindow:connection.onContextWindow,
        requestScope: 'conversation-reply',
        audit:(await store.getAiCalls()).bind(packet!==undefined?narrativeCallContext(packet):ordinaryPacket!==undefined?ordinaryCallContext(ordinaryPacket):callContext(await narrativeMemory.capture(this.conversationId))),
        systemPanel:this.showSystemPanel,
        systemPrompt: sections.map((section) => section.content).join(''), systemPromptSections: sections, recurringExpressionNote: true,
        maxTokens: DEFAULT_REPLY_OUTPUT_TOKENS,
        replyRange: replyRange
      }
      this.checkGenerationActive()
      if (aiAgents.length > 1) {
        if (runningControl === undefined) { throw new Error('协作检查点未准备好') }
        const control = runningControl
        let plotWriterAssigned = control.currentRound > 0 || control.nextReply > 0
        const prepareTurn = async (agent: ConversationAiAgent): Promise<CollaborationTurn> => {
          if (!managed) {
            ordinaryPacket = await this.buildOrdinaryTurn(store,content,config)
            const role = agent.roleName.trim() || `AI ${agent.slotIndex + 1}`
            const roleSections = ordinaryPromptSections(ordinaryPacket.context, ordinaryPacket.perspective,
              vocabularyContext, ordinaryPacket.personaType, ordinaryPacket.personaName, ordinaryPacket.setup)
            roleSections.push(new ReplyPromptSection('发言身份', `\n本次发言身份：${role}。`))
            const ordinaryConfig: AiConfig = {
              apiKey: config.apiKey, baseUrl: config.baseUrl, model: agent.model.trim() || config.model, connectionOptions: config.connectionOptions,
              systemPrompt: roleSections.map((section) => section.content).join(''), systemPromptSections: roleSections, recurringExpressionNote: true,
              maxTokens: config.maxTokens, replyRange: config.replyRange, writingStyle: config.writingStyle,dialogueRewrite:config.dialogueRewrite,systemPanel:config.systemPanel,modelContexts:config.modelContexts,onContextWindow:config.onContextWindow
              ,audit:(await store.getAiCalls()).bind(ordinaryCallContext(ordinaryPacket)),requestScope:'conversation-reply'
            }
            const writerConfig = worldbookConfig(ordinaryPacket,ordinaryConfig,role,vocabularyContext)
            if (!plotWriterAssigned) { writerConfig.plotBeat = await this.preparePlotBeat(store, ordinaryPacket) }
            plotWriterAssigned = true
            return new CollaborationTurn(writerConfig, worldbookMessages(ordinaryPacket), ordinaryPacket.token)
          }
          let rolePacket = await scenes.compile(this.conversationId, agent.slotIndex, runInput, content, contextSelection, true)
          rolePacket=await this.addKnowledgeToNarrative(store,rolePacket,knowledgeSettings,config)
          const roleConfig = buildNarrativeRequestConfig(rolePacket, config, agent.model, currentConversation?.perspective ?? this.conversationPerspective)
          roleConfig.audit=(await store.getAiCalls()).bind(narrativeCallContext(rolePacket))
          if (!plotWriterAssigned) { roleConfig.plotBeat = await this.preparePlotBeat(store) }
          plotWriterAssigned = true
          return new CollaborationTurn(roleConfig, this.roleMessages(rolePacket, content), rolePacket.token)
        }
        const result = await this.collaborationCoordinator.run(aiAgents, control, this.messages, config, async (reply: ChatMessage, progress: ConversationAiControl, token?: NarrativeBranchToken,drafts?:ReplyDraft[], plot?: PlotCheckpoint): Promise<void> => {
          this.checkGenerationActive()
          await store.appendCollaborationMessage(this.conversationId, reply, progress, token, managed ? 0 : ordinaryPacket?.runId ?? 0,drafts,plot)
          this.replaceMessages([...this.messages, reply])
        }, prepareTurn)
        this.replaceMessages(await store.getMessages(this.conversationId))
        this.statusMessage = result
        if (memoryWarning) { this.statusMessage += ` · ${memoryWarning}` }
      } else {
        const writerConfig = packet !== undefined ?
          buildNarrativeRequestConfig(packet, config, '', currentConversation?.perspective ?? this.conversationPerspective) :
          ordinaryPacket !== undefined ? worldbookConfig(ordinaryPacket,config,'',vocabularyContext) : config
        writerConfig.plotBeat = await this.preparePlotBeat(store, ordinaryPacket)
        this.checkGenerationActive()
        const client = new AiClient(writerConfig)
        this.activeClient = client
        this.statusMessage = '正在回复…'
        const requestMessages = packet !== undefined ? buildNarrativeRequestMessages(packet, content) :
          ordinaryPacket !== undefined ? worldbookMessages(ordinaryPacket) : []
        if (!requestMessages.length) { throw new Error('会话资料读取失败，请重新进入') }
        const completion: AiCompletionResult = await client.complete(requestMessages)
        this.checkGenerationActive()
        const assistantMessage = new ChatMessage(completion.content, 'assistant', Date.now(), undefined, false, completion.reasoning)
        if (primaryAgent !== undefined) {
          assistantMessage.agentSlot = primaryAgent.slotIndex; assistantMessage.agentName = primaryAgent.roleName
          assistantMessage.agentAvatar = primaryAgent.avatarUri; assistantMessage.agentColor = primaryAgent.bubbleColor
          assistantMessage.agentModel = config.model
        }
        if (packet !== undefined) {
          await store.appendMessageIfCurrent(packet.token, assistantMessage, 0, completion.replyDrafts, completion.plotCheckpoint)
        } else if (ordinaryPacket !== undefined) {
          await store.appendMessageIfCurrent(ordinaryPacket.token, assistantMessage, ordinaryPacket.runId, completion.replyDrafts, completion.plotCheckpoint)
        } else {
          await store.appendMessage(this.conversationId, assistantMessage)
        }
        this.replaceMessages([...this.messages, assistantMessage])
        this.statusMessage = completion.partial
          ? `已保存服务返回的部分正文；流式连接未正常结束${completion.streamError ? `（${completion.streamError}）` : ''}，可编辑后继续。`
          : completion.finishReason === 'length' ? '回复达到模型输出上限，可继续对话。' : ''
        if(memoryWarning){this.statusMessage=[this.statusMessage,memoryWarning].filter((item)=>item.length>0).join(' · ')}
        if(completion.auditWarning){this.statusMessage=[this.statusMessage,completion.auditWarning].filter((item)=>item.length>0).join(' · ')}
        if(completion.dialogueNote){this.statusMessage=[this.statusMessage,completion.dialogueNote].filter((item)=>item.length>0).join(' · ')}
        if(completion.contextNote){this.statusMessage=[this.statusMessage,completion.contextNote].filter((item)=>item.length>0).join(' · ')}
      }
      if(this.knowledgeWarning){this.statusMessage=[this.statusMessage,this.knowledgeWarning].filter((item)=>item.length>0).join(' · ')}
    } catch (error) {
      const errorMessage = error instanceof Error ? error.message : String(error)
      if (inputSaved && !this.collaborationStopRequested) {
        const failedMessage = new ChatMessage('请求失败：' + errorMessage, 'assistant', Date.now(), undefined, true)
        try {
          const store = await this.getStore()
          await store.appendMessage(this.conversationId, failedMessage)
          this.replaceMessages(await store.getMessages(this.conversationId))
        } catch (_) { console.error('请求失败提示未能保存，未显示未落库气泡') }
      }
      this.statusMessage = this.collaborationStopRequested ? '本轮已停止，已保存的消息保留' :
        `${continuing ? '继续协作未完成' : inputSaved ? '本轮未完成' : resume ? '上一条消息已保留' : '消息未保存，原文仍保留'}：${errorMessage}`
    } finally {
      this.activeClient = undefined; this.activeMemoryProvider = undefined; this.activeContextAssistant = undefined; this.activeWorldbookDirector=undefined
      this.activeKnowledge=undefined
      if (runningControl !== undefined) {
        if (this.collaborationStopRequested) { runningControl.stopped = true }
        try { await (await this.getStore()).finishCollaboration(runningControl) } catch (_) { console.error('协作结束状态未能保存') }
      }
      this.sending = false
      if (this.disposed) { this.releaseStore() }
      else {
        try { await this.refreshPlaySaveStatus(await this.getStore()) } catch (_) { }
        await this.refreshCollaborationAvailability()
      }
    }
  }

  private async refreshPlaySaveStatus(store: ConversationStore): Promise<void> {

    const checkpoint = await (await store.getNarrativeMemory()).latestPlayCheckpoint(this.conversationId)
    const userCount = this.messages.filter((message: ChatMessage) => message.role === 'user' && !message.isError).length
    const saved = `本会话消息已保存 · 你的发言 ${userCount} 条`
    if (checkpoint === undefined) {
      this.playSaveLabel = saved
      return
    }
    const time = checkpoint.storyTime === null ? '剧情时间未确认' : `剧情时间 ${checkpoint.storyTime}`
    // branchVersion is an internal write revision, including each extracted attribute.
    // It is neither a count of plot branches nor a count of user turns.
    this.playSaveLabel = `${saved} · ${time}`
  }

  private async getStore(): Promise<ConversationStore> {
    if (this.conversationStore === undefined) {
      this.conversationStore = new ConversationStore(getContext(this))
      await this.conversationStore.init()
    }
    return this.conversationStore
  }

  private roleMessages(packet: NarrativeContextPacket, content: string): ChatCompletionMessage[] {
    return buildNarrativeRequestMessages(packet, content)
  }

  private replaceMessages(messages: ChatMessage[]): void {
    this.messages = messages
    this.messageDataSource.setMessages(messages)
    this.scrollToLatest()
  }

  private clearInputDraft(): void {
    const currentLength = this.draftText.length
    if (currentLength > 0) {
      try {
        this.inputController.setTextSelection(0, currentLength)
        this.inputController.deleteText({ start: 0, end: currentLength })
      } catch (_) {
        // Rebuild the keyed editor when the native controller is not focused.
      }
    }
    this.draftText = ''

    this.selectedChoiceText = ''
    this.draftRevision++
  }

  private scrollToLatest(): void {
    if (this.messages.length === 0) {
      return
    }
    const lastIndex = this.messages.length - 1
    setTimeout(() => {
      try {
        this.listScroller.scrollToIndex(lastIndex, false, ScrollAlign.END)
      } catch (_) {
        }
    }, 0)
  }

  private async getStoryIndexStore(): Promise<StoryIndexStore> {
    if (this.storyIndexStore === undefined) {
      this.storyIndexStore = new StoryIndexStore(getContext(this))
      await this.storyIndexStore.init()
    }
    return this.storyIndexStore
  }

  private async getRagStore(): Promise<RagStore> {
    if (this.ragStore === undefined) {
      this.ragStore = new RagStore(getContext(this))
      await this.ragStore.init()
    }
    return this.ragStore
  }

  private async refreshAiConfig(): Promise<void> {
    if (this.conversationId.length === 0) { return }
    try {
      await this.refreshConnections()
      const agents = (await (await this.getStore()).listConversationAiAgents(this.conversationId)).filter((a: ConversationAiAgent): boolean => a.enabled)
      this.aiAgentCount = agents.length > 0 ? agents.length : 1
      this.primaryAiRole = agents.length > 0 ? agents[0].roleName : ''
      await this.refreshCollaborationAvailability()
      const cast = await (await (await this.getStore()).getCast()).list(this.conversationId)
      this.castSummary = cast.length ? `会话人物 · ${cast.map((c: ConversationCastCard) => c.name).join('、')}` : '尚未关联人物'
    } catch (error) {
      console.error('AI configuration refresh failed', error)
      this.aiAgentCount = 1
      this.primaryAiRole = ''
    }
  }

  private async refreshConnections(): Promise<void> {
    try {
      const doc = await AiConnectionStore.get(getContext(this)).load()
      this.connectionProfiles = doc.profiles; this.activeConnectionId = doc.activeId
      this.credentials = doc.credentials
      this.choosingConnection = false
    } catch (_) { this.statusMessage = 'AI 连接读取失败，请在全局设置中重试' }
  }

  private async switchConnection(index: number): Promise<void> {
    if (this.sending || this.mutating || this.switchingConnection || this.loading) { return }
    const profile = this.connectionProfiles[index]
    if (profile === undefined) { return }
    this.switchingConnection = true
    try {
      const doc = await AiConnectionStore.get(getContext(this)).activate(profile.id)
      this.connectionProfiles = doc.profiles; this.activeConnectionId = doc.activeId
      this.credentials = doc.credentials
      this.choosingConnection = false
      this.statusMessage = `已切换到 ${profile.name}，下次生成生效${this.aiAgentCount > 1 ? '；多 AI 分工仍使用各自指定的模型' : ''}`
    } catch (_) { this.statusMessage = '连接切换失败，请重试' }
    finally { this.switchingConnection = false }
  }

  private openModelPicker(): void {
    this.getUIContext().getFocusController().clearFocus()
    this.workspace = ''; this.choosingConnection = false; this.choosingModel = !this.choosingModel; this.modelQuery = ''
    const profile = this.connectionProfiles.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)
    const account = this.credentials.find((item: AiCredential) => item.id === profile?.credentialId)
    this.accountModels = account === undefined ? [] : aiModelsForAccount(account, this.connectionProfiles)
    if (!this.accountModels.length && profile !== undefined) { this.accountModels = [profile.model] }
  }

  private async refreshAccountModels(): Promise<void> {
    if (this.switchingConnection || this.sending) { return }
    const profile = this.connectionProfiles.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)
    const account = this.credentials.find((item: AiCredential) => item.id === profile?.credentialId)
    if (account === undefined) { return }
    this.switchingConnection = true
    try {
      const models = await fetchAiModels(account.baseUrl, account.apiKey)
      const doc = await AiConnectionStore.get(getContext(this)).rememberModels(account.id, account.baseUrl, account.apiKey, models)
      this.credentials = doc.credentials; this.accountModels = models; this.statusMessage = ''
    } catch (error) { this.statusMessage = String(error) } finally { this.switchingConnection = false }
  }

  private async switchModel(model: string): Promise<void> {
    if (this.switchingConnection || this.sending || this.mutating || this.loading) { return }
    this.switchingConnection = true
    try {
      const doc = await AiConnectionStore.get(getContext(this)).selectModel(this.activeConnectionId, model)
      this.connectionProfiles = doc.profiles; this.credentials = doc.credentials; this.activeConnectionId = doc.activeId
      this.choosingModel = false; this.statusMessage = `已切换模型：${model}${this.aiAgentCount > 1 ? '；AI 分工中指定的模型保持各自设置' : ''}`
    } catch (error) { this.statusMessage = String(error) } finally { this.switchingConnection = false }
  }

  private async refreshCollaborationAvailability(): Promise<void> {
    try {
      const store = await this.getStore()
      const agents = (await store.listConversationAiAgents(this.conversationId)).filter((a: ConversationAiAgent): boolean => a.enabled)
      const control = await store.getConversationAiControl(this.conversationId)
      this.canContinueCollaboration = agents.length > 1 && control.canContinue(await store.getMessages(this.conversationId), agents.length)
    } catch (_) { this.canContinueCollaboration = false }
  }

  private openAiConfig(): void {
    router.pushUrl({ url: 'pages/ConversationAiConfigPage', params: { conversationId: this.conversationId } })
  }

  private makeTitle(content: string): string {
    if (content.length <= 14) {
      return content
    }
    return `${content.substring(0, 14)}...`
  }

  private async addKnowledgeToNarrative(store:ConversationStore,packet:NarrativeContextPacket,settings:KnowledgeLoopSettings,writer:AiConfig):Promise<NarrativeContextPacket>{
    if(!settings.enabled){return packet}
    const service=new KnowledgeTurnService(store,writer,await AiConnectionStore.get(getContext(this)).load());this.activeKnowledge=service
    this.statusMessage='正在按需查阅当前场景资料…'
    try{const result=await service.narrative(packet,settings);this.knowledgeWarning=service.warning;this.checkGenerationActive();return result}finally{this.activeKnowledge=undefined}
  }
  private async buildOrdinaryTurn(store:ConversationStore,content:string,writer?:AiConfig):Promise<OrdinaryContextPacket>{
    const settings=await(await store.getKnowledgeSettings()).get(this.conversationId)
    if(settings.enabled){
      const service=new KnowledgeTurnService(store,writer??await requireAiConnectionConfig(getContext(this)),await AiConnectionStore.get(getContext(this)).load());this.activeKnowledge=service
      this.statusMessage='正在按需查阅本轮资料…'
      try{
        const packet=await service.ordinary(this.conversationId,content,settings,async()=>
          await new StoryContextBuilder(await this.getStoryIndexStore(),await this.getRagStore()).buildOrdinary(await store.getNovelProgress(),this.conversationId,content,new LocalKnowledgeFallback()))
        this.knowledgeWarning=service.warning;this.checkGenerationActive();return packet
      }finally{this.activeKnowledge=undefined}
    }
    this.activeWorldbookDirector=new WorldbookDirector(await store.getContextAssistant(),await AiConnectionStore.get(getContext(this)).load(),undefined,undefined,
      ()=>{if(!this.collaborationStopRequested){this.statusMessage='资料助手正在选择本轮相关资料…'}},
      (await store.getAiCalls()).bind(callContext(await (await store.getNarrativeMemory()).capture(this.conversationId))))
    const packet=await new StoryContextBuilder(await this.getStoryIndexStore(),await this.getRagStore())
      .buildOrdinary(await store.getNovelProgress(),this.conversationId,content,this.activeWorldbookDirector)
    this.activeWorldbookDirector=undefined;this.checkGenerationActive();return packet
  }

  private async loadChatUiPreferences(): Promise<void> {
    const pref = await preferences.getPreferences(getContext(this), 'ChatUi')
    const appearance = await (await (await this.getStore()).getAppearance()).get(this.conversationId)
    this.userAvatar = appearance.userAvatar
    this.assistantAvatar = appearance.assistantAvatar
    this.chatBackgroundColor = appearance.backgroundColor
    this.chatBackgroundImage = appearance.backgroundImage
    this.bubbleTransparency = appearance.bubbleTransparency
    await this.loadSystemPanelPreference()
    const plot = await (await (await this.getStore()).getPlotPacing()).get(this.conversationId)
    this.plotPacingEnabled = plot.enabled
    this.plotPacingSeed = plot.seed
    this.replyLength = await pref.get('reply_length', 'medium') as string
    this.replyMinChars = await pref.get('reply_min_chars', '600') as string
    this.replyMaxChars = await pref.get('reply_max_chars', '1200') as string
    this.replyOutputTokens = await pref.get('reply_output_tokens', '16384') as string
    this.dialogueRewrite=await pref.get('dialogue_rewrite',true) as boolean
  }
  private async preparePlotBeat(store: ConversationStore, packet?: OrdinaryContextPacket): Promise<PlotBeat | undefined> {
    if (!this.plotPacingEnabled) { return undefined }
    try {
      const pacing = await store.getPlotPacing()
      const settings = await pacing.get(this.conversationId)
      const referenceIds = new Set<number>()
      for (const previous of packet?.worldTasks ?? []) {
        if (previous.task === 'answer' || previous.task === 'hypothesis') { referenceIds.add(previous.messageId) }
      }
      return nextPlotBeat(settings, this.conversationId, this.messages, await pacing.recent(this.conversationId),
        packet?.worldTurn?.task ?? 'story', referenceIds)
    } catch (_) {
      return undefined
    }
  }

  private async updatePlotPacing(reseed: boolean): Promise<void> {
    if (this.loading || this.sending || this.mutating || this.savingPlotPacing || !this.conversationId) { return }
    this.savingPlotPacing = true
    try {
      const id = this.conversationId
      const pacing = await (await this.getStore()).getPlotPacing()
      const saved = await pacing.get(id)
      const enabled = reseed ? saved.enabled : !saved.enabled
      let seed = saved.seed
      if (reseed || (enabled && seed === 0)) {
        seed = (seed + 1 + Math.floor(Math.random() * 4294967294)) % 4294967295 || 4294967295
      }
      await pacing.save(id, enabled, seed)
      if (id === this.conversationId) {
        this.plotPacingEnabled = enabled
        this.plotPacingSeed = seed
      }
    } catch (_) {
      this.statusMessage = '随机剧情设置未保存，请重试'
    } finally {
      this.savingPlotPacing = false
    }
  }

  private async loadSystemPanelPreference():Promise<void>{

    const saved=await(await(await this.getStore()).getSystemPanel()).get(this.conversationId)
    this.showSystemPanel=conversationSystemPanelEnabled(saved,this.messages.filter((message)=>message.role==='assistant'&&!message.isError).slice(-8).map((message)=>message.content))
  }
  private async toggleSystemPanel():Promise<void>{
    if(this.loading||this.sending||this.mutating||this.savingSystemPanel){return};this.savingSystemPanel=true
    try{
      const enabled=!this.showSystemPanel
      await(await(await this.getStore()).getSystemPanel()).save(this.conversationId,enabled)
      this.showSystemPanel=enabled
      this.statusMessage=enabled?'系统面板已开启，后续回复附带面板；已有回复不会重新请求':'系统面板已关闭，仅影响本会话'
    }catch(_){this.statusMessage='系统面板设置未保存，请重试'}finally{this.savingSystemPanel=false}
  }

  private perspectiveShort(): string {
    if (this.conversationPerspective === 'first') return '\u4e00'
    if (this.conversationPerspective === 'second') return '\u4e8c'
    return '\u4e09'
  }

  private chatContextLabel(): string {

    const world = this.storyCardTitle.length > 0 ? '故事 · ' + this.storyCardTitle : '独立会话'
    const aiRole = this.primaryAiRole.trim().length > 0 ? ' · AI：' + this.primaryAiRole.trim() : ''
    return world + ' · 第' + this.perspectiveShort() + '人称' + aiRole
  }

  private async cyclePerspective(): Promise<void> {
    const next: 'first' | 'second' | 'third' = this.conversationPerspective === 'first' ? 'second' : this.conversationPerspective === 'second' ? 'third' : 'first'
    try {
      const store = await this.getStore()
      await store.updatePerspective(this.conversationId, next)
      this.conversationPerspective = next
      this.statusMessage = '叙述偏好已保存'
    } catch (error) {
      this.statusMessage = '操作失败：' + String(error)
    }
  }

  private async handleActionRequest(): Promise<void> {
    if (this.sending || this.mutating || this.loading) { return }
    // Persisted messages use positive IDs. Pending replies use negative IDs;
    // their real database ID is carried by ChatMessage.pendingId.
    if (!this.actionRequest.action) { return }
    let message: ChatMessage | undefined
    for (let index = 0; index < this.messages.length; index++) {
      if (this.messages[index].id === this.actionRequest.messageId) { message = this.messages[index]; break }
    }
    if (message === undefined) { return }
    if (message.legacyGenerated) {
      if (this.actionRequest.action === 'discardPending') { await this.deleteMessage(message) }
      return
    }
    if(this.actionRequest.action==='chooseOption' && message.role==='assistant' && !message.isError){
      this.fillChoiceDraft(this.actionRequest.content);return
    }
    if (this.actionRequest.action === 'saveEdit') { this.saveEditedMessage(message, this.actionRequest.content) }
    if (this.actionRequest.action === 'delete') { this.deleteMessage(message) }
    if (this.actionRequest.action === 'rollback') { this.rollbackTo(message) }
    if (this.actionRequest.action === 'regenerate') { this.regenerate(message) }
    if (this.actionRequest.action === 'speak') { this.speakMessage(message) }
    if (this.actionRequest.action === 'image') { this.openImagePageForMessage(message) }
    if (this.actionRequest.action === 'replyDrafts' && message.role === 'assistant' && !message.isError) {
      this.returningFromProseTools=true
      router.pushUrl({ url: 'pages/ReplyDraftsPage', params: { conversationId: this.conversationId, messageId: message.id } })
        .catch(() => { this.returningFromProseTools=false;this.statusMessage = '生成原稿页面打开失败' })
    }
    if (this.actionRequest.action === 'proseTools' && message.role === 'assistant' && !message.isError) {
      this.returningFromProseTools = true
      router.pushUrl({ url: 'pages/ProseToolsPage', params: { conversationId: this.conversationId, messageId: message.id } })
        .catch(() => { this.returningFromProseTools = false; this.statusMessage = '文字整理页面打开失败' })
    }
  }

  private fillChoiceDraft(choice:string):void {
    const current=this.draftText;const next=choiceComposerDraft(current,choice,this.selectedChoiceText)
    try{
      if(next!==current){
        if(current.length){this.inputController.deleteText({start:0,end:current.length})}
        this.inputController.addText(next,{offset:0})
        this.draftText=next;this.draftRevision++
      }
      this.selectedChoiceText=choice.trim();this.inputController.caretPosition(next.length)
      this.getUIContext().getFocusController().requestFocus('chatComposer')
    }catch(_){this.statusMessage='选项填入失败，请重试；选项未发送'}
  }

  private async refreshAfterProseTools(): Promise<void> {
    this.mutating = true
    try { await this.afterHistoryChange(await this.getStore(), '') }
    catch (_) { this.statusMessage = '正文回读失败，请重新打开会话' }
    finally { this.mutating = false }
  }

  private canRegenerateMessage(message: ChatMessage): boolean {
    let earlierUser = false
    for (const item of this.messages) {
      if (item.id === message.id) { return earlierUser }
      if (item.role === 'user') { earlierUser = true }
    }
    return false
  }

  private async speakMessage(message: ChatMessage): Promise<void> {
    try {
      await SpeechService.speak(message.content, getContext(this), (status: string) => { this.statusMessage = status })
    } catch (error) {
      this.statusMessage = '操作失败：' + String(error)
    }
  }

  private async afterHistoryChange(store: ConversationStore, status: string, refreshed?: ChatMessage[]): Promise<void> {
    try { this.replaceMessages(refreshed ?? await store.getMessages(this.conversationId)) }
    catch (_) { this.statusMessage = status + '，页面刷新失败，请重新进入会话'; return }
    await this.refreshCollaborationAvailability()
    try { await this.refreshPlaySaveStatus(store) }
    catch (_) { this.playSaveLabel = '存档状态读取失败，请重新进入会话' }
    this.statusMessage = status
  }

  private async deleteMessage(message: ChatMessage): Promise<void> {
    if (this.sending || this.mutating || this.loading) { return }
    this.mutating = true
    try {
      const store = await this.getStore()
      if (message.legacyGenerated) {
        await store.discardPendingWorldbookReply(message.pendingId, this.conversationId)
      } else {
        await store.deleteMessage(this.conversationId, message.id)
      }
      await this.afterHistoryChange(store, '消息已删除')
    } catch (error) { this.statusMessage = '操作失败：' + String(error) }
    finally { this.mutating = false }
  }

  private async saveEditedMessage(message: ChatMessage, content: string): Promise<void> {
    const value = content.trim()
    if (value.length === 0 || this.sending || this.mutating || this.loading) { return }
    if (message.role === 'user') {
      await this.sendMessage(value, message.id)
      return
    }
    this.mutating = true
    try {
      const store = await this.getStore()
      await store.updateMessageContent(this.conversationId, message.id, value, message.content)
      const refreshed = await store.getMessages(this.conversationId)
      let saved: ChatMessage | undefined
      for (let index = 0; index < refreshed.length; index++) {
        if (refreshed[index].id === message.id) {
          saved = refreshed[index]
          break
        }
      }
      if (saved === undefined || saved.content !== value) {
        throw new Error('气泡内容未从数据库恢复，保存未完成')
      }
      await this.afterHistoryChange(store, 'AI 回复已保存', refreshed)
    } catch (error) {
      this.statusMessage = '操作失败：' + String(error)
    } finally { this.mutating = false }
  }

  private async rollbackTo(message: ChatMessage): Promise<void> {
    if (this.sending || this.mutating || this.loading) { return }
    this.mutating = true
    try {
      const store = await this.getStore()
      await store.deleteMessagesFrom(this.conversationId, message.id)
      await this.afterHistoryChange(store, '已回退到上一条消息')
    } catch (error) { this.statusMessage = '操作失败：' + String(error) }
    finally { this.mutating = false }
  }

  private async regenerate(message: ChatMessage): Promise<void> {
    if (this.sending || this.mutating || this.loading) { return }
    let previous: ChatMessage | undefined
    for (let index = 0; index < this.messages.length; index++) {
      if (this.messages[index].id === message.id) { break }
      if (this.messages[index].role === 'user') { previous = this.messages[index] }
    }
    if (previous === undefined || previous.role !== 'user') {
      this.statusMessage = '找不到可重新生成的用户消息'
      return
    }
    await this.saveEditedMessage(previous,previous.content)
  }
}
