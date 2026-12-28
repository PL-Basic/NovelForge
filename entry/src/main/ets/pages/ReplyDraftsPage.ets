import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { ConversationStore } from '../service/ConversationStore'
import { ReplyDraft } from '../model/ReplyDraft'
import { ReplyLengthRange } from '../service/ReplyLengthPolicy'

interface ReplyDraftRoute { conversationId?: string; messageId?: number }

@Entry
@Component
struct ReplyDraftsPage {
  @State status: string = '正在读取原稿…'
  @State drafts: ReplyDraft[] = []
  @State selected: number = 0
  @State versionLabel: string = ''
  @State generatedText: string = ''
  @State currentText: string = ''
  @State showCurrent: boolean = false
  @State saving:boolean=false
  private conversationId:string=''
  private messageId:number=0
  private store: ConversationStore | undefined
  private operation: Promise<void> | undefined
  private disposed: boolean = false

  aboutToAppear(): void { this.operation = this.load() }
  aboutToDisappear(): void { this.disposed = true; this.release().catch(() => console.error('生成原稿页面关闭失败')) }
  private async release(): Promise<void> { await this.operation; await this.store?.close() }

  private async load(): Promise<void> {
    try {
      const params = router.getParams() as ReplyDraftRoute
      if (!params?.conversationId || !Number.isSafeInteger(params.messageId) || (params.messageId ?? 0) <= 0) { throw new Error('消息定位无效') }
      this.store = new ConversationStore(getContext(this))
      this.conversationId=params.conversationId;this.messageId=params.messageId!
      const archive = await (await this.store.getReplyDrafts()).read(params.conversationId, params.messageId!)
      if (this.disposed) { return }
      if (archive === undefined) { this.status = '这条消息没有生成原稿记录。旧消息、开场白和未接入归档的生成不会补造原稿。'; return }
      this.drafts = archive.drafts; this.generatedText = archive.generatedText; this.currentText = archive.currentText
      this.versionLabel = `生成时 v${archive.generatedRevision} · 当前 v${archive.currentRevision}`
      this.status = `已读取 ${archive.drafts.length} 次模型返回。可查看初稿或修订稿，并选择作为当前正文。`
    } catch (_) { if (!this.disposed) { this.status = '原稿读取或校验失败，请返回重试；未展示未确认的原稿。' } }
  }

  build() {
    Column() {
      PageHeader({ title: '生成原稿', subtitle: this.versionLabel || '单AI正文 · 原样留存', back: true, onBack: () => router.back() })
      Text(this.status).id('replyDraftStatus').fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
        .padding({ left: 18, right: 18, bottom: 12 })
      if (this.drafts.length > 0) {
        if(!this.showCurrent&&this.drafts[this.selected].content!==this.currentText){
          Button(this.saving?'正在采用':'采用这份作为正文',{type:ButtonType.Normal}).id('replyDraftAdopt').height(44).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .enabled(!this.saving).onClick(()=>{this.operation=this.adopt()})
        }
        Row({ space: 8 }) {
          ForEach(this.drafts, (_draft: ReplyDraft, index: number) => {
            Button(index === 0 ? '模型初稿' : '模型修订稿', { type: ButtonType.Normal }).height(36).fontSize(12).borderRadius(0)
              .id(`replyDraftTab_${index}`).backgroundColor(this.selected === index && !this.showCurrent ? AppTheme.accent : AppTheme.accentSoft)
              .fontColor(this.selected === index && !this.showCurrent ? Color.White : AppTheme.accent)
              .onClick(() => { this.selected = index; this.showCurrent = false })
          })
          Button('当前正文', { type: ButtonType.Normal }).height(36).fontSize(12).borderRadius(0).id('replyDraftCurrent')
            .backgroundColor(this.showCurrent ? AppTheme.accentFill : AppTheme.accentSoft).fontColor(this.showCurrent ? Color.White : AppTheme.accent)
            .onClick(() => { this.showCurrent = true })
        }.width('100%').padding({ left: 18, right: 18, bottom: 10 })
        Scroll() {
          Column({ space: 10 }) {
            Text(this.showCurrent ? '当前正式正文；后续聊天使用此版本。' :
              `${this.drafts[this.selected].model} · ${new ReplyLengthRange().count(this.drafts[this.selected].content)} 字 · ${this.drafts[this.selected].milliseconds}ms · 结束：${this.drafts[this.selected].finishReason || '未提供'}`)
              .id('replyDraftMetadata').fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
            if (!this.showCurrent && this.drafts[this.selected].content !== this.generatedText) {
              Text('这份模型返回与生成时保存的正式正文不同，期间有修订或局部处理。').fontSize(12).fontColor(AppTheme.muted).width('100%')
            }
            Text(this.showCurrent ? this.currentText : this.drafts[this.selected].content).id('replyDraftBody')
              .fontSize(15).lineHeight(25).fontColor(AppTheme.ink).copyOption(CopyOptions.LocalDevice).width('100%').padding(12).backgroundColor(AppTheme.surface)
          }.width('100%').padding({ left: 18, right: 18, bottom: 24 })
        }.layoutWeight(1).width('100%').align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  private async adopt():Promise<void>{
    if(!this.store||this.saving||this.showCurrent){return};this.saving=true
    try{const text=this.drafts[this.selected].content;await this.store.editMessageAndWithdraw(this.conversationId,this.messageId,text,this.currentText)
      this.currentText=text;this.status='已采用，后续资料将依据当前正文重新整理；两份生成原稿仍保留'
    }catch(error){this.status=error instanceof Error?error.message:'采用失败，当前正文保留'}finally{this.saving=false}
  }
}
