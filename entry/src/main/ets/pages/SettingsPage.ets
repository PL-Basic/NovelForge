import { router } from '@kit.ArkUI'
import { preferences } from '@kit.ArkData'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { ApiKeyStore } from '../service/ApiKeyStore'
import { ReplyLengthRange } from '../service/ReplyLengthPolicy'
import { REPLY_OUTPUT_TOKEN_PRESETS, parseReplyOutputTokens, replyOutputBudgetLabel } from '../service/ReplyOutputBudget'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { CharacterCardImport } from '../service/CharacterCardImport'
import { ImageApiConfig, imageEndpoint, imageProtocol } from '../service/ImageProtocol'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { GROK_MODEL_CHOICES, isGrokEndpoint } from '../service/GrokApi'
import { AiCredential, AiConnectionDocument, AiConnectionProfile, AiProviderPreset, activeAiConnection, aiProviderPresets, aiAccountRoot, aiModelsForAccount } from '../service/AiConnectionProfiles'
import { AiConnectionOptions, copyAiOptions } from '../service/AiConnectionOptions'
import { fetchAiModelCatalog,AiModelCatalogEntry } from '../service/AiModelCatalog'
import { imageDisplaySource } from '../service/ImageDisplay'
import { AppearanceMode, appearanceMode, applyAppearanceMode } from '../service/AppearanceSettings'
import { ConversationStore } from '../service/ConversationStore'
import { ConversationAppearance } from '../model/ConversationAppearance'
import { AiModelContextPolicy,normalizedModelContext,parseModelContextWindow,aiContextEndpoint,applyModelContext } from '../service/AiModelContext'

interface SettingsRouteParams { section?: string; conversationId?: string }

@Entry
@Component
struct SettingsPage {
  @State section: string = '';
  @State appearanceConversationId: string = '';
  @State saving: boolean = false;
  @State preferencesLoaded: boolean = false;
  @State api: string = '';
  @State url: string = '';
  @State connections: AiConnectionProfile[] = [];
  @State credentials: AiCredential[] = [];
  @State credentialId: string = '';
  @State connectionId: string = '';
  @State connectionName: string = '';
  @State connectionProvider: string = 'custom';
  @State connectionOptions: AiConnectionOptions = new AiConnectionOptions();
  @State advancedOptions: boolean = false;
  @State chatView: string = 'list';
  @State activeConnectionId: string = '';
  private editorOriginal: string = '';
  @State namingConnection: boolean = false;
  @State confirmDeleting: boolean = false;
  @State connectionsLoaded: boolean = false;
  @State discoveredModels: SelectOption[] = [];
  @State model: string = 'deepseek-chat';
  @State imageApi: string = '';
  @State imageUrl: string = '';
  @State imageModel: string = 'dall-e-3';
  @State imageProtocolValue: string = 'images';
  private imageProtocols: SelectOption[] = [{ value: 'OpenAI Images 兼容' }, { value: 'Gemini 原生生图' }];
  @State userAvatar: string = '';
  @State assistantAvatar: string = '';
  @State chatBgColor: string = '';
  @State chatBgImage: string = '';
  @State bubbleTransparency: number = 0;
  @State colorMode: AppearanceMode = 'system';
  @StorageLink('appearanceRevision') appearanceRevision: number = 0;
  @State replyLength: string = 'medium';
  @State replyLengthIndex: number = 1;
  @State replyMinChars: string = '600';
  @State replyMaxChars: string = '1200';
  @State replyOutputTokens: string = '16384';
  @State dialogueRewrite:boolean=true
  private modelContextPolicies:AiModelContextPolicy[]=[]
  private modelCatalog:AiModelCatalogEntry[]=[]
  @State replyOutputPreset: number = 4;
  private replyLengthOptions: SelectOption[] = [
    { value: '短：约 300～600 字' },
    { value: '中：约 600～1200 字' },
    { value: '长：约 1000～1800 字' }
  ];
  @State status: string = '';

  aboutToAppear(): void {
    const params = router.getParams() as SettingsRouteParams
    this.appearanceConversationId = params?.conversationId ?? ''
    if (params?.section !== undefined && ['chat', 'image', 'appearance', 'theme', 'reply'].indexOf(params.section) >= 0) { this.section = params.section }
    this.loadPreferences();
  }

  onPageShow(): void {
    if (this.connectionsLoaded && this.chatView !== 'editor') { this.loadPreferences() }
  }

  async loadPreferences(): Promise<void>{
    try {
      try {
        this.showConnectionDocument(await AiConnectionStore.get(getContext(this)).load());
        this.connectionsLoaded = true;
      } catch (error) {
        this.status = `连接读取失败，请重新打开设置后重试（${String(error)}）`;
      }
      const imagePref = await preferences.getPreferences(getContext(this), 'ImageApi');
      try {
        this.imageApi = await ApiKeyStore.read(getContext(this), 'ImageApi');
      } catch (error) {
        this.imageApi = '';
        this.status = `生图 Key 读取失败，请重新输入（${String(error)}）`;
      }
      this.imageUrl = await imagePref.get('base_url', '') as string;
      this.imageModel = await imagePref.get('model', 'dall-e-3') as string;
      this.imageProtocolValue = await imagePref.get('protocol', 'images') as string;
      const uiPref = await preferences.getPreferences(getContext(this), 'ChatUi');
      if (this.appearanceConversationId) {
        const store = new ConversationStore(getContext(this))
        try {
          const appearance = await (await store.getAppearance()).get(this.appearanceConversationId)
          this.userAvatar = appearance.userAvatar; this.assistantAvatar = appearance.assistantAvatar
          this.chatBgColor = appearance.backgroundColor; this.chatBgImage = appearance.backgroundImage
          this.bubbleTransparency = appearance.bubbleTransparency
        } finally { await store.close() }
      }
      this.colorMode = appearanceMode(await uiPref.get('color_mode', 'system') as string);
      this.replyLength = await uiPref.get('reply_length', 'medium') as string;
      this.replyMinChars = await uiPref.get('reply_min_chars', '600') as string;
      this.replyMaxChars = await uiPref.get('reply_max_chars', '1200') as string;
      this.replyOutputTokens = await uiPref.get('reply_output_tokens', '16384') as string;
      this.dialogueRewrite=await uiPref.get('dialogue_rewrite',true) as boolean
      const outputIndex=REPLY_OUTPUT_TOKEN_PRESETS.indexOf(this.replyOutputTokens)
      this.replyOutputPreset=outputIndex<0 ? REPLY_OUTPUT_TOKEN_PRESETS.length : outputIndex
      this.replyLengthIndex = this.replyLength === 'short' ? 0 : this.replyLength === 'long' ? 2 : 1;
      this.preferencesLoaded = true;
    } catch (err){
      this.status = '设置读取失败，请重新打开设置后再保存';
    }
  }

  build() {
    Column() {
      PageHeader({ title: this.sectionTitle(), back: true,
        onBack: () => { this.navigateBack() },
        action: this.section === 'chat' ? this.chatView === 'list' ? '添加 AI' : '' : this.section.length > 0 ? this.saving ? '保存中' : '保存' : '',
        disabled: this.saving, actionId: this.section === 'chat' ? 'chatAddConnection' : this.section ? 'settingsSave' : 'pageAction',
        onAction: () => { if (this.section === 'chat') { this.chatView = 'providers'; this.status = '' } else { this.saveSettings() } } })
      Scroll() {
        Column({ space: 0 }) {
          if (this.section === '') {
            Text('服务连接').id('settingsScope').fontSize(12).fontColor(AppTheme.muted).alignSelf(ItemAlign.Start).margin({ top: 12, bottom: 8 })
            this.settingRow('我的 AI', 'chat')
            this.linkRow('我的 Key', 'icons/settings.svg', 'pages/AiKeysPage', 'settingsAiKeys')
            this.linkRow('聊天资料助手', 'icons/book.svg', 'pages/ContextAssistantPage', 'settingsContextAssistant')
            this.linkRow('游玩线自动整理', 'icons/book.svg', 'pages/AutomaticMemorySettingsPage', 'settingsAutomaticMemory')
            this.settingRow('生图服务', 'image')
            Text('创作体验').fontSize(12).fontColor(AppTheme.muted).alignSelf(ItemAlign.Start).margin({ top: 24, bottom: 8 })
            this.linkRow(this.appearanceConversationId?'会话文风':'文风库', 'icons/edit.svg',
              this.appearanceConversationId ? 'pages/WritingStylePage' : 'pages/WritingStyleLibraryPage', 'settingsWritingStyle', this.appearanceConversationId)
            if(this.appearanceConversationId){this.linkRow('文风库', 'icons/edit.svg','pages/WritingStyleLibraryPage','settingsWritingLibrary')}
            if (this.appearanceConversationId) { this.settingRow('会话外观', 'appearance') }
            this.settingRow('整体样式', 'theme')
            this.settingRow('回复控制', 'reply')
            this.linkRow('朗读声音', 'icons/speaker.svg', 'pages/SpeechSettingsPage', 'settingsSpeech')
            Text('创作资料').fontSize(12).fontColor(AppTheme.muted).alignSelf(ItemAlign.Start).margin({ top: 24, bottom: 8 })
            this.linkRow('生图资料库', 'icons/image.svg', 'pages/ImageLibraryPage', 'settingsImageLibrary')
            this.linkRow('叙事词库', 'icons/edit.svg', 'pages/VocabularyPage', 'settingsVocabulary')
            Text('数据与帮助').fontSize(12).fontColor(AppTheme.muted).alignSelf(ItemAlign.Start).margin({ top: 24, bottom: 8 })
            this.linkRow('数据库管理', 'icons/book.svg', 'pages/DatabaseManagementPage', 'settingsDatabase')
            this.linkRow('导入记录', 'icons/book.svg', 'pages/ImportRecordsPage', 'settingsImports')
            this.linkRow('操作手册', 'icons/book.svg', 'pages/UsageGuidePage', 'settingsGuide')
          } else if (this.section === 'chat') {
            if (!this.connectionsLoaded) {
              Text('正在读取已保存的 AI…').fontSize(15).fontColor(AppTheme.muted).width('100%').margin({ top: 28 })
              Button('重新读取', { type: ButtonType.Normal }).height(44).fontColor(AppTheme.accent)
                .backgroundColor(Color.Transparent).borderRadius(0).onClick(() => this.loadPreferences())
            } else if (this.chatView === 'list') { this.connectionList() }
            else if (this.chatView === 'providers') { this.providerList() }
            else { this.connectionEditor() }
          } else if (this.section === 'image') {
            this.linkRow('Civitai 生图设置', 'icons/image.svg', 'pages/CivitaiSettingsPage', 'settingsCivitai')
            this.sectionGuide('生图接口')
            this.fieldLabel('接口类型')
            Select(this.imageProtocols).id('imageProtocol').selected(this.imageProtocolValue === 'gemini' ? 1 : 0)
              .value(this.imageProtocolValue === 'gemini' ? 'Gemini 原生生图' : 'OpenAI Images 兼容')
              .width('100%').height(44).borderRadius(0).onSelect((index: number) => this.imageProtocolValue = index === 1 ? 'gemini' : 'images')
            this.fieldLabel('生图 API Key')
            TextInput({ text: this.imageApi, placeholder: '可留空，暂不使用生图' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).type(InputType.Password)
              .enableAutoFill(false).copyOption(CopyOptions.None).height(44).borderRadius(0)
              .onChange((value: string) => { this.imageApi = value })
            this.fieldLabel('生图 Base URL')
            TextInput({ text: this.imageUrl, placeholder: this.imageProtocolValue === 'gemini' ? 'https://generativelanguage.googleapis.com/v1beta' : 'https://api.example.com/v1' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('imageBaseUrl').height(44).borderRadius(0)
              .onChange((value: string) => { this.imageUrl = value })
            this.fieldLabel('生图模型')
            TextInput({ text: this.imageModel, placeholder: '服务提供的生图模型 ID' })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('imageModel').height(44).borderRadius(0)
              .onChange((value: string) => { this.imageModel = value })
          } else if (this.section === 'appearance' && this.appearanceConversationId) {
            this.sectionGuide('当前会话')
            this.imageRow('我的头像', 'user')
            this.imageRow('AI 头像', 'assistant')
            this.imageRow('聊天背景', 'background')
            Row() {
              Text('气泡透明度').fontSize(14).fontColor(AppTheme.ink).layoutWeight(1)
              Text(`${Math.round(this.bubbleTransparency)}%`).id('appearanceBubbleValue').fontSize(14).fontColor(AppTheme.ink)
            }.width('100%').margin({ top: 16 })
            Slider({ value: this.bubbleTransparency, min: 0, max: 100, step: 1 })
              .id('appearanceBubbleTransparency').width('100%').selectedColor(AppTheme.accent)
              .onChange((value: number) => { this.bubbleTransparency = Math.round(value) })
            Row() {
              Text('不透明').fontSize(12).fontColor(AppTheme.muted)
              Blank()
              Text('完全透明').fontSize(12).fontColor(AppTheme.muted)
            }.width('100%')
            Text('AI 回复预览').width('100%').fontSize(14).fontColor(AppTheme.ink).padding(12).margin({ top: 12 })
              .backgroundColor(this.appearanceBubbleColor(false, this.appearanceRevision))
            Text('我的消息预览').width('100%').fontSize(14).fontColor(AppTheme.ink).padding(12).margin({ top: 8 })
              .backgroundColor(this.appearanceBubbleColor(true, this.appearanceRevision))
            this.fieldLabel('背景颜色')
            Button('跟随整体样式', { type: ButtonType.Normal }).id('appearanceDefaultBackground').height(36).fontSize(13)
              .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0).alignSelf(ItemAlign.Start)
              .onClick(() => { this.chatBgColor = '' })
            Row({ space: 12 }) {
              ForEach(['#F7F8FB', '#F4F1EB', '#EAF1EC', '#EAF0F6', '#FFFFFF'], (color: string) => {
                Row().width(34).height(34).backgroundColor(color).borderRadius(0)
                  .border({ width: this.chatBgColor === color ? 2 : 1, color: this.chatBgColor === color ? '#2D6B5C' : '#D4DCE0' })
                  .accessibilityText(`背景颜色 ${color}`).onClick(() => { this.chatBgColor = color })
              })
            }.width('100%').margin({ bottom: 12 })
            TextInput({ text: this.chatBgColor, placeholder: '留空跟随整体样式，如 #F7F8FB' }).id('appearanceBackgroundColor')
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).padding({ left: 12, right: 12, top: 10, bottom: 10 }).height(40).borderRadius(0)
              .onChange((value: string) => { this.chatBgColor = value })
          } else if (this.section === 'theme' || this.section === 'appearance') {
            this.fieldLabel('应用整体样式')
            Select([{ value: '跟随系统' }, { value: '白天 · 浅色' }, { value: '黑夜 · 深色' }])
              .id('appearanceColorMode').selected(this.colorMode === 'light' ? 1 : this.colorMode === 'dark' ? 2 : 0)
              .value(this.colorMode === 'light' ? '白天 · 浅色' : this.colorMode === 'dark' ? '黑夜 · 深色' : '跟随系统')
              .height(44).width('100%').borderRadius(0).backgroundColor(AppTheme.surface)
              .onSelect((index: number) => { this.colorMode = index === 1 ? 'light' : index === 2 ? 'dark' : 'system' })
          } else if (this.section === 'reply') {
            Row(){Text('八股表达自动修订').fontSize(16).fontColor(AppTheme.ink).layoutWeight(1)
              Toggle({type:ToggleType.Switch,isOn:this.dialogueRewrite}).id('dialogueRewriteEnabled').enabled(this.preferencesLoaded&&!this.saving).onChange((value:boolean)=>this.dialogueRewrite=value)
            }.width('100%')
            Text('修订时额外调用一次，可能计费')
              .fontSize(13).fontColor(AppTheme.muted).lineHeight(21).width('100%').margin({top:10,bottom:20})
            Button('管理模型上下文',{type:ButtonType.Normal}).id('replyModelContextSettings').height(44).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
              .onClick(()=>{this.section='chat';this.chatView='list';this.status=''})
            this.fieldLabel('正文输出上限 · Token')
            Select([...REPLY_OUTPUT_TOKEN_PRESETS.map((value:string):SelectOption=>({value:replyOutputBudgetLabel(value)})),{value:'自定义'}])
              .id('replyOutputPreset').selected(this.replyOutputPreset)
              .value(this.replyOutputPreset===REPLY_OUTPUT_TOKEN_PRESETS.length ? '自定义' : replyOutputBudgetLabel(this.replyOutputTokens))
              .width('100%').height(48).borderRadius(0).backgroundColor(AppTheme.surface)
              .border({width:1,color:AppTheme.line}).enabled(this.preferencesLoaded && !this.saving)
              .onSelect((index:number)=>{this.replyOutputPreset=index;if(index<REPLY_OUTPUT_TOKEN_PRESETS.length){this.replyOutputTokens=REPLY_OUTPUT_TOKEN_PRESETS[index]}})
            if(this.replyOutputPreset===REPLY_OUTPUT_TOKEN_PRESETS.length){
              TextInput({text:this.replyOutputTokens,placeholder:'例如 24576'}).id('replyOutputTokens').type(InputType.Number)
                .height(48).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.line})
                .padding({left:12,right:12}).margin({top:10}).enabled(this.preferencesLoaded && !this.saving)
                .onChange((value:string)=>{this.replyOutputTokens=value})
            }
            this.fieldLabel('目标字数（0 表示不限）')
            Row({ space: 10 }) {
              TextInput({ text: this.replyMinChars, placeholder: '最少' })
                .padding({ left: 12, right: 12, top: 10, bottom: 10 }).layoutWeight(1).height(44)
                .id('replyMinimum')
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
                .onChange((value: string) => { this.replyMinChars = value })
              Text('至').fontSize(14).fontColor(AppTheme.muted)
              TextInput({ text: this.replyMaxChars, placeholder: '最多' })
                .padding({ left: 12, right: 12, top: 10, bottom: 10 }).layoutWeight(1).height(44)
                .id('replyMaximum')
                .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.line }).borderRadius(0)
                .onChange((value: string) => { this.replyMaxChars = value })
              Text('字').fontSize(14).fontColor(AppTheme.muted)
            }.width('100%')
          }
          if (this.status.length > 0 && !(this.section === 'chat' && this.chatView === 'editor')) {
            Text(this.status).id('settingsStatus').fontSize(13).fontColor(AppTheme.accent).lineHeight(21).width('100%').margin({ top: 18 })
          }
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 })
      }.layoutWeight(1).width('100%').align(Alignment.Top)
      if (this.section === 'chat' && this.chatView === 'editor') {
        if (this.confirmDeleting) {
          Text('确认删除此 AI 连接？').fontSize(14).fontColor(AppTheme.danger).lineHeight(22)
            .width('100%').padding({ left: 20, right: 20, top: 10 })
        }
        if (this.status.length > 0) {
          Text(this.status).id('settingsStatus').fontSize(13).fontColor(AppTheme.accent).lineHeight(20)
            .maxLines(3).width('100%').padding({ left: 20, right: 20, top: 8 })
        }
        Row() {
          Button(this.confirmDeleting ? '取消删除' : '取消', { type: ButtonType.Normal }).id(this.confirmDeleting ? 'chatKeepConnection' : 'chatCancelEdit').height(48).fontSize(15)
            .fontColor(AppTheme.muted).backgroundColor(Color.Transparent).borderRadius(0)
            .enabled(!this.saving).onClick(() => { if (this.confirmDeleting) { this.confirmDeleting = false } else { this.navigateBack() } })
          Blank()
          Button(this.saving ? '正在处理…' : this.confirmDeleting ? '确认删除' : '保存并使用', { type: ButtonType.Normal })
            .id(this.confirmDeleting ? 'chatConfirmDelete' : 'settingsSave').height(48).fontSize(17)
            .fontWeight(FontWeight.Medium).fontColor(this.confirmDeleting ? AppTheme.danger : AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0)
            .enabled(this.preferencesLoaded && this.connectionsLoaded && !this.saving)
            .onClick(() => { if (this.confirmDeleting) { this.deleteConnection() } else { this.saveSettings() } })
        }.width('100%').padding({ left: 20, right: 20, top: 6, bottom: 10 })
          .border({ width: { top: 1 }, color: AppTheme.line })
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }

  @Builder
  connectionList() {
    Button('我的 Key', { type: ButtonType.Normal }).id('manageAiKeys').height(48).fontSize(16)
      .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).padding(0)
      .onClick(() => router.pushUrl({ url: 'pages/AiKeysPage' }))
    if (this.connections.length === 0) {
      Text('尚未添加 AI').id('chatEmptyConnections').fontSize(19).fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.ink).width('100%').textAlign(TextAlign.Center).margin({ top: 32, bottom: 20 })
      Button('选择服务商', { type: ButtonType.Normal }).height(48).width('100%').fontSize(16)
        .fontColor(Color.White).backgroundColor(AppTheme.accentFill).borderRadius(0)
        .onClick(() => { this.chatView = 'providers'; this.status = '' })
    } else {
      ForEach(this.connections, (profile: AiConnectionProfile, index: number) => {
        Column({ space: 6 }) {
          Text(profile.name).fontSize(21).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
          Text(profile.model).fontSize(13).fontColor(AppTheme.muted).width('100%')
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            if (profile.id === this.activeConnectionId) {
              Text('✓ 正在使用').id(`chatActive_${index}`).fontSize(14).fontColor(AppTheme.accent).layoutWeight(1)
            } else {
              Button('切换', { type: ButtonType.Normal }).id(`chatUse_${index}`).height(44).fontSize(15)
                .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).padding(0)
                .enabled(!this.saving).onClick(() => this.selectConnection(this.connections.findIndex((item: AiConnectionProfile) => item.id === profile.id)))
              Blank()
            }
            Button('编辑', { type: ButtonType.Normal }).id(`chatEdit_${index}`).height(44).fontSize(14)
              .fontColor(AppTheme.muted).backgroundColor(Color.Transparent).borderRadius(0).padding({ left: 20, right: 0 })
              .enabled(!this.saving).onClick(() => this.editConnectionById(profile.id))
          }.width('100%')
        }.width('100%').padding({ top: 18, bottom: 12 }).border({ width: { bottom: 1 }, color: AppTheme.line })
      }, (profile: AiConnectionProfile, index: number) => `${profile.id}:${index}:${profile.name}:${profile.model}`)
    }
  }

  @Builder
  providerList() {
    Text('选择服务商').fontSize(18).fontColor(AppTheme.ink).width('100%').margin({ top: 12, bottom: 8 })
    ForEach(aiProviderPresets(), (preset: AiProviderPreset, index: number) => {
      Row() {
        Column({ space: 6 }) {
          Text(preset.name).fontSize(18).fontColor(AppTheme.ink)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text('→').fontSize(20).fontColor(AppTheme.accent)
      }.width('100%').padding({ top: 18, bottom: 18 }).border({ width: { bottom: 1 }, color: AppTheme.line })
        .id(`chatProvider_${preset.id}`).enabled(!this.saving)
        .onClick(() => { this.newConnection(index); this.chatView = 'editor' })
    }, (preset: AiProviderPreset) => preset.id)
  }

  @Builder
  connectionEditor() {
    Text(this.connectionName || '自定义 AI').fontSize(27).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').margin({ top: 16 })
    this.fieldLabel('账号密钥')
    Select([{ value: '添加新的 Key' }, ...this.credentials.map((item: AiCredential): SelectOption => ({ value: item.name }))])
      .id('chatAccountChoice').height(48).width('100%').backgroundColor(Color.Transparent).borderRadius(0)
      .selected(this.credentials.findIndex((item: AiCredential) => item.id === this.credentialId) + 1)
      .value(this.credentials.find((item: AiCredential) => item.id === this.credentialId)?.name ?? '添加新的 Key')
      .enabled(!this.saving).onSelect((index: number) => this.chooseCredential(index - 1))
    if (this.credentialId) {
      Text('已使用保存的 Key').id('chatSavedKeyNotice').fontSize(13).fontColor(AppTheme.muted).width('100%')
    } else {
    this.fieldLabel('密钥 · API Key')
    TextInput({ text: this.api, placeholder: '粘贴服务后台的密钥' }).type(InputType.Password).id('chatApiKey')
      .enableAutoFill(false).copyOption(CopyOptions.None).height(48).fontSize(16).padding({ left: 12, right: 12 })
      .backgroundColor(AppTheme.surface).borderRadius(0).border({ width: 1, color: AppTheme.line })
      .enabled(!this.saving).onChange((value: string) => { this.api = value; this.modelCatalog = []; this.discoveredModels = [] })
    }
    this.fieldLabel('模型名称')
    TextInput({ text: this.model, placeholder: '填写服务后台的模型名称' }).id('chatCustomModel').height(48).fontSize(16)
      .padding({ left: 12, right: 12 }).backgroundColor(AppTheme.surface).borderRadius(0).border({ width: 1, color: AppTheme.line })
      .enabled(!this.saving).onChange((value: string) => { this.selectEditorModel(value) })
    Button('读取模型列表', { type: ButtonType.Normal }).id('chatFetchModels').height(44).fontSize(13)
      .padding(0).alignSelf(ItemAlign.Start).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0)
      .enabled(!this.saving && this.api.trim().length > 0 && this.url.trim().length > 0).onClick(() => this.loadModels())
    ForEach(this.editorModelChoices(), (item: SelectOption, index: number) => {
      Button(`${String(item.value)}${this.model === String(item.value) ? '  ✓' : ''}`, { type: ButtonType.Normal })
        .id(`chatModelChoice_${index}`).width('100%').height(44).fontSize(14).fontColor(AppTheme.accent)
        .backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.saving)
        .onClick(() => { this.selectEditorModel(String(item.value)) })
    })
    this.fieldLabel('此模型的上下文容量 · Token')
    TextInput({text:this.connectionOptions.contextWindowTokens,placeholder:'从模型列表读取，也可按服务后台填写'}).id('chatContextWindow').type(InputType.Number)
      .height(48).fontSize(16).padding({left:12,right:12}).backgroundColor(AppTheme.surface).borderRadius(0).border({width:1,color:AppTheme.line})
      .enabled(!this.saving).onChange((value:string)=>{
        const options=copyAiOptions(this.connectionOptions);options.contextWindowTokens=value;options.contextModel=this.model.trim()
        options.contextEndpoint=aiContextEndpoint(this.url);options.contextSource='manual';this.connectionOptions=options
      })
    Text(this.modelContextSummary()).id('chatContextThreshold').fontSize(13).fontColor(AppTheme.muted).lineHeight(21).width('100%').margin({top:10})
    Row(){Text('自动压缩输入（额外调用）').fontSize(14).fontColor(AppTheme.ink).layoutWeight(1)
      Toggle({type:ToggleType.Switch,isOn:this.connectionOptions.contextCompression}).id('chatContextCompression').enabled(!this.saving)
        .onChange((value:boolean)=>{const options=copyAiOptions(this.connectionOptions);options.contextCompression=value;options.contextModel=this.model.trim();options.contextEndpoint=aiContextEndpoint(this.url);this.connectionOptions=options})
    }.height(52).width('100%')
    this.fieldLabel('接口地址 · Base URL')
    if (this.credentialId) {
      Text(this.url).fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ bottom: 10 })
    } else {
    TextInput({ text: this.url, placeholder: '粘贴服务后台的 HTTPS 地址' }).id('chatBaseUrl').height(48).fontSize(14)
      .padding({ left: 12, right: 12 }).backgroundColor(AppTheme.surface).borderRadius(0).border({ width: 1, color: AppTheme.line })
      .enabled(!this.saving).onChange((value: string) => { this.url = value; this.discoveredModels = [];this.modelCatalog=[];this.selectEditorModel(this.model,true) })
    }
    Row() {
      Text('连接名称').fontSize(14).fontColor(AppTheme.ink).layoutWeight(1)
      Text(this.namingConnection ? '收起 −' : '修改 +').fontSize(14).fontColor(AppTheme.accent)
    }.width('100%').height(52).id('chatRenameToggle').enabled(!this.saving).onClick(() => { this.namingConnection = !this.namingConnection })
    if (this.namingConnection || this.connectionProvider === 'custom') {
      TextInput({ text: this.connectionName, placeholder: '例如：DZMM 写作' }).id('chatConnectionName').height(48).fontSize(16)
        .padding({ left: 12, right: 12 }).backgroundColor(AppTheme.surface).borderRadius(0).border({ width: 1, color: AppTheme.line })
        .enabled(!this.saving).onChange((value: string) => { this.connectionName = value })
    }
    Row() {
      Text('高级参数').fontSize(14).fontColor(AppTheme.ink).layoutWeight(1)
      Text(this.advancedOptions ? '收起 −' : '展开 +').fontSize(14).fontColor(AppTheme.accent)
    }.width('100%').height(52).id('chatAdvancedOptions').enabled(!this.saving)
      .onClick(() => { this.advancedOptions = !this.advancedOptions })
    if (this.advancedOptions) { this.connectionOptionsEditor() }
    if (this.connectionId) {
      Button('删除这个 AI', { type: ButtonType.Normal }).id('chatConnectionDelete').height(48).fontSize(14)
        .padding(0).alignSelf(ItemAlign.Start).fontColor(AppTheme.danger).backgroundColor(Color.Transparent).borderRadius(0)
        .enabled(!this.saving).onClick(() => { this.confirmDeleting = !this.confirmDeleting })
    }

  }

  onBackPress(): boolean {
    if (this.saving) { return true }
    if (this.section.length > 0) { this.navigateBack(); return true }
    return false
  }

  private navigateBack(): void {
    if (this.saving) { return }
    if (this.section === 'chat' && this.chatView === 'editor') {
      if (this.editorSnapshot() !== this.editorOriginal) {
        // Use a system prompt so the choice stays visible even with the keyboard open.
        AlertDialog.show({ title: '放弃未保存的修改？', message: '已保存的 AI 不会改变。',
          primaryButton: { value: '继续填写', action: () => {} },
          secondaryButton: { value: '放弃修改', action: () => this.leaveEditor() } })
      } else { this.leaveEditor() }
    } else if (this.section === 'chat' && this.chatView === 'providers') {
      this.chatView = 'list'; this.status = ''
    } else if (this.section.length > 0) { this.section = ''; this.status = '' }
    else { router.back() }
  }

  private leaveEditor(): void {
    this.chatView = 'list'; this.status = ''; this.confirmDeleting = false
    this.connectionName = this.connections.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)?.name ?? ''
  }

  private editorSnapshot(): string {
    return JSON.stringify([this.connectionName, this.credentialId, this.api, this.url, this.model, this.connectionOptions])
  }

  private editConnectionById(id: string): void {
    const profile = this.connections.find((item: AiConnectionProfile) => item.id === id)
    if (profile === undefined) { this.status = '这个 AI 已不存在，请重新打开设置'; return }
    this.modelCatalog = []
    this.connectionId = profile.id; this.connectionName = profile.name; this.connectionProvider = profile.provider
    this.api = profile.apiKey; this.url = profile.baseUrl; this.model = profile.model
    this.credentialId = profile.credentialId
    this.connectionOptions = copyAiOptions(profile.options)
    this.discoveredModels = (this.credentials.find((item: AiCredential) => item.id === profile.credentialId)?.models ?? []).map((id: string): SelectOption => ({ value: id }))
    this.advancedOptions = false; this.namingConnection = false
    this.confirmDeleting = false
    this.editorOriginal = this.editorSnapshot(); this.chatView = 'editor'; this.status = ''
  }

  @Builder
  sectionGuide(title: string) {
    Column({ space: 8 }) {
      Text(title).fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
    }.width('100%').padding({ top: 14, bottom: 8 })
  }

  @Builder
  settingRow(label: string, section: string) {
    Row() {
      Image($rawfile(section === 'appearance' ? 'icons/image.svg' : section === 'reply' ? 'icons/edit.svg' : 'icons/settings.svg'))
        .width(18).height(18).opacity(0.6).margin({ right: 12 })
      Text(label).fontSize(15).fontColor(AppTheme.ink).layoutWeight(1)
      // Read reactive fields inside the builder; a summary passed by value
      // keeps the initial defaults after Preferences finishes loading.
      Text(this.settingSummary(section)).fontSize(12).fontColor(AppTheme.muted).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '50%' })
        .id(section === 'reply' ? 'replyRangeSummary' : `settingSummary_${section}`)
      Text('›').fontSize(22).fontColor(AppTheme.muted).margin({ left: 12 })
    }.width('100%').height(54)
      .border({ width: { bottom: 1 }, color: AppTheme.line })
      .id(`settingRow_${section}`)
      .onClick(() => { this.section = section; this.chatView = 'list'; this.status = '' })
  }

  @Builder
  linkRow(label: string, icon: string, url: string, key: string, conversationId: string = '') {
    Row({ space: 12 }) {
      Image($rawfile(icon)).width(18).height(18).opacity(0.6)
      Text(label).fontSize(15).fontColor(AppTheme.ink).layoutWeight(1)
      Text('›').fontSize(22).fontColor(AppTheme.muted)
    }.width('100%').height(54)
      .border({ width: { bottom: 1 }, color: AppTheme.line }).id(key)
      .onClick(() => {
        if (conversationId) { const params: SettingsRouteParams = { conversationId: conversationId }; router.pushUrl({ url: url, params: params }) }
        else { router.pushUrl({ url: url }) }
      })
  }

  @Builder
  fieldLabel(label: string) {
    Text(label).fontSize(13).fontColor(AppTheme.muted).width('100%').margin({ top: 20, bottom: 8 })
  }

  private replyRangeLabel(): string {
    try {
      return `${ReplyLengthRange.parse(this.replyMinChars, this.replyMaxChars).label()} · ${replyOutputBudgetLabel(this.replyOutputTokens)}`
    } catch (_) {
      return '范围待修正'
    }
  }

  private settingSummary(section: string): string {
    if (section === 'chat') { return this.connections.find((item: AiConnectionProfile) => item.id === this.activeConnectionId)?.name ?? '添加第一个 AI' }
    if (section === 'image') { return this.imageUrl.length > 0 ? this.imageModel : '尚未配置' }
    if (section === 'reply') { return this.replyRangeLabel() }
    if (section === 'theme') { return this.colorMode === 'dark' ? '黑夜' : this.colorMode === 'light' ? '白天' : '跟随系统' }
    return '仅当前会话'
  }

  @Builder
  imageRow(label: string, target: 'user' | 'assistant' | 'background') {
    Row() {
      Text(label).fontSize(15).layoutWeight(1)
      if (this.appearanceImage(target).length > 0) {
        Image(imageDisplaySource(this.appearanceImage(target))).id(`appearancePreview_${target}`).width(34).height(34).objectFit(ImageFit.Cover).borderRadius(0)
        Text('×').fontSize(21).fontColor(AppTheme.danger).width(36).height(40).textAlign(TextAlign.Center)
          .id(`appearanceClear_${target}`).accessibilityText(`恢复默认${label}`).onClick(() => {
            if (target === 'user') { this.userAvatar = '' }
            else if (target === 'assistant') { this.assistantAvatar = '' }
            else { this.chatBgImage = '' }
          })
      }
      Text('选择图片 ›').fontSize(13).fontColor(AppTheme.accent).padding({ left: 8, top: 10, bottom: 10 })
        .id(`appearanceChoose_${target}`)
        .onClick(async () => { await this.pickImage(target) })
    }.width('100%').height(60).padding({ left: 14, right: 12 }).backgroundColor(Color.Transparent)
      .border({ width: { bottom: 1 }, color: AppTheme.line }).margin({ top: 12 })
  }

  private appearanceImage(target: 'user' | 'assistant' | 'background'): string {
    return target === 'user' ? this.userAvatar : target === 'assistant' ? this.assistantAvatar : this.chatBgImage
  }

  private appearanceBubbleColor(user: boolean, revision: number): string {
    return AppTheme.transparentColor(user ? AppTheme.userBubble : AppTheme.assistantBubble, this.bubbleTransparency)
  }

  private sectionTitle(): string {
    if (this.section === 'chat') return this.chatView === 'providers' ? '选择 AI 服务' : this.chatView === 'editor' ? (this.connectionId ? '编辑 AI' : '添加 AI') : '我的 AI'
    if (this.section === 'image') return '生图服务'
    if (this.section === 'appearance') return this.appearanceConversationId ? '会话外观' : '整体样式'
    if (this.section === 'theme') return '整体样式'
    if (this.section === 'reply') return '回复控制'
    return '设置'
  }

  private async saveSettings(): Promise<void> {
    if (!this.preferencesLoaded || this.saving) { return }
    this.saving = true
    try {
      if (this.section === 'chat') {
        if (!this.connectionsLoaded) { this.status = '连接尚未成功读取，请重新打开设置'; return }
        const profile = new AiConnectionProfile(this.connectionId, this.connectionName, this.connectionProvider, this.url, this.model, this.api)
        profile.credentialId = this.credentialId
        if (this.credentialId) { profile.apiKey = '' }
        profile.options = copyAiOptions(this.connectionOptions)
        parseModelContextWindow(profile.options.contextWindowTokens)
        profile.options.contextModel=this.model.trim();profile.options.contextEndpoint=aiContextEndpoint(this.url)
        this.showConnectionDocument(await AiConnectionStore.get(getContext(this)).save(profile))
        this.chatView = 'list'
        this.status = `已保存，正在使用 ${this.connectionName}。返回聊天即可使用。`
        return
      } else if (this.section === 'image') {
        if (this.imageApi.trim().length > 0 && (!this.imageUrl.trim().startsWith('https://') || !this.imageModel.trim())) {
          this.status = '请填写 HTTPS 地址与生图模型'; return
        }
        if (this.imageApi.trim()) {
          const config: ImageApiConfig = { apiKey: this.imageApi.trim(), baseUrl: this.imageUrl.trim(), model: this.imageModel.trim(), protocol: this.imageProtocolValue }
          imageEndpoint(config); imageProtocol(this.imageProtocolValue)
        }
        await ApiKeyStore.write(getContext(this), 'ImageApi', this.imageApi.trim())
        const store = await preferences.getPreferences(getContext(this), 'ImageApi')
        await store.put('base_url', this.imageUrl.trim()); await store.put('model', this.imageModel.trim()); await store.put('protocol', this.imageProtocolValue); await store.flush()
      } else if (this.section === 'reply') {
        const range = ReplyLengthRange.parse(this.replyMinChars, this.replyMaxChars)
        const outputTokens=parseReplyOutputTokens(this.replyOutputTokens)
        if(this.replyOutputPreset===REPLY_OUTPUT_TOKEN_PRESETS.length && outputTokens===undefined){throw new Error('请填写自定义输出预算，或选择跟随当前 AI')}
        const store = await preferences.getPreferences(getContext(this), 'ChatUi')
        await store.put('reply_min_chars', String(range.minChars))
        await store.put('reply_max_chars', String(range.maxChars))
        await store.put('reply_output_tokens', outputTokens===undefined ? '' : String(outputTokens))
        await store.put('dialogue_rewrite',this.dialogueRewrite)
        await store.flush()
        this.replyMinChars = String(range.minChars)
        this.replyMaxChars = String(range.maxChars)
        this.replyOutputTokens=outputTokens===undefined ? '' : String(outputTokens)
      } else if (this.section === 'appearance' && this.appearanceConversationId) {
        if (this.chatBgColor.trim() && !/^#[0-9a-fA-F]{6}$/.test(this.chatBgColor.trim())) { this.status = '颜色格式应为 # 加六位十六进制数字，或留空跟随整体样式'; return }
        const store = new ConversationStore(getContext(this))
        const appearance = new ConversationAppearance()
        appearance.userAvatar = this.userAvatar; appearance.assistantAvatar = this.assistantAvatar
        appearance.backgroundColor = this.chatBgColor.trim(); appearance.backgroundImage = this.chatBgImage
        appearance.bubbleTransparency = this.bubbleTransparency
        try { await (await store.getAppearance()).save(this.appearanceConversationId, appearance) } finally { await store.close() }
      } else if (this.section === 'theme' || this.section === 'appearance') {
        const store = await preferences.getPreferences(getContext(this), 'ChatUi')
        await store.put('color_mode', this.colorMode)
        await store.flush()
        applyAppearanceMode(getContext(this), this.colorMode)
      }
      this.status = '已保存'
    } catch (error) {
      this.status = `保存失败：${String(error)}`
    }
    finally { this.saving = false }
  }

  private showConnectionDocument(doc: AiConnectionDocument): void {
    this.discoveredModels = []
    this.connections = doc.profiles
    this.credentials = doc.credentials
    this.modelContextPolicies=doc.modelContexts
    this.modelCatalog=[]
    this.activeConnectionId = doc.activeId
    const current = activeAiConnection(doc)
    if (current === undefined) { this.newConnection(0); return }
    this.connectionId = current.id; this.connectionName = current.name; this.connectionProvider = current.provider
    this.api = current.apiKey; this.url = current.baseUrl; this.model = current.model
    this.credentialId = current.credentialId
    this.connectionOptions = copyAiOptions(current.options)
    this.editorOriginal = this.editorSnapshot()
  }

  private newConnection(presetIndex: number): void {
    this.discoveredModels = []
    this.modelCatalog = []
    const preset = aiProviderPresets()[presetIndex]
    this.connectionId = ''; this.connectionName = preset.id === 'custom' ? '' : preset.name
    this.connectionProvider = preset.id; this.api = ''; this.url = preset.baseUrl; this.model = preset.model
    this.credentialId = ''
    const candidates = this.credentials.filter((item: AiCredential) => item.provider === preset.id && aiAccountRoot(item.baseUrl) === aiAccountRoot(preset.baseUrl))
    if (candidates.length === 1) { this.chooseCredential(this.credentials.findIndex((item: AiCredential) => item.id === candidates[0].id)) }
    this.connectionOptions = new AiConnectionOptions(); this.connectionOptions.stream = preset.id === 'dzmm'
    this.selectEditorModel(this.model,true)
    this.advancedOptions = false; this.namingConnection = false
    this.confirmDeleting = false
    this.editorOriginal = this.editorSnapshot()
    this.status = ''
  }

  private chooseCredential(index: number): void {
    const account = this.credentials[index]
    if(this.credentialId!==(account?.id??'')){
      const options=copyAiOptions(this.connectionOptions);options.contextModel='';options.contextEndpoint='';options.contextWindowTokens='';options.contextSource='';options.contextCompression=true
      this.connectionOptions=options
    }
    this.credentialId = account?.id ?? ''; this.api = account?.apiKey ?? ''
    if (account !== undefined) { this.url = account.baseUrl; this.connectionProvider = account.provider }
    this.discoveredModels = (account === undefined ? [] : aiModelsForAccount(account, this.connections)).map((id: string): SelectOption => ({ value: id }))
    this.modelCatalog=[];this.selectEditorModel(this.model,true)
  }

  private async selectConnection(index: number): Promise<void> {
    if (!this.connectionsLoaded || this.saving) { return }
    const selected = this.connections[index]
    if (selected === undefined) { return }
    this.saving = true
    try {
      this.showConnectionDocument(await AiConnectionStore.get(getContext(this)).activate(selected.id))
      this.chatView = 'list'
      this.status = `已启用 ${this.connectionName}，下次生成生效`
    } catch (error) { this.status = `切换失败：${String(error)}` }
    finally { this.saving = false }
  }

  private async deleteConnection(): Promise<void> {
    if (!this.connectionId || this.saving || !this.connectionsLoaded) { return }
    this.saving = true
    try {
      const doc = await AiConnectionStore.get(getContext(this)).remove(this.connectionId)
      this.showConnectionDocument(doc)
      this.chatView = 'list'
      this.status = doc.profiles.length > 0 ? `已删除连接，当前启用 ${this.connectionName}` : '已删除连接，请新增连接后保存'
    } catch (error) { this.status = `删除失败：${String(error)}` }
    finally { this.saving = false }
  }

  private editorModelChoices(): SelectOption[] {
    const saved = this.discoveredModels
    if (!isGrokEndpoint(this.url) || this.modelCatalog.length > 0) { return saved }
    const choices = GROK_MODEL_CHOICES.map((id: string): SelectOption => ({ value: id }))
    return choices.concat(saved.filter((item: SelectOption) => !GROK_MODEL_CHOICES.includes(String(item.value))))
  }

  private async loadModels(): Promise<void> {
    if (this.saving || !this.connectionsLoaded) { return }
    this.saving = true
    try {
      this.modelCatalog=await fetchAiModelCatalog(this.url,this.api)
      this.discoveredModels = this.modelCatalog.map((item:AiModelCatalogEntry): SelectOption => ({ value: item.id }))
      if (this.credentialId) {
        await AiConnectionStore.get(getContext(this)).rememberModels(this.credentialId, this.url, this.api,
          this.discoveredModels.map((item: SelectOption) => String(item.value)))
      }
      this.applyCatalogContext()
      this.status = this.discoveredModels.length > 0 ? '点选下方模型，然后保存并使用' : '服务没有返回模型，请填写后台提供的模型名称'
    } catch (error) { this.status = String(error) }
    finally { this.saving = false }
  }

  private modelContextSummary():string{
    try{const capacity=parseModelContextWindow(this.connectionOptions.contextWindowTokens)
      return capacity>0?`压缩阈值 · ${Math.floor(capacity*0.8)} Token`:
        '压缩阈值未设置'
    }catch(_){return '请填写此模型实际支持的上下文 Token 容量'}
  }
  private selectEditorModel(value:string,refresh:boolean=false):void{
    if(this.model.trim()===value.trim()&&!refresh){this.model=value;return}
    this.model=value
    const policy=this.modelContextPolicies.find((item)=>item.credentialId===this.credentialId&&item.endpoint===aiContextEndpoint(this.url)&&item.model===value.trim())
    this.connectionOptions=policy===undefined?normalizedModelContext(this.connectionOptions,this.url,value):applyModelContext(this.connectionOptions,policy,this.url,value)
    this.applyCatalogContext()
  }
  private applyCatalogContext():void{
    if(this.connectionOptions.contextSource==='manual'&&this.connectionOptions.contextWindowTokens.trim()){return}
    const item=this.modelCatalog.find((row)=>row.id===this.model.trim())
    if(item===undefined||item.contextWindowTokens<=0){return}
    const options=copyAiOptions(this.connectionOptions);options.contextModel=this.model.trim();options.contextEndpoint=aiContextEndpoint(this.url)
    options.contextWindowTokens=String(item.contextWindowTokens);options.contextSource='models';this.connectionOptions=options
  }

  @Builder
  connectionOptionsEditor() {
    Column() {
      Row() {
        Text('SSE 流式接口').layoutWeight(1).fontSize(13)
        Toggle({ type: ToggleType.Switch, isOn: this.connectionOptions.stream }).enabled(!this.saving)
          .onChange((value: boolean) => { const options = copyAiOptions(this.connectionOptions); options.stream = value; this.connectionOptions = options })
      }.width('100%').margin({ top: 12 })
      this.optionInput('Temperature（0～2）', 'temperature', this.connectionOptions.temperature)
      this.optionInput('Top P（0～1）', 'topP', this.connectionOptions.topP)
      if (!isGrokEndpoint(this.url)) {
        this.optionInput('Top K（整数）', 'topK', this.connectionOptions.topK)
        this.optionInput('Frequency penalty（-2～2）', 'frequencyPenalty', this.connectionOptions.frequencyPenalty)
        this.optionInput('Presence penalty（-2～2）', 'presencePenalty', this.connectionOptions.presencePenalty)
        this.optionInput('Repetition penalty（0～100）', 'repetitionPenalty', this.connectionOptions.repetitionPenalty)
      }
      this.optionInput('最大输出 Token（整数）', 'maxTokens', this.connectionOptions.maxTokens)
      this.optionInput('Seed（整数，可留空）', 'seed', this.connectionOptions.seed)
      if (!isGrokEndpoint(this.url)) {
        this.fieldLabel('停止词（每行一个，最多 4 个）')
        TextArea({ text: this.connectionOptions.stop, placeholder: '可留空' })
          .padding({ left: 12, right: 12, top: 10, bottom: 10 }).id('chatOption_stop').height(90).backgroundColor(AppTheme.surface).borderRadius(0)
          .border({ width: 1, color: AppTheme.line }).enabled(!this.saving)
          .onChange((value: string) => this.updateOption('stop', value))
      }
      this.optionInput('用户标识 User（可留空）', 'user', this.connectionOptions.user)
      this.fieldLabel('响应格式')
      Select([{ value: '默认' }, { value: '普通文本' }, { value: 'JSON 对象' }]).id('chatOption_responseFormat')
        .selected(['auto', 'text', 'json_object'].indexOf(this.connectionOptions.responseFormat))
        .value(this.connectionOptions.responseFormat === 'auto' ? '默认' : this.connectionOptions.responseFormat === 'text' ? '普通文本' : 'JSON 对象')
        .width('100%').height(44).backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.saving)
        .onSelect((index: number) => { this.updateOption('responseFormat', ['auto', 'text', 'json_object'][index]) })
    }.width('100%').padding({ top: 14 })
  }

  @Builder
  optionInput(label: string, field: string, value: string) {
    this.fieldLabel(label)
    TextInput({ text: value, placeholder: '默认（不发送此参数）' }).id(`chatOption_${field}`).height(48).padding({ left: 12, right: 12 }).backgroundColor(AppTheme.surface).borderRadius(0)
      .border({ width: 1, color: AppTheme.line }).enabled(!this.saving)
      .onChange((text: string) => this.updateOption(field, text))
  }

  private updateOption(field: string, value: string): void {
    const options = copyAiOptions(this.connectionOptions)
    if (field === 'temperature') { options.temperature = value }
    else if (field === 'topP') { options.topP = value }
    else if (field === 'topK') { options.topK = value }
    else if (field === 'frequencyPenalty') { options.frequencyPenalty = value }
    else if (field === 'presencePenalty') { options.presencePenalty = value }
    else if (field === 'repetitionPenalty') { options.repetitionPenalty = value }
    else if (field === 'maxTokens') { options.maxTokens = value }
    else if (field === 'seed') { options.seed = value }
    else if (field === 'stop') { options.stop = value }
    else if (field === 'user') { options.user = value }
    else if (field === 'responseFormat') { options.responseFormat = value }
    this.connectionOptions = options
  }

  private async pickImage(target: 'user' | 'assistant' | 'background'): Promise<void> {
    try {
      const picker = new photoAccessHelper.PhotoViewPicker()
      const result = await picker.select({ MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1 })
      if (result.photoUris.length === 0) { return }
      const localImage = await CharacterCardImport.copyImage(getContext(this), result.photoUris[0])
      if (target === 'user') this.userAvatar = localImage
      if (target === 'assistant') this.assistantAvatar = localImage
      if (target === 'background') this.chatBgImage = localImage
      this.status = '图片已选择，点击保存后生效'
    } catch (error) { this.status = `选择图片失败：${String(error)}` }
  }
}
