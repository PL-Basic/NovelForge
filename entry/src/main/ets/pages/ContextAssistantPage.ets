import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { ConversationStore } from '../service/ConversationStore'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiConnectionProfile } from '../service/AiConnectionProfiles'
import { ContextAssistantSettings, ContextAssistantRun, ContextSelection } from '../model/ContextAssistant'

@Entry
@Component
struct ContextAssistantPage {
  @State assistantOn: boolean = false
  @State profiles: AiConnectionProfile[] = []
  @State profileId: string = ''
  @State fallbackProfileId: string = ''
  @State dailyLimit: string = '100'
  @State maxTokens: string = '768'
  @State timeoutSeconds: string = '0'
  @State failureMode: number = 0
  @State today: number = 0
  @State runs: ContextAssistantRun[] = []
  @State details: number = 0
  @State section: number = 0
  private scroller: Scroller = new Scroller()
  @State status: string = ''
  @State loaded: boolean = false
  @State busy: boolean = false
  private store: ConversationStore | undefined
  private work: Promise<void> = Promise.resolve()
  private leaving: boolean = false

  aboutToAppear(): void { this.run('load') }
  aboutToDisappear(): void {
    this.leaving=true
    this.work.finally(async()=>await this.store?.close()).catch(()=>console.error('资料助手设置页关闭失败'))
  }
  build() {
    Column() {
      PageHeader({ title: '聊天资料助手', back: true, onBack:()=>router.back() })
      Row({space:24}) {
        this.sectionTab('连接',0,'contextAssistantConnectionTab')
        this.sectionTab('预算',1,'contextAssistantBudgetTab')
        this.sectionTab('调用记录',2,'contextAssistantRecordsTab')
      }.width('100%').padding({left:20,right:20}).border({width:{bottom:1},color:AppTheme.line})
      Scroll(this.scroller) {
        Column({space:16}) {
          if(this.section===0){this.connectionsView()}
          else if(this.section===1){this.budgetView()}
          else{this.recordsView()}
          if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.accent).width('100%').id('contextAssistantStatus')}
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
      if(this.section!==2){
        Row(){
          Button('保存设置',{type:ButtonType.Normal}).height(48).width('100%').borderRadius(0)
            .backgroundColor(AppTheme.accentFill).fontColor(Color.White).id('contextAssistantSave')
            .enabled(this.loaded&&!this.busy).onClick(()=>this.run('save'))
        }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  private sectionTab(label:string,value:number,id:string){
    Text(label).fontSize(15).fontWeight(this.section===value?FontWeight.Medium:FontWeight.Normal)
      .fontColor(this.section===value?AppTheme.accent:AppTheme.muted).height(48)
      .border({width:{bottom:this.section===value?2:0},color:AppTheme.accent}).id(id)
      .onClick(()=>{this.section=value;this.scroller.scrollTo({xOffset:0,yOffset:0})})
  }
  @Builder
  private connectionsView(){
    Row({space:12}){
      Column({space:4}){
        Text('自动选资料').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Toggle({type:ToggleType.Switch,isOn:this.assistantOn}).selectedColor(AppTheme.accent).id('contextAssistantEnabled')
        .enabled(this.loaded&&!this.busy).onChange((value:boolean)=>this.assistantOn=value)
    }.width('100%').padding({bottom:16}).border({width:{bottom:1},color:AppTheme.line})
    Text('额外调用模型，可能计费').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('contextAssistantScope')
    if(this.profiles.length>0){
      Text('资料选择模型').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select(this.profileOptions()).selected(this.profiles.findIndex((item)=>item.id===this.profileId))
        .value(this.profileLabel(this.profileId,'选择已保存的连接')).width('100%').height(46).borderRadius(0)
        .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
        .enabled(this.loaded&&!this.busy).id('contextAssistantProfile').onSelect((index:number)=>{
          this.profileId=this.profiles[index].id
        })
      Text('备用模型').fontSize(14).fontColor(AppTheme.ink).width('100%').padding({top:8})
      Select([{value:'不使用备用模型'},...this.fallbackOptions()])
        .selected(this.fallbackProfiles().findIndex((item)=>item.id===this.fallbackProfileId)+1)
        .value(this.profileLabel(this.fallbackProfileId,'不使用备用模型')).width('100%').height(46).borderRadius(0)
        .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
        .enabled(this.loaded&&!this.busy).id('contextAssistantFallback').onSelect((index:number)=>{
          this.fallbackProfileId=index===0?'':this.fallbackProfiles()[index-1].id
        })
    }else{
      Text('暂无 AI 连接').fontSize(14).fontColor(AppTheme.muted).width('100%')
    }
    Row({space:20}){
      Button('管理 AI 连接 ›',{type:ButtonType.Normal}).height(44).padding({left:0,right:8}).borderRadius(0)
        .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('contextAssistantConnections')
        .onClick(()=>router.pushUrl({url:'pages/SettingsPage',params:{section:'chat'}}))
      Button('刷新连接',{type:ButtonType.Normal}).height(44).padding({left:0,right:8}).borderRadius(0)
        .backgroundColor(Color.Transparent).fontColor(AppTheme.muted).enabled(!this.busy).id('contextAssistantReloadProfiles').onClick(()=>this.run('profiles'))
    }.width('100%')
  }
  @Builder
  private budgetView(){
    Text('请求预算').fontSize(20).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
    this.numberField('每日最多调用次数','contextAssistantDaily')
    this.numberField('每次输出预算（Token）','contextAssistantTokens')
    this.numberField('等待秒数（0 为不限时）','contextAssistantTimeout')
    Text('选择失败时').fontSize(14).fontColor(AppTheme.ink).width('100%').padding({top:8})
    Select([{value:'继续聊天，使用本地资料'},{value:'暂停本轮，由我检查配置'}]).selected(this.failureMode)
      .value(this.failureMode===0?'继续聊天，使用本地资料':'暂停本轮，由我检查配置')
      .width('100%').height(46).borderRadius(0).fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
      .enabled(this.loaded&&!this.busy).id('contextAssistantFailure').onSelect((index:number)=>this.failureMode=index)
  }
  @Builder
  private recordsView(){
    Row(){
      Column({space:5}){
        Text('今日助手请求').fontSize(13).fontColor(AppTheme.muted)
        Text(`${this.today} 次`).fontSize(28).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).id('contextAssistantCount')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button('刷新',{type:ButtonType.Normal}).height(44).borderRadius(0).padding({left:12,right:0})
        .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy).id('contextAssistantRefresh').onClick(()=>this.run('records'))
    }.width('100%').padding({bottom:16}).border({width:{bottom:1},color:AppTheme.line})
    Text('最近 20 次调用').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
    if(this.runs.length===0){Text('尚无请求记录').fontSize(14).fontColor(AppTheme.muted).width('100%').padding({top:8,bottom:20})}
    ForEach(this.runs,(item:ContextAssistantRun)=>{
      Column({space:7}){
        Row({space:12}){
          Text(item.model||'未记录模型').fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
          Text(item.status==='completed'?'已完成':item.status==='pending'?'处理中':'未完成').fontSize(12).fontColor(AppTheme.muted)
        }.width('100%')
        Text(`${new Date(item.createdAt).toLocaleString()} · ${(item.milliseconds/1000).toFixed(1)} 秒${item.parentRunId>0?' · 备用接手':''}`)
          .fontSize(12).fontColor(AppTheme.muted).width('100%')
        if(item.note){Text(item.note).fontSize(13).lineHeight(20).fontColor(AppTheme.muted).maxLines(this.details===item.id?1000000:2).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')}
        if(this.details===item.id){Text(this.describe(item)).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.InApp).id(`contextAssistantRunDetails_${item.id}`)}
        Text(this.details===item.id?'收起详情 ∧':'查看详情 ∨').fontSize(13).fontColor(AppTheme.accent)
      }.width('100%').padding({top:12,bottom:16}).border({width:{bottom:1},color:AppTheme.line}).alignItems(HorizontalAlign.Start)
        .id(`contextAssistantRun_${item.id}`).onClick(()=>this.details=this.details===item.id?0:item.id)
    },(item:ContextAssistantRun)=>`${item.id}`)
    Button('清理中断记录',{type:ButtonType.Normal}).height(44).borderRadius(0).padding({left:0,right:12})
      .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy).id('contextAssistantClearStalled').onClick(()=>this.run('recover'))
  }
  private profileLabel(id:string,empty:string):string{
    const profile=this.profiles.find((item)=>item.id===id)
    return profile?`${profile.name} · ${profile.model}`:id?'所选连接已不可用，请重新选择':empty
  }
  @Builder
  numberField(label:string,id:string){
    Text(label).fontSize(14).fontColor(AppTheme.ink).width('100%')
    // 直接读取状态，保证异步载入和切换分区后仍显示实际保存值。
    TextInput({text:id==='contextAssistantDaily'?this.dailyLimit:id==='contextAssistantTokens'?this.maxTokens:this.timeoutSeconds})
      .id(id).type(InputType.Number).height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).padding({left:12,right:12}).enabled(this.loaded && !this.busy)
      .onChange((text:string)=>{if(id==='contextAssistantDaily'){this.dailyLimit=text}else if(id==='contextAssistantTokens'){this.maxTokens=text}else{this.timeoutSeconds=text}})
  }
  private profileOptions():SelectOption[]{return this.profiles.map((item:AiConnectionProfile):SelectOption=>({value:`${item.name} · ${item.model}`}))}
  private fallbackProfiles():AiConnectionProfile[]{return this.profiles.filter((item)=>item.id!==this.profileId)}
  private fallbackOptions():SelectOption[]{return this.fallbackProfiles().map((item:AiConnectionProfile):SelectOption=>({value:`${item.name} · ${item.model}`}))}
  private describe(item:ContextAssistantRun):string{
    if(!item.selection){return item.note || '请求尚未返回，未自动重试'}
    if(item.status==='failed'){return `已保存的接口返回（仅供查看，不作为剧情）：\n${item.selection}`}
    try{const selection=JSON.parse(item.selection) as ContextSelection
      if(!Array.isArray(selection.objectIds)){return `已保存的资料选择：\n${item.selection}`}
      return `对象 ID：${selection.objectIds.join('、') || '无'}\n检索词：${selection.query || '沿用当前发言'}\n理由：${selection.reason}\n分支：${selection.branchId} · 时间：${selection.storyTime ?? '未知'}\n输入/输出字符：${item.inputChars}/${item.outputChars}`}
    catch(_){return `已保存的资料选择：\n${item.selection}`}
  }
  private run(action:string):void{
    if(this.busy || this.leaving){return};this.busy=true;this.work=this.perform(action)
  }
  private async perform(action:string):Promise<void>{
    try{
      if(this.store===undefined){this.store=new ConversationStore(getContext(this));await this.store.init()}
      const assistant=await this.store.getContextAssistant()
      if(action==='save'){
        if(!this.loaded){throw new Error('请先读取设置')}
        const value=new ContextAssistantSettings();value.enabled=this.assistantOn;value.profileId=this.profileId
        value.fallbackProfileId=this.fallbackProfileId
        value.dailyLimit=Number(this.dailyLimit.trim() || 'NaN');value.maxTokens=Number(this.maxTokens.trim() || 'NaN')
        value.timeoutSeconds=Number(this.timeoutSeconds.trim() || 'NaN');value.failureMode=this.failureMode===0?'local':'stop'
        const doc=await AiConnectionStore.get(getContext(this)).load()
        if(value.enabled && !doc.profiles.some((item)=>item.id===value.profileId)){throw new Error('所选连接已删除，请刷新后重新选择')}
        if(value.fallbackProfileId && !doc.profiles.some((item)=>item.id===value.fallbackProfileId)){throw new Error('备用连接已删除，请刷新后重新选择')}
        await assistant.saveSettings(value);this.status='已保存，下次发送时生效'
      }
      if(action==='load'){
        const value=await assistant.settings();this.assistantOn=value.enabled;this.profileId=value.profileId
        this.fallbackProfileId=value.fallbackProfileId
        this.dailyLimit=`${value.dailyLimit}`;this.maxTokens=`${value.maxTokens}`;this.timeoutSeconds=`${value.timeoutSeconds}`
        this.failureMode=value.failureMode==='local'?0:1
      }
      if(action==='load' || action==='profiles'){
        // Keep only display metadata in the view, never retain hydrated keys here.
        const doc=await AiConnectionStore.get(getContext(this)).load()
        this.profiles=doc.profiles.map((item)=>new AiConnectionProfile(item.id,item.name,item.provider,'',item.model))
      }
      if(action==='recover'){await assistant.clearStalled();this.status='已清理超过两分钟的中断记录；未重发请求，也未返还计数'}
      this.today=await assistant.todayCount();this.runs=await assistant.recent();this.loaded=true
    }catch(error){if(!this.leaving){this.status=error instanceof Error?error.message:'操作未完成，请重试'}}
    finally{if(!this.leaving){this.busy=false}}
  }
}
