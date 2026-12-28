import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { ConversationStore } from '../service/ConversationStore'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { NovelProgress } from '../model/NovelProgress'
import { TimelineAxis, TimelineEvidence, TimelineEvent, TimelineEventDraft, TimelineEdge } from '../model/NarrativeTimeline'
import { PageHeader } from '../component/PageHeader'
import { GameplayMemoryPanel } from '../component/GameplayMemoryPanel'
import { NavigationEntry } from '../component/NavigationEntry'

interface TimelineRoute { conversationId?: string; manual?: boolean }

@Entry
@Component
struct NarrativeTimelinePage {
  @State axes: TimelineAxis[] = []
  @State axisIndex: number = 0
  @State axisName: string = ''
  @State events: TimelineEvent[] = []
  @State edges: TimelineEdge[] = []
  @State evidence: TimelineEvidence[] = []
  @State evidenceIndex: number = -1
  @State evidenceKind: number = 0
  @State eventTitle: string = ''
  @State beforeIndex: number = 0
  @State afterIndex: number = 0
  @State current: string = '尚未确认当前事件'
  @State status: string = ''
  @State busy: boolean = false
  @State advanced: boolean = false
  @State memoryRevision: number = 0
  @State more: boolean = false
  @State manualSection:number=-1
  @State choosingEvidence:boolean=false
  private conversationId: string = ''
  private store: ConversationStore | undefined
  private token: NarrativeBranchToken | undefined
  private progress: NovelProgress | undefined
  private active: boolean = true
  private work: Promise<void> = Promise.resolve()
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    const params = router.getParams() as TimelineRoute
    this.conversationId = params?.conversationId ?? ''
    this.advanced = params?.manual === true
    if (this.advanced) { this.busy = true; this.work = this.load() }
  }
  aboutToDisappear(): void {
    this.active = false
    this.work.finally(async () => await this.store?.close()).catch((e: Error) => console.error('事件页关闭失败', e.message))
  }
  onPageShow(): void { this.memoryRevision++ }
  onBackPress():boolean{if(this.advanced&&this.manualSection>=0){this.back();return true};return false}
  private back():void{if(this.advanced&&this.manualSection>=0){this.manualSection=-1;this.choosingEvidence=false;this.scroller.scrollTo({xOffset:0,yOffset:0})}else{router.back()}}
  private openSection(value:number):void{this.manualSection=value;this.scroller.scrollTo({xOffset:0,yOffset:0})}

  build() {
    Column() {
      PageHeader({ title: this.advanced ? this.manualTitle() : '事件时间线', subtitle: this.advanced ? '本会话的原作参考事件' : '本会话的剧情进度与历史事件', back: true, onBack: () => this.back(),
        action:this.advanced?'':'管理资料',actionId:'timelineManage',onAction:()=>router.pushUrl({url:'pages/MemoryEditorialPage',params:{conversationId:this.conversationId}}) })
      if(this.busy){LoadingProgress().width(24).height(24)}
      Scroll(this.scroller){
        Column({space:14}){
          if(!this.advanced){GameplayMemoryPanel({conversationId:this.conversationId,refreshToken:this.memoryRevision,onInspect:():void=>{this.scroller.scrollTo({xOffset:0,yOffset:0})}})}
          else{
            if(this.manualSection<0){
              Text('当前参考事件').fontSize(13).fontColor(AppTheme.muted).width('100%')
              Text(this.current).fontSize(19).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').id('timelineCurrent')
                .padding({bottom:16}).border({width:{bottom:1},color:AppTheme.line})
              Text('手动参考不会重置游玩进度。').fontSize(13).fontColor(AppTheme.muted).width('100%')
              NavigationEntry({title:'时间线',detail:`${this.axes.length} 条时间线`,controlId:'timelineSectionAxes',onOpen:()=>this.openSection(0)})
              NavigationEntry({title:'添加参考事件',controlId:'timelineSectionCreate',onOpen:()=>this.openSection(1)})
              NavigationEntry({title:'已保存事件',detail:`当前时间线 ${this.events.length} 个事件`,controlId:'timelineSectionEvents',onOpen:()=>this.openSection(2)})
              NavigationEntry({title:'事件先后',detail:`${this.edges.length} 项关系`,controlId:'timelineSectionLinks',onOpen:()=>this.openSection(3)})
              NavigationEntry({title:'依据预览',detail:'不调用 AI',controlId:'timelineSectionPreview',onOpen:()=>this.openSection(4)})
            }else if(this.manualSection===0){this.axesView()}
            else if(this.manualSection===1){this.eventForm()}
            else if(this.manualSection===2){this.eventsView()}
            else if(this.manualSection===3){this.linksView()}
            else{
              Text('查看当前事件及已有先后依据，不调用 AI。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
              Button('刷新依据预览',{type:ButtonType.Normal}).height(48).width('100%').borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill)
                .enabled(!this.busy).id('timelinePreview').onClick(()=>this.run('preview'))
            }
            if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.InApp).id('timelineStatus')}
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  private manualTitle():string{return ['时间线','添加参考事件','已保存事件','事件先后','依据预览'][this.manualSection]??'手动参考事件'}
  @Builder
  private axisSelector(){
    if(this.axes.length>0){
      Text('所属时间线').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select(this.axisOptions()).selected(this.axisIndex).value(this.axes[this.axisIndex]?.label??'').width('100%').height(46).borderRadius(0)
        .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).id('timelineAxis')
        .enabled(!this.busy).onSelect((index:number)=>{this.axisIndex=index;this.run('reload')})
    }else{
      Text('尚无时间线，请先创建一条。').fontSize(14).fontColor(AppTheme.muted).width('100%')
      Button('创建时间线 ›',{type:ButtonType.Normal}).height(44).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
        .id('timelineOpenAxes').onClick(()=>this.openSection(0))
    }
  }
  @Builder
  private axesView(){
    this.axisSelector()
    Text('新时间线名称').fontSize(14).fontColor(AppTheme.ink).width('100%').padding({top:12})
    TextInput({text:this.axisName,placeholder:'例如：今生、前世或并行线'}).height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine}).id('timelineAxisName').enabled(!this.busy).onChange((v:string)=>this.axisName=v)
    Button('新建时间线',{type:ButtonType.Normal}).height(48).width('100%').borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill)
      .enabled(!this.busy).id('timelineCreateAxis').onClick(()=>this.run('axis'))
  }
  @Builder
  private evidenceView(){
    Text('事件依据').fontSize(14).fontColor(AppTheme.ink).width('100%')
    Select([{value:'所选章节的小说原文'},{value:'本会话用户消息'}]).selected(this.evidenceKind)
      .value(this.evidenceKind===0?'所选章节的小说原文':'本会话用户消息').width('100%').height(46).borderRadius(0)
      .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).enabled(!this.busy)
      .id('timelineEvidenceKind').onSelect((index:number)=>{this.evidenceKind=index;this.choosingEvidence=true;this.run('evidence')})
    Button(this.choosingEvidence?'收起片段列表 ∧':this.evidenceIndex>=0?'更换依据片段 ∨':'选择依据片段 ∨',{type:ButtonType.Normal})
      .id('timelineChooseEvidence').height(44).borderRadius(0).padding({left:0,right:12}).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
      .enabled(!this.busy).onClick(()=>{this.choosingEvidence=!this.choosingEvidence})
    if(this.choosingEvidence){
      if(this.evidence.length===0){Text('暂无可选片段，请检查原文参考范围或切换为用户消息。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')}
      ForEach(this.evidence,(e:TimelineEvidence,index:number)=>{
        Column({space:5}){
          Text(`${e.kind==='novel'?'原文':'用户消息'} ${e.start}～${e.end}${this.evidenceIndex===index?' · 已选中':''}`).fontSize(12).fontColor(AppTheme.accent).width('100%')
          Text(e.quote).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).maxLines(4).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')
          Text('使用此片段 ›').fontSize(13).fontColor(AppTheme.accent)
        }.width('100%').padding({top:12,bottom:12}).border({width:{bottom:1},color:AppTheme.line}).alignItems(HorizontalAlign.Start)
          .id(`timelineEvidence${index}`).enabled(!this.busy).onClick(()=>{this.evidenceIndex=index;this.choosingEvidence=false})
      },(e:TimelineEvidence)=>`${e.kind}:${e.chunkId}:${e.messageId}:${e.revision}:${e.start}`)
      if(this.more&&this.evidenceKind===0){
        Button('下一组原文片段',{type:ButtonType.Normal}).height(44).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
          .enabled(!this.busy).id('timelineMoreEvidence').onClick(()=>this.run('more'))
      }
    }
    if(this.evidenceIndex>=0&&this.evidence[this.evidenceIndex]!==undefined){
      Text(this.evidence[this.evidenceIndex].quote).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
        .copyOption(CopyOptions.InApp).id('timelineEvidenceQuote')
    }
  }
  @Builder
  private eventForm(){
    this.axisSelector()
    Text('事件名称').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.eventTitle,placeholder:'填写原文或消息中的事件'}).height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine}).id('timelineEventTitle').enabled(!this.busy).onChange((v:string)=>this.eventTitle=v)
    this.evidenceView()
    Button('确认并保存事件',{type:ButtonType.Normal}).height(48).width('100%').borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill)
      .enabled(!this.busy&&this.axes.length>0&&this.evidenceIndex>=0).id('timelineSaveEvent').onClick(()=>this.run('event'))
  }
  @Builder
  private eventsView(){
    this.axisSelector()
    if(this.events.length===0){Text('当前时间线还没有参考事件。').fontSize(14).fontColor(AppTheme.muted).width('100%')}
    ForEach(this.events,(event:TimelineEvent)=>{
      Column({space:6}){
        Text(event.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
        Row({space:24}){
          Button('设为当前',{type:ButtonType.Normal}).height(44).borderRadius(0).padding({left:0,right:8}).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .enabled(!this.busy).id(`timelineSelect${event.id}`).onClick(()=>this.run('select',event.id))
          Button('撤销事件',{type:ButtonType.Normal}).height(44).borderRadius(0).padding({left:0,right:8}).fontColor(AppTheme.danger).backgroundColor(Color.Transparent)
            .enabled(!this.busy).id(`timelineRetract${event.id}`).onClick(()=>this.run('retract',event.id))
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding({top:12,bottom:12}).border({width:{bottom:1},color:AppTheme.line})
    },(event:TimelineEvent)=>String(event.id))
    Button('清除当前事件锚点',{type:ButtonType.Normal}).height(44).borderRadius(0).fontColor(AppTheme.danger).backgroundColor(Color.Transparent)
      .id('timelineClearCurrent').enabled(!this.busy).onClick(()=>this.run('clear'))
  }
  @Builder
  private linksView(){
    this.axisSelector()
    if(this.events.length>1){
      Text('较早事件').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select(this.eventOptions()).selected(this.beforeIndex).value(this.events[this.beforeIndex]?.title??'').width('100%').height(46).borderRadius(0)
        .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).enabled(!this.busy)
        .id('timelineBefore').onSelect((i:number)=>this.beforeIndex=i)
      Text('较晚事件').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select(this.eventOptions()).selected(this.afterIndex).value(this.events[this.afterIndex]?.title??'').width('100%').height(46).borderRadius(0)
        .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).enabled(!this.busy)
        .id('timelineAfter').onSelect((i:number)=>this.afterIndex=i)
      this.evidenceView()
      Button('确认先后关系',{type:ButtonType.Normal}).height(48).width('100%').borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill)
        .enabled(!this.busy&&this.evidenceIndex>=0).id('timelineLink').onClick(()=>this.run('link'))
    }else{Text('至少保存两个事件后，可指定先后关系。').fontSize(14).lineHeight(22).fontColor(AppTheme.muted).width('100%')}
    Text('已保存关系').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:16})
    ForEach(this.edges,(edge:TimelineEdge)=>{
      Row({space:12}){
        Text(`${this.eventName(edge.beforeId)} → ${this.eventName(edge.afterId)}`).fontSize(14).lineHeight(22).fontColor(AppTheme.ink).layoutWeight(1)
        Button('撤销',{type:ButtonType.Normal}).height(44).borderRadius(0).fontColor(AppTheme.danger).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onClick(()=>this.run('unlink',edge.id))
      }.width('100%').padding({top:12,bottom:12}).border({width:{bottom:1},color:AppTheme.line})
    },(edge:TimelineEdge)=>String(edge.id))
  }

  private axisOptions(): SelectOption[] { return this.axes.map((a: TimelineAxis): SelectOption => { return { value: a.label } }) }
  private eventOptions(): SelectOption[] { return this.events.map((e: TimelineEvent): SelectOption => { return { value: e.title } }) }
  private eventName(id: number): string { return this.events.find((e: TimelineEvent) => e.id === id)?.title ?? `事件#${id}` }
  private async load(): Promise<void> {
    try {
      if (!this.conversationId) { throw new Error('缺少会话编号') }
      this.store = new ConversationStore(getContext(this)); await this.store.init()
      await this.refresh(); await this.loadEvidence(false)
    } catch (e) { if (this.active) { this.status = String(e) } } finally { if (this.active) { this.busy = false } }
  }
  private async refresh(): Promise<void> {
    if (this.store === undefined) { throw new Error('页面未初始化') }
    this.token = await (await this.store.getNarrativeMemory()).capture(this.conversationId)
    this.progress = await (await this.store.getNovelProgress()).get(this.conversationId)
    const timeline = await this.store.getNarrativeTimeline()
    const axes = await timeline.axes(this.conversationId)
    const events = axes.length > 0 ? await timeline.events(this.conversationId, axes[Math.min(this.axisIndex, axes.length - 1)].id) : []
    const edges = axes.length > 0 ? await timeline.edges(this.conversationId, axes[Math.min(this.axisIndex, axes.length - 1)].id) : []
    let current = '尚未确认当前事件'
    try { const f = await timeline.frame(this.conversationId, this.progress); if (f !== null) { current = `${f.axis.label} · ${f.current.title}` } }
    catch (e) { current = String(e) }
    if (!this.active) { return }
    this.axes = axes; this.axisIndex = Math.min(this.axisIndex, Math.max(0, axes.length - 1)); this.events = events; this.edges = edges
    this.beforeIndex = Math.min(this.beforeIndex, Math.max(0, events.length - 1)); this.afterIndex = Math.min(this.afterIndex, Math.max(0, events.length - 1)); this.current = current
  }
  private async loadEvidence(next: boolean): Promise<void> {
    if (this.store === undefined) { throw new Error('页面未初始化') }
    let rows: TimelineEvidence[] = []
    if (this.evidenceKind === 0 && this.progress !== undefined) {
      const last = next ? this.evidence[this.evidence.length - 1] : undefined
      rows = await (await this.store.getNarrativeTimeline()).sourceWindow(this.progress, last?.start ?? -1, last?.chunkId ?? 0)
    } else if (this.evidenceKind === 1) {
      const memory = await this.store.getNarrativeMemory()
      const messages = (await this.store.getMessages(this.conversationId)).filter((m) => m.role === 'user' && !m.isError).slice(-16).reverse()
      for (const m of messages) {
        const d = await memory.messageDependency(this.conversationId, m.id)
        const e = new TimelineEvidence(); e.kind = 'user'; e.messageId = m.id; e.revision = d.revision; e.end = m.content.length; e.quote = m.content
        if (e.quote.length <= 4000) { rows.push(e) }
      }
    }
    if (!this.active) { return }
    this.evidence = rows; this.evidenceIndex = -1; this.more = rows.length === 16 && this.evidenceKind === 0
    if (rows.length === 0) { this.status = this.evidenceKind === 0 ? '请先设置原文进度；所选章节需有完整原文片段' : '没有可用的用户消息证据（当前页面只显示最近16条、不超过4000字的消息）' }
  }
  private run(kind: string, id: number = 0): void { if (this.busy) { return }; this.busy = true; this.work = this.action(kind, id) }
  private async action(kind: string, id: number): Promise<void> {
    try {
      if (this.store === undefined || this.token === undefined) { throw new Error('页面尚未加载') }
      const timeline = await this.store.getNarrativeTimeline()
      if (kind === 'axis') { await timeline.createAxis(this.token, this.axisName); this.axisIndex = (await timeline.axes(this.conversationId)).length - 1; this.axisName = '' }
      else if (kind === 'clear') { await timeline.clear(this.token) }
      else if (kind === 'select') { await timeline.select(this.token, id) }
      else if (kind === 'retract') { await timeline.retract(this.token, id) }
      else if (kind === 'unlink') { await timeline.unlink(this.token, id) }
      else if (kind === 'event') {
        const draft = new TimelineEventDraft(); draft.requestKey = `manual:${Date.now()}:${Math.random()}`
        draft.axisId = this.axes[this.axisIndex].id; draft.title = this.eventTitle
        if (this.evidenceIndex < 0) { throw new Error('请选择精确出处') }; draft.evidence = this.evidence[this.evidenceIndex]
        await timeline.saveEvent(this.token, draft); this.eventTitle = ''
      } else if (kind === 'link') {
        if (this.evidenceIndex < 0) { throw new Error('请选择能证明先后关系的出处') }
        await timeline.link(this.token, this.events[this.beforeIndex].id, this.events[this.afterIndex].id, this.evidence[this.evidenceIndex])
      } else if (kind === 'evidence' || kind === 'more') { await this.loadEvidence(kind === 'more') }
      if (kind === 'preview') {
        const f = await timeline.frame(this.conversationId, this.progress); this.status = f?.context ?? '当前事件未确认，先后保持未知'
      } else { this.status = '已保存并核对事件记录' }
      await this.refresh()
    } catch (e) { if (this.active) { this.status = `操作失败：${String(e)}` }; try { await this.refresh() } catch (_) {} }
    finally { if (this.active) { this.busy = false } }
  }
}
