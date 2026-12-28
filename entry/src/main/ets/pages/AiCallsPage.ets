import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { AiCallContext,AiCallRecord,AiDataReference } from '../model/AiCallRecord'
import { aiRequestScopeLabel } from '../model/AiRequestTask'
import { ConversationStore } from '../service/ConversationStore'
import { AiCallStore } from '../service/AiCallStore'
import { AiReplyInspection, InspectedReplyMessage, ReplyPromptSection, readReplyInspection, replyInspectionEnabled,
  setReplyInspection } from '../model/AiReplyInspection'
interface AiCallsParams {conversationId?:string;storyId?:string;sourceId?:string;writingStyleId?:string}
@Entry
@Component
struct AiCallsPage {
  @State rows:AiCallRecord[]=[]
  @State selected:string=''
  @State status:string=''
  @State busy:boolean=false
  @State more:boolean=false
  @State inspecting: boolean = false
  @State inspection: AiReplyInspection | undefined = undefined
  @State inspectionTab: number = 0
  private context:AiCallContext=new AiCallContext()
  private store:AiCallStore|undefined
  private owner:ConversationStore|undefined
  private visible:boolean=true
  aboutToAppear():void{
    this.visible=true
    const params=router.getParams() as AiCallsParams
    this.context.conversationId=params?.conversationId??'';this.context.storyId=params?.storyId??'';this.context.sourceId=params?.sourceId??''
    this.context.writingStyleId=params?.writingStyleId??''
    this.inspecting = replyInspectionEnabled(this.context.conversationId)
    this.load()
  }
  aboutToDisappear():void{this.visible=false;if(!this.busy){this.owner?.close()}}
  private label(row:AiCallRecord):string{
    const state=row.status==='started'?'进行中／未记录结束':row.status==='completed'?'已返回':row.status==='cancelled'?'已取消':row.status==='fallback'?'已降级':'未完成'
    return `${state} · ${row.milliseconds/1000} 秒 · ${new Date(row.startedAt).toLocaleString()}`
  }
  build(){
    Column(){
      PageHeader({title:'AI 调用记录',subtitle:this.context.writingStyleId?'仅这份全局文风':this.context.conversationId?'仅当前会话':'仅当前原作来源',back:true,onBack:()=>router.back(),action:'刷新',actionId:'aiCallsRefresh',onAction:()=>this.load()})
      if (this.context.conversationId) {
        Row({ space: 12 }) {
          Column({ space: 4 }) {
            Text('检查正文请求').fontSize(14).fontColor(AppTheme.ink)
            Text(this.inspecting ? '临时保留本会话最近 4 次正文请求' : '开启后可看指令、发送的消息和返回正文')
              .fontSize(12).fontColor(AppTheme.muted).lineHeight(18)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.inspecting }).id('aiCallsInspect').selectedColor(AppTheme.accent)
            .accessibilityText('检查正文请求').onChange((enabled: boolean) => this.toggleInspection(enabled))
        }.width('100%').padding({ left: 20, right: 20, top: 8, bottom: 12 })
          .border({ width: { bottom: 1 }, color: AppTheme.line })
      }
      if(this.status){Text(this.status).id('aiCallsStatus').fontColor(AppTheme.muted).fontSize(13).width('100%').padding(20)}
      Scroll(){
        Column(){
          ForEach(this.rows,(row:AiCallRecord)=>{
            Column({space:8}){
              Text(`${aiRequestScopeLabel(row.scope)} · ${row.model}`).fontSize(15).fontColor(AppTheme.ink).width('100%')
              Text(this.label(row)).fontSize(12).fontColor(AppTheme.muted).width('100%')
              Text(`输入 ${row.inputCharacters} 字符 · 返回 ${row.outputCharacters} 字符 · 输出预算 ${row.outputBudget} Token`)
                .fontSize(12).fontColor(AppTheme.muted).width('100%')
              if(row.usage!==undefined){
                Text(`服务返回 Token：输入 ${row.usage.prompt_tokens??'未提供'} · 输出 ${row.usage.completion_tokens??'未提供'} · 合计 ${row.usage.total_tokens??'未提供'}`)
                  .fontSize(12).fontColor(AppTheme.muted).width('100%')
              }
              if(row.diagnostic){Text(row.diagnostic).fontSize(13).fontColor(AppTheme.ink).width('100%')}
              Text(this.selected === row.id ? '收起详情 ▴' : '查看详情 ▾').fontSize(13).fontColor(AppTheme.accent)
                .id(`aiCallSources_${row.id}`).width('100%').padding({ top: 6, bottom: 6 }).onClick(() => this.openDetails(row.id))
              if(this.selected===row.id){
                if (this.inspection !== undefined && this.inspection.id === row.id) {
                  this.inspectionDetails(this.inspection)
                } else if (row.scope === 'conversation-reply' && this.inspecting) {
                  Text('这条请求没有临时快照').fontSize(12).fontColor(AppTheme.muted).width('100%')
                }
                Text(`资料来源 ${row.context.references.length} 项`).fontSize(13).fontColor(AppTheme.ink).width('100%')
                if(row.context.writingStyleId){Text('全局文风 '+row.context.writingStyleId).fontSize(12).fontColor(AppTheme.muted).width('100%')}
                Text(`会话 ${row.context.conversationId||'无（原作任务）'}\n背景 ${row.context.storyId} / ${row.context.sourceId||'由下列引用标明'}\n分支 ${row.context.branchId||'无'} · 版本 ${row.context.branchVersion}\n时点 ${row.context.storyTime??'未知'} · 本轮消息 ${row.context.inputMessageId||'无'}`)
                  .fontSize(12).lineHeight(20).fontColor(AppTheme.muted).copyOption(CopyOptions.LocalDevice).width('100%')
                ForEach(row.context.references,(ref:AiDataReference)=>{
                  Text(`${ref.kind} · ${ref.id}${ref.sourceId?' · 来源 '+ref.sourceId:''}${ref.revision?' · 修订 '+ref.revision:''}${ref.end>ref.start?' · 区间 '+ref.start+'～'+ref.end:''}`)
                    .fontSize(12).lineHeight(19).fontColor(AppTheme.ink).copyOption(CopyOptions.LocalDevice).width('100%')
                },(ref:AiDataReference)=>JSON.stringify(ref))
              }
            }.width('100%').alignItems(HorizontalAlign.Start).padding({top:16,bottom:16}).border({width:{bottom:1},color:AppTheme.line})
          },(row:AiCallRecord)=>`${row.id}_${row.status}_${row.milliseconds}`)
          if(this.more){Button('加载更早记录',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy).onClick(()=>this.load(true))}
        }.width('100%').padding({left:20,right:20,bottom:20})
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  private inspectionDetails(snapshot: AiReplyInspection) {
    Column({ space: 8 }) {
      Row({ space: 16 }) {
        this.inspectionTabButton('指令来源', 0)
        this.inspectionTabButton('实际消息', 1)
        this.inspectionTabButton('模型返回', 2)
      }.width('100%')
      if (this.inspectionTab === 0) {
        Text('拼装时的分段。压缩后实际发送的内容见「实际消息」。')
          .fontSize(12).fontColor(AppTheme.muted).width('100%')
        ForEach(snapshot.sections, (section: ReplyPromptSection, index: number) => {
          this.inspectionText(`${index + 1}. ${section.label}`, section.content.trim())
        }, (_section: ReplyPromptSection, index: number) => index.toString())
      } else if (this.inspectionTab === 1) {
        ForEach(snapshot.messages, (message: InspectedReplyMessage, index: number) => {
          this.inspectionText(`${index + 1}. ${message.role}`, message.content)
        }, (_message: InspectedReplyMessage, index: number) => index.toString())
      } else if (snapshot.response) {
        this.inspectionText('返回正文', snapshot.response)
      } else {
        Text('暂无可显示的返回正文').fontSize(12).fontColor(AppTheme.muted).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 10 })
      .border({ width: { bottom: 1 }, color: AppTheme.line })
  }

  @Builder
  private inspectionTabButton(label: string, tab: number) {
    Button(label, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
      .fontSize(13).fontColor(this.inspectionTab === tab ? AppTheme.accent : AppTheme.ink)
      .fontWeight(this.inspectionTab === tab ? FontWeight.Bold : FontWeight.Normal)
      .constraintSize({ minHeight: 40 }).id(`aiCallInspectionTab${tab}`).onClick(() => { this.inspectionTab = tab })
  }

  @Builder
  private inspectionText(label: string, content: string) {
    Column({ space: 4 }) {
      Text(`${label} · ${content.length} 字符`).fontSize(12).fontColor(AppTheme.muted).width('100%')
      Text(content).fontSize(13).fontColor(AppTheme.ink).lineHeight(20).width('100%')
        .copyOption(CopyOptions.LocalDevice)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private toggleInspection(enabled: boolean): void {
    setReplyInspection(this.context.conversationId, enabled)
    this.inspecting = replyInspectionEnabled(this.context.conversationId)
    this.inspection = readReplyInspection(this.context.conversationId, this.selected)
  }

  private openDetails(id: string): void {
    this.selected = this.selected === id ? '' : id
    this.inspectionTab = 0
    this.inspection = readReplyInspection(this.context.conversationId, this.selected)
  }

  private async load(append:boolean=false):Promise<void>{
    if(this.busy){return};this.busy=true
    try{
      if(this.store===undefined){this.owner=new ConversationStore(getContext(this));this.store=await this.owner.getAiCalls()}
      const result=await this.store.list(this.context,append?this.rows[this.rows.length-1]:undefined)
      this.rows=append?[...this.rows,...result]:result;this.more=result.length===100;this.status=this.rows.length?'':'暂无调用记录'
      this.inspection = readReplyInspection(this.context.conversationId, this.selected)
    }catch(error){this.status=error instanceof Error?error.message:'记录读取失败，请重试'}finally{this.busy=false;if(!this.visible){await this.owner?.close()}}
  }
}
