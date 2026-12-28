import { router, promptAction } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { NavigationEntry } from '../component/NavigationEntry'
import { ConversationStore } from '../service/ConversationStore'
import { MemoryEditorialStore, EditorialScope, EditorialRecord, EditorialData, EditorialDraft, EditorialChoice, EditorialHistory, EditorialPending, EditorialSummary, EditorialSource } from '../service/MemoryEditorialStore'
import { activeAiConnection, AiConnectionDocument } from '../service/AiConnectionProfiles'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { CloudAutoMemoryProvider } from '../service/AutomaticNarrativeMemory'
import { callContext } from '../service/AiCallContext'
import { resolveAutomaticMemoryConfig } from '../service/AutomaticMemorySettingsStore'
import { RagStore } from '../service/RagStore'

interface EditorialRoute { conversationId?: string; storyId?: string; sourceId?: string; kind?: string }

@Entry
@Component
struct MemoryEditorialPage {
  @State records: EditorialRecord[] = []
  @State history: EditorialHistory[] = []
  @State query: string = ''
  @State status: string = ''
  @State busy: boolean = false
  @State more: boolean = false
  @State moreHistory: boolean = false
  @State section: number = -1
  @State loaded: boolean = false
  @State historyLoading: boolean = false
  @State selected: EditorialRecord | undefined = undefined
  @State adding: boolean = false
  @State attribute: string = ''
  @State value: string = ''
  @State basis: number = 0
  @State temporal: number = 0
  @State eventId: number = 0
  @State untilId: number = 0
  @State knowerId: number = 0
  @State referenceQuery: string = ''
  @State events: EditorialChoice[] = []
  @State people: EditorialChoice[] = []
  @State play: boolean = true
  @State revision: number = 0
  @State summary:EditorialSummary=new EditorialSummary()
  @State pending:EditorialPending[]=[]
  @State morePending:boolean=false
  @State subjectId:number=0
  @State pendingRecord:EditorialPending|undefined=undefined
  @State sourceRecord:EditorialSource|undefined=undefined
  @State choosingSource:boolean=false
  @State sourceRows:EditorialSource[]=[]
  @State sourceQuery:string=''
  @State sourceMore:boolean=false
  @State sourceQuote:string=''
  private scope: EditorialScope = new EditorialScope()
  private store: ConversationStore | undefined
  private editor: MemoryEditorialStore | undefined
  private scroller: Scroller = new Scroller()
  private active: boolean = true
  private work: Promise<void> = Promise.resolve()

  aboutToAppear(): void {
    const p=router.getParams() as EditorialRoute;this.play=p?.kind!=='canon'
    this.scope.kind=this.play?'play':'canon';this.scope.owner=this.play?p?.conversationId??'':p?.storyId??'';this.scope.source=this.play?'':p?.sourceId??''
    this.work=this.load()
  }
  aboutToDisappear(): void { this.active=false;this.work.finally(async()=>await this.store?.close()).catch(()=>{}) }

  onBackPress(): boolean {
    if (this.selected === undefined && !this.choosingSource && this.section === -1) { return false }
    this.back(); return true
  }

  private back(): void {
    if (this.selected !== undefined) {
      this.choosingSource = this.sourceRecord !== undefined
      this.selected = undefined; this.pendingRecord = undefined; this.sourceRecord = undefined; this.adding = false
    } else if (this.choosingSource) {
      this.choosingSource = false
    } else if (this.section !== -1) {
      this.section = -1
    } else { router.back(); return }
    this.status = ''; this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  private pageTitle(): string {
    if (this.choosingSource) { return '选择聊天原文' }
    if (this.sourceRecord !== undefined) { return '从聊天原文补充资料' }
    if (this.selected !== undefined) { return this.pendingRecord !== undefined ? '处理待核对资料' : this.adding ? '补充资料' : '修改资料' }
    if (this.section === 1) { return '查阅资料' }
    if (this.section === 2) { return '待核对资料' }
    if (this.section === 3) { return '整理与修复' }
    if (this.section === 4) { return '修改记录' }
    return this.play ? '游玩档案' : '原作背景档案'
  }

  private openSection(section: number): void {
    this.section = section; this.status = ''; this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
    if (section === 4) { this.work = this.loadHistory() }
  }

  build() {
    Column() {
      PageHeader({ title: this.pageTitle(), subtitle: this.play ? '仅影响当前会话的游玩线' : '同一背景来源的会话共用',
        back: true, onBack: () => this.back() })
      if(this.busy){LoadingProgress().width(24).height(24)}
      if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').padding({left:20,right:20,bottom:8}).id('memoryEditorStatus')}
      Scroll(this.scroller) {
        Column({space:14}) {
          if (!this.loaded) {
            Text('正在读取档案…').fontSize(14).fontColor(AppTheme.muted).id('memoryEditorLoading')
            if (this.status && !this.busy) {
              Button('重新读取', { type: ButtonType.Normal }).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
                .id('memoryEditorReload').onClick(() => { this.status = ''; this.work = this.load() })
            }
          } else if (this.choosingSource) { this.sourceView() }
          else if (this.selected !== undefined) { this.editView() }
          else if (this.section === 1) { this.listView() }
          else if (this.section === 2) { this.pendingView() }
          else if (this.section === 3) { this.organizerView() }
          else if (this.section === 4) { this.historyView() }
          else { this.overviewView() }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      if (this.selected !== undefined && !this.choosingSource) {
        Row() {
          Button(this.pendingRecord !== undefined ? '保存并补入' : '保存资料', { type: ButtonType.Normal })
            .id('memoryEditorSave').height(48).width('100%').borderRadius(0).backgroundColor(AppTheme.accentFill).fontColor(Color.White)
            .enabled(!this.busy).onClick(() => { this.work = this.save() })
        }.width('100%').padding({ left: 20, right: 20, top: 10, bottom: 14 }).border({ width: { top: 1 }, color: AppTheme.line })
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder private countsView() {
    Text(`已保存 ${this.summary.saved} 项${this.play ? ` · 未处理来源 ${this.summary.unprocessed} 条 · 待核对 ${this.summary.pending} 项` : ''}`)
      .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('memoryEditorCounts')
  }
  @Builder private overviewView() {
    Column({ space: 10 }) {
      Text('已整理资料').fontSize(14).fontColor(AppTheme.muted).width('100%')
      Text(`${this.summary.saved}`).fontSize(34).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
      this.countsView()
    }.width('100%').padding({ top: 4, bottom: 20 }).border({ width: { bottom: 1 }, color: AppTheme.line })
    Column({ space: 10 }) {
      NavigationEntry({ title: '查阅资料', controlId: 'memoryEditorBrowse', disabled: this.busy,
        onOpen: () => this.openSection(1) })
      if (this.play) {
        NavigationEntry({ title: '待核对资料', detail: this.summary.pending > 0 ? `${this.summary.pending} 项待核对` : '暂无待核对资料', controlId: 'memoryEditorPending', disabled: this.busy,
          onOpen: () => this.openSection(2) })
        NavigationEntry({ title: '整理与修复', controlId: 'memoryEditorOrganize', disabled: this.busy,
          onOpen: () => this.openSection(3) })
        NavigationEntry({ title: '从聊天原文补充', controlId: 'memoryEditorFromSource', disabled: this.busy,
          onOpen: () => { this.sourceQuery = ''; this.work = this.loadSources() } })
      }
      NavigationEntry({ title: '修改记录', controlId: 'memoryEditorHistory', disabled: this.busy,
        onOpen: () => this.openSection(4) })
    }.width('100%')
  }
  @Builder private organizerView() {
    this.countsView()
    if (this.summary.unprocessed > 0) {
      Text('从已保存进度继续整理原消息，完成后存入本会话档案。').fontSize(14).lineHeight(23).fontColor(AppTheme.muted).width('100%')
      if (this.summary.lastFailure) { Text(`最近未完成原因：${this.summary.lastFailure}`).id('memoryEditorFailure').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%') }
      Button('整理未处理消息（可能产生费用）', { type: ButtonType.Normal }).id('memoryEditorProcess')
        .height(48).width('100%').borderRadius(0).backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy)
        .onClick(() => { this.work = this.retryPending(false) })
    } else {
      Text('当前没有未处理来源。').fontSize(14).fontColor(AppTheme.muted).width('100%')
    }
    NavigationEntry({ title: '自动整理设置', controlId: 'memoryEditorSettings', disabled: this.busy,
      onOpen: () => router.pushUrl({ url: 'pages/AutomaticMemorySettingsPage' }) })
    NavigationEntry({ title: '修复本会话检索', detail:'不调用 AI',controlId: 'memoryEditorRepair', disabled: this.busy,
      onOpen: () => { this.work = this.repairIndexes() } })
  }
  @Builder private pendingView() {
    this.countsView()
    if (this.summary.pending > 0) {
        Text('先补入已保存返回，无需调用模型；仍需处理的条目可对照原文修改。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('memoryEditorIncomplete')
        Button('从已保存返回补入',{type:ButtonType.Normal}).id('memoryEditorRecover').borderRadius(0).enabled(!this.busy)
          .height(48).width('100%').backgroundColor(AppTheme.accentFill).fontColor(Color.White)
          .onClick(()=>{this.work=this.recover()})
        Button('重新请求结构化（可能产生费用）',{type:ButtonType.Normal}).id('memoryEditorRetry').borderRadius(0).enabled(!this.busy)
          .width('100%').fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .onClick(()=>{this.work=this.retryPending(true)})
        ForEach(this.pending,(item:EditorialPending)=>{
          Column({space:6}) {
            Text(`${item.message<0?'初始设定':`消息 ${item.message}`} · ${item.reason}`).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
            if(item.attribute){Text(`${item.subject} · ${this.attributeLabel(item.attribute)}`).fontSize(14).fontColor(AppTheme.accent).width('100%')}
            if(item.value){Text(item.value).fontSize(14).lineHeight(22).fontColor(AppTheme.ink).maxLines(4).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')}
            Button('对照出处并处理',{type:ButtonType.Normal}).id(`memoryPending_${item.id}`).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
              .enabled(!this.busy).onClick(()=>{this.work=this.openPending(item)})
          }.width('100%').padding(16).backgroundColor(AppTheme.surface).alignItems(HorizontalAlign.Start)
        },(item:EditorialPending)=>`pending:${item.id}:${this.revision}`)
        if(this.morePending){Button('更多待处理资料',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy).onClick(()=>{this.work=this.loadPending(true)})}
    } else {
      Text('当前没有待核对资料。').fontSize(14).fontColor(AppTheme.muted).width('100%').id('memoryEditorPendingEmpty')
    }
  }
  @Builder private listView() {
    this.countsView()
    Row({space:10}) {
      TextInput({text:this.query,placeholder:'查人物、事件、属性或资料内容'}).id('memoryEditorQuery').height(44).layoutWeight(1)
        .borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).onChange((v:string)=>this.query=v)
        .onSubmit(()=>{this.work=this.load()})
      Button('查找',{type:ButtonType.Normal}).id('memoryEditorSearch').borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
        .enabled(!this.busy).onClick(()=>{this.work=this.load()})
    }.width('100%')
    ForEach(this.records,(record:EditorialRecord)=>{
      Column({space:6}) {
        Text(`${record.subject} · ${this.attributeLabel(record.attribute)}`).fontSize(14).fontColor(AppTheme.accent).width('100%')
        Text(record.value).fontSize(15).lineHeight(23).fontColor(AppTheme.ink).maxLines(4).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')
        Text(record.event||'时间待定位').fontSize(12).fontColor(AppTheme.muted).width('100%')
        Row({space:20}) {
          Button('修改',{type:ButtonType.Normal}).id(`memoryEdit_${record.id}`).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(()=>{this.work=this.open(record,false)})
          Button('补充同对象资料',{type:ButtonType.Normal}).id(`memoryAdd_${record.id}`).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(()=>{this.work=this.open(record,true)})
          Button('删除',{type:ButtonType.Normal}).id(`memoryDelete_${record.id}`).borderRadius(0).fontColor(AppTheme.danger).backgroundColor(Color.Transparent)
            .enabled(!this.busy).onClick(()=>{this.work=this.remove(record)})
        }.width('100%')
      }.width('100%').padding(16).backgroundColor(AppTheme.surface).alignItems(HorizontalAlign.Start)
    },(record:EditorialRecord)=>`${record.id}:${this.revision}`)
    if(this.records.length===0&&!this.busy){Text(this.query?'没有匹配的资料，请尝试其他人物、事件或属性名称。':this.summary.pending>0?'目前没有已保存资料，可返回档案首页处理待核对资料。':'目前没有已整理资料。原始消息保留在会话中。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')}
    if(this.more){Button('加载更多资料',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy).onClick(()=>{this.work=this.load(true)})}
  }
  @Builder private historyView() {
      Text('修改、补充和删除整理资料都可以在这里撤销。原始小说与聊天消息保留。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
      if (this.historyLoading) { LoadingProgress().width(24).height(24) }
      if(!this.historyLoading&&this.history.length===0){Text('还没有手动修改。').fontSize(14).fontColor(AppTheme.muted)}
      ForEach(this.history,(item:EditorialHistory)=>{
        Column({space:6}) {
          Text(item.label).fontSize(14).lineHeight(22).fontColor(AppTheme.ink).maxLines(3).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')
          Button('撤销这次修改',{type:ButtonType.Normal}).id(`memoryUndo_${item.id}`).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
            .enabled(!this.busy).onClick(()=>{this.work=this.undo(item.id)})
        }.width('100%').padding(16).backgroundColor(AppTheme.surface).alignItems(HorizontalAlign.Start)
      },(item:EditorialHistory)=>`${item.id}`)
      if(this.moreHistory){Button('更早的修改',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy).onClick(()=>{this.work=this.loadHistory(true)})}
  }
  @Builder private sourceView(){
    Text('选择原消息后填写要记住的资料。手动补充不调用 AI。').fontSize(14).lineHeight(23).fontColor(AppTheme.muted).width('100%')
    Row({space:10}){
      TextInput({text:this.sourceQuery,placeholder:'搜索人物、事件或原消息内容'}).id('memorySourceQuery').height(44).layoutWeight(1)
        .borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).onChange((v:string)=>this.sourceQuery=v)
        .onSubmit(()=>{this.work=this.loadSources()})
      Button('查找',{type:ButtonType.Normal}).id('memorySourceSearch').borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy).onClick(()=>{this.work=this.loadSources()})
    }.width('100%')
    ForEach(this.sourceRows,(source:EditorialSource)=>{
      Column({space:6}){
        Text(`消息 ${source.id} · ${source.role==='user'?'我的消息':'AI 回复'}`).fontSize(13).fontColor(AppTheme.accent)
        Text(source.text).fontSize(14).lineHeight(23).fontColor(AppTheme.ink).width('100%')
        if(source.length>source.text.length){Text('这里只显示开头，选中后可查看完整原文。').fontSize(12).fontColor(AppTheme.muted)}
        Button('选择这条原文',{type:ButtonType.Normal}).id(`memorySource_${source.id}`).borderRadius(0).enabled(!this.busy)
          .backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
          .onClick(()=>{this.work=this.openSource(source.id)})
      }.width('100%').padding(16).backgroundColor(AppTheme.surface).alignItems(HorizontalAlign.Start)
    },(source:EditorialSource)=>`${source.id}:${source.revision}`)
    if(this.sourceRows.length===0){Text(this.sourceQuery?'没有匹配的聊天原文，请换个关键词。':'当前会话还没有可选择的聊天原文。').fontSize(14).fontColor(AppTheme.muted)}
    if(this.sourceMore){Button('更早的原消息',{type:ButtonType.Normal}).id('memorySourceMore').borderRadius(0).enabled(!this.busy).onClick(()=>{this.work=this.loadSources(true)})}
  }
  @Builder private editView() {
    Text(`所属对象 · ${this.selected?.subject??''}`).fontSize(18).fontColor(AppTheme.ink).width('100%')
    if(this.pendingRecord!==undefined||this.sourceRecord!==undefined){
      Select(this.peopleOptions()).selected(this.choiceIndex(this.people,this.subjectId)).value(this.choiceLabel(this.people,this.subjectId,'玩家'))
        .id(this.sourceRecord!==undefined?'memorySourceSubject':'memoryPendingSubject').width('100%').height(44).font({size:14}).fontColor(AppTheme.ink)
        .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).borderRadius(0).onSelect((i:number)=>this.subjectId=i===0?0:this.people[i-1].id)
    }
    Text(this.sourceRecord!==undefined?'填写要记住的资料，并选择适用时点。保存后参与本会话检索，原消息仍可自动整理。':this.pendingRecord!==undefined?'核对人物与内容后，点击底部“保存并补入”。原消息附在下方，引用由软件保留。':this.adding?'以这条资料的对象、出处和时点作为起点补充，保存为独立条目。':'修改这条整理资料，保留原始出处供对照。')
      .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
    Text('属性或事项').fontSize(14).fontColor(AppTheme.muted)
    TextInput({text:this.attribute,placeholder:'例如：性格、修为、经历/渡口冲突'}).id('memoryEditorAttribute').height(46)
      .borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).onChange((v:string)=>this.attribute=v)
    Text('资料内容').fontSize(14).fontColor(AppTheme.muted)
    TextArea({text:this.value,placeholder:'填写整理后的资料，没有字数上限'}).id('memoryEditorValue').height(220)
      .borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).onChange((v:string)=>this.value=v)
    Text('资料性质').fontSize(14).fontColor(AppTheme.muted)
    Select([{value:'明确记录'},{value:'根据行为推断'},{value:'人物的认知或看法'}]).selected(this.basis).value(['明确记录','根据行为推断','人物的认知或看法'][this.basis])
      .width('100%').height(44).font({size:14}).fontColor(AppTheme.ink).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).borderRadius(0).onSelect((v:number)=>this.basis=v)
    if(this.play){
      Text('时间性质').fontSize(14).fontColor(AppTheme.muted)
      Select([{value:'当时成立'},{value:'过去的记录'},{value:'未来或假设'},{value:'尚不确定'}]).selected(this.temporal)
        .value(['当时成立','过去的记录','未来或假设','尚不确定'][this.temporal]).width('100%').height(44).font({size:14}).fontColor(AppTheme.ink)
        .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).borderRadius(0).onSelect((v:number)=>this.temporal=v)
    }
    Text('适用时点与知情人物').fontSize(16).fontColor(AppTheme.ink)
    Text('只调整这条资料的适用范围，不移动当前游玩进度。找不到旧事件或人物时，输入名称查询。').fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
    Row({space:10}) {
      TextInput({text:this.referenceQuery,placeholder:'查事件或人物名称'}).id('memoryEditorReferenceQuery').height(44).layoutWeight(1)
        .borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).onChange((v:string)=>this.referenceQuery=v)
      Button('查询',{type:ButtonType.Normal}).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy)
        .onClick(()=>{this.work=this.loadChoices()})
    }.width('100%')
    Text('从哪个事件起适用').fontSize(13).fontColor(AppTheme.muted)
    Select(this.eventOptions()).selected(this.choiceIndex(this.events,this.eventId)).value(this.choiceLabel(this.events,this.eventId,'时间待定位'))
      .id('memoryEditorEvent').width('100%').height(44).font({size:14}).fontColor(AppTheme.ink)
      .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).borderRadius(0).onSelect((i:number)=>this.eventId=i===0?0:this.events[i-1].id)
    if(!this.play){
      Text('到哪个事件为止').fontSize(13).fontColor(AppTheme.muted)
      Select(this.eventOptions()).selected(this.choiceIndex(this.events,this.untilId)).value(this.choiceLabel(this.events,this.untilId,'未指定结束事件'))
        .width('100%').height(44).font({size:14}).fontColor(AppTheme.ink).backgroundColor(AppTheme.surface)
        .border({width:1,color:AppTheme.inputLine}).borderRadius(0).onSelect((i:number)=>this.untilId=i===0?0:this.events[i-1].id)
    }
    Text('谁的认知').fontSize(13).fontColor(AppTheme.muted)
    Select(this.peopleOptions()).selected(this.choiceIndex(this.people,this.knowerId)).value(this.choiceLabel(this.people,this.knowerId,'世界记录，不限定某个人物'))
      .width('100%').height(44).font({size:14}).fontColor(AppTheme.ink).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).borderRadius(0).onSelect((i:number)=>this.knowerId=i===0?0:this.people[i-1].id)
    Text('原始出处 · 仅供对照').fontSize(14).fontColor(AppTheme.muted)
    if(this.sourceRecord!==undefined){
      Text('引用原句（可保留整条，也可选取其中一段）').fontSize(13).fontColor(AppTheme.muted)
      TextArea({text:this.sourceQuote}).id('memorySourceQuote').height(160).borderRadius(0).backgroundColor(AppTheme.surface)
        .border({width:1,color:AppTheme.inputLine}).onChange((v:string)=>this.sourceQuote=v)
    }
    Text(this.selected?.quote||'未附原文引用').fontSize(14).lineHeight(23).copyOption(CopyOptions.InApp).width('100%')
  }
  private attributeLabel(value:string):string { return value.replace(/^关系\/\d+\//,'关系/') }
  private choiceIndex(items:EditorialChoice[],id:number):number { return id===0?0:items.findIndex((c:EditorialChoice)=>c.id===id)+1 }
  private choiceLabel(items:EditorialChoice[],id:number,empty:string):string { return id===0?empty:items.find((c:EditorialChoice)=>c.id===id)?.name??'当前记录的选择' }
  private eventOptions():SelectOption[] { return [{value:'时间待定位 / 未指定'},...this.events.map((c:EditorialChoice):SelectOption=>{return{value:c.name}})] }
  private peopleOptions():SelectOption[] { return [{value:'世界记录，不限定某个人物'},...this.people.map((c:EditorialChoice):SelectOption=>{return{value:c.name}})] }
  private async load(more:boolean=false):Promise<void> {
    if(this.busy){return};this.busy=true
    try{
      if(this.store===undefined){this.store=new ConversationStore(getContext(this));await this.store.init();this.editor=await this.store.getMemoryEditor()}
      const rows=await this.editor!.list(this.scope,this.query,more?this.records.length:0)
      const summary=await this.editor!.summary(this.scope)
      if(this.active){this.records=more?[...this.records,...rows]:rows;this.more=rows.length===40;this.summary=summary;this.revision++;this.loaded=true}
      if(this.play){await this.loadPending()}
    }catch(error){if(this.active){this.status=error instanceof Error?error.message:'资料读取失败'}}finally{if(this.active){this.busy=false}}
  }
  private async open(record:EditorialRecord,adding:boolean):Promise<void> {
    this.pendingRecord=undefined
    this.sourceRecord=undefined
    this.selected=record;this.adding=adding;this.attribute=adding?'':this.attributeLabel(record.attribute);this.value=adding?'':record.value;this.status=''
    const data=JSON.parse(record.snapshot) as EditorialData
    this.basis=Math.max(0,['explicit','inferred','belief'].indexOf(data.basis));this.temporal=Math.max(0,['current','past','future','uncertain'].indexOf(data.temporal_mode))
    this.eventId=this.play?data.node:data.event_id;this.untilId=data.until_id??0;this.knowerId=data.knower_id;this.subjectId=data.subject_id;this.referenceQuery=''
    await this.loadChoices();this.scroller.scrollTo({xOffset:0,yOffset:0})
  }
  private async loadSources(more:boolean=false):Promise<void>{
    if(this.busy||this.editor===undefined){return};this.busy=true
    try{const rows=await this.editor.sources(this.scope,this.sourceQuery,more?this.sourceRows.length:0)
      this.sourceRows=more?[...this.sourceRows,...rows]:rows;this.sourceMore=rows.length===40;this.choosingSource=true;this.status=''
      if(!more){this.scroller.scrollTo({xOffset:0,yOffset:0})}
    }catch(error){this.status=error instanceof Error?error.message:'聊天原文读取失败'}finally{this.busy=false}
  }
  private async openSource(id:number):Promise<void>{
    if(this.busy||this.editor===undefined){return}
    try{const source=(await this.editor.sources(this.scope,'',0,id))[0];if(source===undefined){throw new Error('这条原文已变化，请重新查找')}
      const record=new EditorialRecord();record.subject='请选择所属对象';record.quote=source.text;record.snapshot=JSON.stringify(new EditorialData())
      await this.open(record,true);this.sourceRecord=source;this.sourceQuote=source.text;this.temporal=3;this.choosingSource=false
    }catch(error){this.status=error instanceof Error?error.message:'原文读取失败'}
  }
  private keepChoice(items:EditorialChoice[],id:number,label:string):void {
    if(id>0&&!items.some((c:EditorialChoice)=>c.id===id)){const c=new EditorialChoice();c.id=id;c.name=label;items.unshift(c)}
  }
  private async loadChoices():Promise<void> {
    try{
      if(this.editor===undefined){return}
      const events=await this.editor.choices(this.scope,'event',this.referenceQuery)
      const people=await this.editor.choices(this.scope,'object',this.referenceQuery)
      this.keepChoice(events,this.eventId,this.selected?.event||'当前适用事件');this.keepChoice(events,this.untilId,'当前结束事件')
      this.keepChoice(people,this.knowerId,'当前记录的知情人物')
      this.keepChoice(people,this.subjectId,this.selected?.subject||'当前所属人物')
      if(this.active){this.events=events;this.people=people}
    }catch(error){if(this.active){this.status=error instanceof Error?error.message:'关联资料读取失败'}}
  }
  private draft():EditorialDraft {
    const d=new EditorialDraft();d.attribute=this.attribute;d.value=this.value;d.basis=['explicit','inferred','belief'][this.basis]
    d.temporal=['current','past','future','uncertain'][this.temporal];d.event=this.eventId;d.until=this.untilId;d.knower=this.knowerId;d.subject=this.subjectId;return d
  }
  private async save():Promise<void> {
    if(this.busy||this.editor===undefined||this.selected===undefined){return};this.busy=true
    try{
      if(this.sourceRecord!==undefined){await this.editor.createFromSource(this.scope,this.sourceRecord,this.draft(),this.sourceQuote);this.sourceRecord=undefined;this.section=1}
      else if(this.pendingRecord!==undefined){await this.editor.resolvePending(this.scope,this.pendingRecord,this.draft());this.pendingRecord=undefined}
      else{await this.editor.save(this.scope,this.selected,this.draft(),this.adding?'add':'edit')}
      this.selected=undefined;this.status='已保存，后续检索使用修改后的资料。';this.scroller.scrollTo({xOffset:0,yOffset:0})
    }catch(error){this.status=error instanceof Error?error.message:'保存失败'}finally{this.busy=false}
    await this.load();if(this.section===4){await this.loadHistory()}
  }
  private async loadPending(more:boolean=false):Promise<void>{
    if(this.editor===undefined){return}
    const rows=await this.editor.pending(this.scope,more?this.pending.length:0)
    if(this.active){this.pending=more?[...this.pending,...rows]:rows;this.morePending=rows.length===40}
  }
  private async openPending(record:EditorialPending):Promise<void>{await this.open(record,false);this.pendingRecord=record}
  private async recover():Promise<void>{
    if(this.busy||this.store===undefined){return};this.busy=true;this.status='正在读取已保存返回并补入…'
    try{const count=await(await this.store.getAutomaticMemory()).recoverPending(this.scope.owner);this.status=`已重新处理 ${count} 条消息的返回。剩余待处理项可逐条对照出处修改；未调用模型。`}
    catch(error){this.status=error instanceof Error?error.message:'补入失败，原始返回仍保留'}finally{this.busy=false}
    await this.load()
  }
  private async retryPending(retry:boolean):Promise<void>{
    if(this.busy||!this.play||this.store===undefined){return};this.busy=true;this.status='正在准备重新整理待补消息…'
    let rag:RagStore|undefined
    try{
      const settings=await (await this.store.getAutomaticMemorySettings()).settings()
      const doc:AiConnectionDocument=await AiConnectionStore.get(getContext(this)).load()
      const writer=activeAiConnection(doc)
      const config=resolveAutomaticMemoryConfig(settings,{apiKey:writer?.apiKey??'',baseUrl:writer?.baseUrl??'',model:writer?.model??'',connectionOptions:writer?.options},doc)
      if(!config.apiKey||!config.baseUrl||!config.model){throw new Error('没有可用的整理连接，请在“自动整理设置”中选择已保存的 AI 连接')}
      rag=new RagStore(getContext(this));await rag.init()
      const automatic=await this.store.getAutomaticMemory()
      if(retry){const queued=await automatic.requestPendingRetry(this.scope.owner)
        if(queued<1){this.status='没有可重新请求的结构异常条目；可以逐条对照出处处理。';return}}
      config.audit=(await this.store.getAiCalls()).bind(callContext(await (await this.store.getNarrativeMemory()).capture(this.scope.owner)))
      const provider=new CloudAutoMemoryProvider(config,undefined,settings)
      const result=await automatic.prepare(this.scope.owner,provider,rag,(text:string)=>{if(this.active){this.status=text}})
      this.status=result.deferred?result.warning||'已保存完成的资料；剩余消息可继续整理，待核对项可手动处理。':'本轮整理已完成，资料已保存到当前会话。'
    }catch(error){this.status=error instanceof Error?error.message:'重新整理未完成，原始消息仍保留'}finally{this.busy=false;await rag?.close();await this.load()}
  }
  private async repairIndexes():Promise<void>{
    if(this.busy||!this.play||this.editor===undefined){return};this.busy=true;this.status='正在从已保存的消息和资料修复本会话检索…'
    try{const result=await this.editor.repairIndexes(this.scope)
      this.status=`已重建 ${result.messages} 条消息、${result.facts} 项资料的检索索引。未调用 AI；未整理消息仍可继续整理，或从原文手动补充。`
    }catch(error){this.status=error instanceof Error?`修复未完成：${error.message}。原始消息和资料保留，可重试或从原文手动补充。`:'修复未完成，原始消息和资料保留，可重试或从原文手动补充。'}
    finally{this.busy=false;await this.load()}
  }
  private async remove(record:EditorialRecord):Promise<void> {
    if(this.busy||this.editor===undefined){return}
    const choice=await promptAction.showDialog({title:'删除这条整理资料？',message:`${record.subject} · ${this.attributeLabel(record.attribute)}\n${this.play?'仅影响本会话。':'影响共用此背景来源的会话。'}原始文本保留，可撤销这次删除。`,buttons:[{text:'取消',color:AppTheme.muted},{text:'删除',color:AppTheme.danger}]})
    if(choice.index!==1){return};this.busy=true
    try{await this.editor.save(this.scope,record,new EditorialDraft(),'delete');this.status='已删除整理资料，原始文本保留。'}
    catch(error){this.status=error instanceof Error?error.message:'删除失败'}finally{this.busy=false}
    await this.load();if(this.section===4){await this.loadHistory()}
  }
  private async loadHistory(more:boolean=false):Promise<void> {
    this.historyLoading=true
    try{if(this.editor===undefined){return};const rows=await this.editor.history(this.scope,more?this.history.length:0);if(this.active){this.history=more?[...this.history,...rows]:rows;this.moreHistory=rows.length===40}}
    catch(error){if(this.active){this.status=error instanceof Error?error.message:'修改记录读取失败'}}
    finally{if(this.active){this.historyLoading=false}}
  }
  private async undo(id:number):Promise<void> {
    if(this.busy||this.editor===undefined){return};this.busy=true
    try{await this.editor.undo(this.scope,id);this.status='已撤销这次修改。'}catch(error){this.status=error instanceof Error?error.message:'撤销失败'}finally{this.busy=false}
    await this.load();await this.loadHistory()
  }
}
