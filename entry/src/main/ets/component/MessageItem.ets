import { ChatMessage } from '../model/ChatMessage'
import { MessageRichView } from './MessageRichView'
import { MessageActionRequest, MessageActionType } from '../model/MessageActionRequest'
import { promptAction } from '@kit.ArkUI'
import { AppTheme } from './AppTheme'
import { imageDisplaySource } from '../service/ImageDisplay'

@Component
export struct MessageItem {
  @Prop message: ChatMessage
  @State showReasoning: boolean = false
  @State editing: boolean = false
  @Prop userAvatar: string = ''
  @Prop assistantAvatar: string = ''
  @Prop bubbleTransparency: number = 0
  @Prop showSystemPanel:boolean=true
  @StorageLink('appearanceRevision') appearanceRevision: number = 0
  @Prop busy: boolean = false
  @Prop canRegenerate: boolean = false
  @Link actionRequest: MessageActionRequest
  private editController: TextAreaController = new TextAreaController()
  private editDraft: string = ''

  build() {
    Row() {
      if (this.message.role === 'assistant') {
        this.avatar()
      } else {
        Blank().layoutWeight(1)
      }
      Column() {
        if (this.editing) {
          Column() {
            Text('\u7f16\u8f91\u8fd9\u6761\u6d88\u606f').fontSize(12).fontColor(AppTheme.muted).width('100%').margin({ bottom: 6 })
            TextArea({ text: this.editDraft, placeholder: '\u4fee\u6539\u6d88\u606f\u5185\u5bb9', controller: this.editController })
              .id(`messageEdit_${this.message.id}`)
              .fontSize(16).lineHeight(24).width('100%').height(132)
              .padding({ left: 8, right: 8, top: 8, bottom: 8 })
              .backgroundColor(AppTheme.surface).border({ width: 1, color: AppTheme.inputLine }).borderRadius(0)
              .onChange((value: string) => { this.editDraft = value })
            Row({ space: 8 }) {
              Button('\u53d6\u6d88', { type: ButtonType.Normal }).borderRadius(0).height(32)
                .id(`messageCancel_${this.message.id}`).enabled(!this.busy)
                .fontSize(13).fontColor(AppTheme.muted).backgroundColor(AppTheme.surfaceMuted)
                .onClick(() => { this.editing = false })
              Button(this.message.role === 'user' ? '保存并续写' : '保存', { type: ButtonType.Normal }).borderRadius(0).height(32).id(`messageSave_${this.message.id}`)
                .enabled(!this.busy)
                .fontSize(13).fontColor(Color.White).backgroundColor(AppTheme.accentFill)
                .onClick(() => { this.saveEdit() })
            }.margin({ top: 8 })
          }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .backgroundColor(this.bubbleColor(this.appearanceRevision)).id(`messageBubble_${this.message.id}`)
            .borderRadius(0).border({ width: 1, color: this.bubbleBorder(this.appearanceRevision) })
        } else {
          Column() {
            if (this.message.role === 'assistant' && this.message.agentName.length > 0) {
              Text(this.message.agentName).fontSize(12).fontWeight(FontWeight.Medium)
                .fontColor(this.message.agentColor || '#687986').width('100%').margin({ bottom: 6 })
            }
            if (this.message.legacyGenerated) {
              Text('旧版保留的历史生成内容').fontSize(12).fontColor(AppTheme.muted).width('100%').margin({bottom:8})
            }
            if (!this.message.isError && this.message.reasoning.trim().length > 0) {
              Text(this.showReasoning ? '\u6536\u8d77\u601d\u8003\u6458\u8981' : '\u67e5\u770b\u601d\u8003\u6458\u8981').fontSize(12).fontColor(AppTheme.muted)
                .width('100%').margin({ bottom: 8 }).onClick(() => { this.showReasoning = !this.showReasoning })
              if (this.showReasoning) {
                Text(this.message.reasoning).width('100%').fontSize(13).fontColor(AppTheme.muted).lineHeight(20)
                  .padding(8).backgroundColor(AppTheme.surfaceMuted).margin({ bottom: 8 })
              }
            }
            if (this.message.role === 'user' || this.message.isError) {
              Text(this.message.content).fontSize(16).lineHeight(24).width('100%')
                .fontColor(this.message.isError ? AppTheme.danger : AppTheme.ink)
            } else {
              MessageRichView({ content: this.message.content, messageKey: `${this.message.id}`, busy:this.busy,showSystemPanel:this.showSystemPanel,
                onChooseOption:(value:string)=>{this.chooseOption(value)} })
            }
          }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .backgroundColor(this.bubbleColor(this.appearanceRevision)).id(`messageBubble_${this.message.id}`)
            .borderRadius(0).border({ width: 1, color: this.bubbleBorder(this.appearanceRevision) })
        }
        this.actions()
      }.width('74%').alignItems(this.message.role === 'user' ? HorizontalAlign.End : HorizontalAlign.Start)
      if (this.message.role === 'user') {
        this.avatar()
      }
    }.width('100%').alignItems(VerticalAlign.Top)
      .padding({ left: 12, right: 12, top: 8, bottom: 4 })
  }

  private bubbleColor(revision: number): string {
    return AppTheme.transparentColor(this.message.isError ? AppTheme.errorBubble : this.message.role === 'user' ? AppTheme.userBubble : AppTheme.assistantBubble, this.bubbleTransparency)
  }

  private bubbleBorder(revision: number): string {
    return AppTheme.transparentColor(this.message.agentColor || AppTheme.line, this.bubbleTransparency)
  }

  private avatarUri(): string {
    return this.message.role === 'user' ? this.userAvatar : this.message.agentAvatar || this.assistantAvatar
  }

  // Read reactive props inside the builder: value parameters captured the first
  // URI and left already-mounted bubbles on their original image/placeholder.
  @Builder
  avatar() {
    if (this.avatarUri().length > 0) {
      Image(imageDisplaySource(this.avatarUri())).width(30).height(30).borderRadius(0).objectFit(ImageFit.Cover)
        .id(`messageAvatar_${this.message.id}`)
        .accessibilityText(this.message.role === 'user' ? '我的头像' : 'AI 头像')
        .margin({ left: this.message.role === 'user' ? 8 : 0, right: this.message.role === 'assistant' ? 8 : 0, top: 10 })
    } else {
      Text(this.message.role === 'user' ? '我' : this.message.agentSlot >= 0 ? `AI${this.message.agentSlot + 1}` : 'AI')
        .fontSize(11).fontColor(Color.White).textAlign(TextAlign.Center)
        .id(`messageAvatarPlaceholder_${this.message.id}`)
        .width(30).height(30).backgroundColor(this.message.role === 'user' ? '#2D6B5C' : this.message.agentColor || '#687986').borderRadius(0)
        .margin({ left: this.message.role === 'user' ? 8 : 0, right: this.message.role === 'assistant' ? 8 : 0, top: 10 })
    }
  }

  @Builder
  actions() {
    Row({ space: 3 }) {
      if (this.message.legacyGenerated) {
        this.actionLabel('删除历史回复', 'discardPending')
      } else {
      if (!this.message.isError) { this.actionLabel('编辑', 'edit') }
      if (this.message.role === 'assistant') {
        if (this.canRegenerate) { this.actionLabel(this.message.isError ? '重试' : '重写', 'regenerate') }
        if (!this.message.isError) {
        this.actionLabel('生图', 'image')
        }
      }
      Button('更多', { type: ButtonType.Normal }).height(32).fontSize(11).borderRadius(0)
        .padding({ left: 8, right: 8 }).fontColor(AppTheme.muted).backgroundColor(Color.Transparent)
        .id(`messageMore_${this.message.id}`).enabled(!this.busy)
        .bindMenu([
          { value: '文字整理', action: () => { if (this.message.role === 'assistant' && !this.message.isError) { this.trigger('proseTools') } else { promptAction.showToast({ message: '仅可整理AI正文' }) } } },
          { value: '生成原稿', action: () => { if (this.message.role === 'assistant' && !this.message.isError) { this.trigger('replyDrafts') } else { promptAction.showToast({ message: '仅AI正文有生成原稿' }) } } },
          { value: '从这里回退', action: () => this.trigger('rollback') },
          { value: '朗读这条消息', action: () => this.trigger('speak') },
          { value: '删除这条消息', action: () => this.trigger('delete') }
        ])
      }
    }.height(34).margin({ top: 2 })
  }

  @Builder
  actionLabel(label: string, action: MessageActionType) {
    Button(label, { type: ButtonType.Normal }).height(32).fontSize(11).borderRadius(0)
      .padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
      .id(`messageAction_${action}_${this.message.id}`)
      .accessibilityText(label).enabled(!this.busy).opacity(this.busy ? 0.4 : 0.85)
      .onClick(() => { this.trigger(action) })
      .gesture(LongPressGesture().onAction(() => { promptAction.showToast({ message: label }) }))
  }

  private trigger(action: MessageActionType): void {
    if (this.busy) { return }
    if (action === 'edit') {
      this.loadEditContent(this.message.content)
      return
    }
    const request = new MessageActionRequest()
    request.messageId = this.message.id
    request.action = action
    request.nonce = this.actionRequest.nonce + 1
    this.actionRequest = request
  }

  private chooseOption(value:string):void {
    if(this.busy){return}
    const request=new MessageActionRequest();request.messageId=this.message.id;request.action='chooseOption'
    request.content=value;request.nonce=this.actionRequest.nonce+1;this.actionRequest=request
  }

  private saveEdit(): void {
    const content = this.editDraft.trim()
    if (content.length === 0) { return }
    const request = new MessageActionRequest()
    request.messageId = this.message.id
    request.action = 'saveEdit'
    request.content = content
    request.nonce = this.actionRequest.nonce + 1
    this.actionRequest = request
    // Keep the editor visible until the parent has confirmed the RDB write and
    // refreshed the message list. If persistence fails, the user can correct
    // the draft instead of seeing an old bubble with no explanation.
  }

  private loadEditContent(value: string): void {
    this.editDraft = value
    this.editing = true
  }
}
