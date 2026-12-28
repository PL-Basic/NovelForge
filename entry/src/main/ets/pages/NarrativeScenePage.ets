import { AppTheme } from '../component/AppTheme'
import { router } from '@kit.ArkUI'
import { ConversationStore } from '../service/ConversationStore'
import { StoryIndexStore } from '../service/StoryIndexStore'
import { StoryObject } from '../model/StoryObject'
import { ChatMessage } from '../model/ChatMessage'
import { NarrativeFact, NarrativeFactDraft } from '../model/NarrativeFact'
import { NarrativeSceneDraft, SceneActor, KnowledgeDraft, KnowledgeRecord } from '../model/NarrativeScene'
import { PageHeader } from '../component/PageHeader'
import { PlotBranchNode } from '../service/NarrativePlotBranch'
import { GameplayMemoryPanel } from '../component/GameplayMemoryPanel'
import { NavigationEntry } from '../component/NavigationEntry'

interface SceneRouteParams { conversationId?: string; manual?: boolean }

@Entry
@Component
struct NarrativeScenePage {
  @State advanced: boolean = false
  @State manualSection:number=-1
  @State showObjects:boolean=false
  @State showBindings:boolean=false
  private scroller:Scroller=new Scroller()
  @State memoryRevision: number = 0
  @State objects: StoryObject[] = []
  @State messages: ChatMessage[] = []
  @State facts: NarrativeFact[] = []
  @State grants: KnowledgeRecord[] = []
  @State timeText: string = ''
  @State locationId: string = ''
  @State actorsText: string = ''
  @State focusId: string = ''
  @State slots: string = ''
  @State pending: string = ''
  @State subjectId: string = ''
  @State predicate: string = ''
  @State value: string = ''
  @State factId: string = ''
  @State knowerId: string = ''
  @State acquired: string = ''
  @State grantMode: number = 1
  @State sourceIndex: number = 0
  @State status: string = ''
  @State preview: string = ''
  @State plotNodes: PlotBranchNode[] = []
  @State busy: boolean = false
  private conversationId: string = ''
  private store: ConversationStore | undefined
  private index: StoryIndexStore | undefined
  private work:Promise<void>=Promise.resolve()

  aboutToAppear(): void {
    const params = router.getParams() as SceneRouteParams
    this.conversationId = params?.conversationId ?? ''
    this.advanced = params?.manual === true
    if (this.advanced) { this.busy=true;this.work=this.load().catch((e: Error) => { this.status = e.message }).finally(()=>{this.busy=false}) }
  }
  aboutToDisappear(): void { this.work.finally(async()=>{await this.store?.close();await this.index?.close()}).catch(()=>{}) }
  onPageShow(): void { this.memoryRevision++ }
  onBackPress():boolean{if(this.advanced&&this.manualSection>=0){this.manualSection=-1;return true};return false}
  private back():void{if(this.advanced&&this.manualSection>=0){this.manualSection=-1;this.scroller.scrollTo({xOffset:0,yOffset:0})}else{router.back()}}
  private openSection(value:number):void{this.manualSection=value;this.showObjects=false;this.scroller.scrollTo({xOffset:0,yOffset:0})}
  private runAction(kind:string):void{if(!this.busy){this.work=this.action(kind)}}

  build() {
    Column() {
      PageHeader({ title: this.advanced ? this.manualTitle() : '场景与人物状态', subtitle: this.advanced ? '本会话的手动修正' : '本会话的人物状态、设定与知情', back: true, onBack: () => this.back(),
        action:this.advanced?'':'管理资料',actionId:'sceneManage',onAction:()=>router.pushUrl({url:'pages/MemoryEditorialPage',params:{conversationId:this.conversationId}}) })
      if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.accent).width('100%').padding({left:20,right:20,bottom:8}).id('sceneStatus')}
      if(this.busy){LoadingProgress().width(24).height(24)}
      Scroll(this.scroller) {
        Column({space:14}) {
          if(!this.advanced){GameplayMemoryPanel({conversationId:this.conversationId,sceneMode:true,refreshToken:this.memoryRevision})}
          else if(this.manualSection<0){
            Text('选择需要修正的内容。日常剧情仍由自动整理维护。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
            NavigationEntry({title:'当前场景',controlId:'sceneSectionScene',onOpen:()=>this.openSection(0)})
            NavigationEntry({title:'剧情分歧',detail:`已记录 ${this.plotNodes.length} 个节点`,controlId:'sceneSectionBranch',onOpen:()=>this.openSection(1)})
            NavigationEntry({title:'事实与属性',detail:`已确认 ${this.facts.length} 条`,controlId:'sceneSectionFacts',onOpen:()=>this.openSection(2)})
            NavigationEntry({title:'人物知情',detail:`已记录 ${this.grants.length} 项`,controlId:'sceneSectionKnowledge',onOpen:()=>this.openSection(3)})
            NavigationEntry({title:'资料预览',detail:'不调用 AI',controlId:'sceneSectionPreview',onOpen:()=>this.openSection(4)})
          }else if(this.manualSection===0){this.sceneForm()}
          else if(this.manualSection===1){this.branchForm()}
          else if(this.manualSection===2){this.factForm()}
          else if(this.manualSection===3){this.knowledgeForm()}
          else{this.previewForm()}
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  private manualTitle():string{return ['当前场景','剧情分歧','事实与属性','人物知情','资料预览'][this.manualSection]??'手动场景与知情'}
  @Builder
  private objectReference(){
    Column({space:8}){
      Row(){
        Text('对象目录').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
        Text(this.showObjects?'收起 ∧':'查看编号 ∨').fontSize(13).fontColor(AppTheme.accent)
      }.width('100%').height(44).id('sceneObjectCatalog').onClick(()=>{this.showObjects=!this.showObjects})
      if(this.showObjects){
        if(this.objects.length===0){Text('尚无背景对象，可先在背景对象目录添加。').fontSize(13).fontColor(AppTheme.muted).width('100%')}
        ForEach(this.objects,(o:StoryObject)=>{
          Text(`#${o.id} · ${o.canonicalName}${o.isConfirmed?'':' · 待确认'}`).fontSize(14).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.InApp)
        },(o:StoryObject)=>String(o.id))
      }
    }.width('100%').alignItems(HorizontalAlign.Start).border({width:{bottom:1},color:AppTheme.line}).padding({bottom:8})
  }
  @Builder
  private sourceSelector(){
    Text('依据消息').fontSize(14).fontColor(AppTheme.ink).width('100%')
    if(this.messages.length>0){
      Select(this.messageOptions()).selected(this.sourceIndex).value(this.sourceLabel()).width('100%').height(46)
        .fontColor(AppTheme.ink).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).borderRadius(0)
        .id('sceneEvidence').enabled(!this.busy).onSelect((i:number)=>this.sourceIndex=i)
      Text(this.messages[this.sourceIndex]?.content??'').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.InApp)
    }else{Text('暂无消息，可确认初始场景。').fontSize(13).fontColor(AppTheme.muted).width('100%')}
  }
  @Builder
  private sceneForm(){
    this.objectReference()
    Text('剧情时间坐标（可留空）').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.timeText,placeholder:'整数坐标；未知时留空'}).id('sceneTime').height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.timeText=v)
    Text('地点编号（可留空）').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.locationId,placeholder:'从对象目录查看地点编号'}).id('sceneLocation').height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.locationId=v)
    Text('在场人物编号').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.actorsText,placeholder:'多个编号用逗号分隔'}).id('sceneActors').height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.actorsText=v)
    Text('当前待完成行动').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextArea({text:this.pending,placeholder:'填写当前行动'}).id('scenePendingAction').height(100).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.pending=v)
    Row(){
      Text('角色与多 AI 绑定').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
      Text(this.showBindings?'收起 ∧':'展开 ∨').fontSize(13).fontColor(AppTheme.accent)
    }.width('100%').height(44).id('sceneBindingsToggle').onClick(()=>{this.showBindings=!this.showBindings})
    if(this.showBindings){
      Text('单 AI 焦点人物编号（留空为旁白）').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.focusId}).id('sceneFocus').height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
        .enabled(!this.busy).onChange((v:string)=>this.focusId=v)
      Text('多 AI 绑定 · 槽位:人物编号').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.slots,placeholder:'例如 0:12,1:15'}).id('sceneSlots').height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
        .enabled(!this.busy).onChange((v:string)=>this.slots=v)
    }
    this.sourceSelector()
    Text('确认后按此场景处理人物知情；回退或编辑依据消息后需要重新确认。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
    Button('确认当前场景',{type:ButtonType.Normal}).id('sceneSave').height(48).width('100%').borderRadius(0)
      .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy).onClick(()=>this.runAction('scene'))
  }
  @Builder
  private branchForm(){
    Text('从当前进度建立分歧，原作资料继续保留。').fontSize(14).lineHeight(22).fontColor(AppTheme.muted).width('100%')
    this.sourceSelector()
    Button('从这里走自己的剧情',{type:ButtonType.Normal}).id('startPlotBranch').height(48).width('100%').borderRadius(0)
      .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy).onClick(()=>this.runAction('fork'))
    Text('已有分歧节点').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:16})
    if(this.plotNodes.length===0){Text('尚无分歧节点').fontSize(13).fontColor(AppTheme.muted).width('100%').id('plotBranchStatus')}
    ForEach(this.plotNodes,(node:PlotBranchNode)=>{
      Text(`节点 ${node.id} · 时间 ${node.storyTime??'未知'} · 来自消息 ${node.messageId}${node.parentId>0?' · 承接节点 '+node.parentId:''}`)
        .fontSize(13).lineHeight(21).fontColor(AppTheme.ink).width('100%').padding({top:12,bottom:12}).border({width:{bottom:1},color:AppTheme.line})
    },(node:PlotBranchNode)=>String(node.id))
  }
  @Builder
  private factForm(){
    this.objectReference()
    Text('事实主体编号').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.subjectId}).id('sceneFactSubject').height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
      .enabled(!this.busy).onChange((v:string)=>this.subjectId=v)
    Text('属性或关系').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.predicate,placeholder:'例如 name、ability、relationship'}).id('sceneFactAttribute').height(46).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.predicate=v)
    Text('事实内容').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextArea({text:this.value,placeholder:'填写已核对的事实'}).id('sceneFactValue').height(140).borderRadius(0).backgroundColor(AppTheme.surface)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.value=v)
    this.sourceSelector()
    Text('有效起点沿用当前场景的剧情时间。').fontSize(13).fontColor(AppTheme.muted).width('100%')
    Button('确认并保存事实',{type:ButtonType.Normal}).id('sceneFactSave').height(48).width('100%').borderRadius(0)
      .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy).onClick(()=>this.runAction('fact'))
    Text('已确认事实').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:16})
    ForEach(this.facts,(f:NarrativeFact)=>{
      Text(`#${f.id} · 对象 #${f.subjectId} · ${f.predicate}：${f.value}`).fontSize(14).lineHeight(22).fontColor(AppTheme.ink).width('100%')
        .padding({top:12,bottom:12}).border({width:{bottom:1},color:AppTheme.line}).copyOption(CopyOptions.InApp)
    },(f:NarrativeFact)=>String(f.id))
  }
  @Builder
  private knowledgeForm(){
    this.objectReference()
    Text('已确认事实编号').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.factId}).id('sceneKnowledgeFact').height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
      .enabled(!this.busy).onChange((v:string)=>this.factId=v)
    Text('知情人物编号').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.knowerId}).id('sceneKnowledgePerson').height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
      .enabled(!this.busy).onChange((v:string)=>this.knowerId=v)
    Text('获知时间坐标（可留空）').fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:this.acquired}).id('sceneKnowledgeTime').height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
      .enabled(!this.busy).onChange((v:string)=>this.acquired=v)
    Text('获知方式').fontSize(14).fontColor(AppTheme.ink).width('100%')
    Select([{value:'亲历'},{value:'听闻'},{value:'推测'}]).selected(this.grantMode).value(['亲历','听闻','推测'][this.grantMode])
      .id('sceneKnowledgeMode').width('100%').height(46).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink)
      .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onSelect((i:number)=>this.grantMode=i)
    this.sourceSelector()
    Button('确认获知记录',{type:ButtonType.Normal}).id('sceneKnowledgeSave').height(48).width('100%').borderRadius(0)
      .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy).onClick(()=>this.runAction('grant'))
    Text('整条消息可见性').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:16})
    Text('整条公开会包含消息中的全部内容，请先核对。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
    Button('向此人物公开所选消息',{type:ButtonType.Normal}).id('sceneKnowledgePublish').height(44).borderRadius(0).backgroundColor(Color.Transparent)
      .fontColor(AppTheme.accent).enabled(!this.busy).onClick(()=>this.runAction('audience'))
    Button('撤销此人物对该消息的可见性',{type:ButtonType.Normal}).id('sceneKnowledgeHide').height(44).borderRadius(0).backgroundColor(Color.Transparent)
      .fontColor(AppTheme.danger).enabled(!this.busy).onClick(()=>this.runAction('hide-message'))
    ForEach(this.grants,(g:KnowledgeRecord)=>{
      Row({space:12}){
        Text(`#${g.id} · 人物 #${g.knowerId} · 事实 #${g.factId} · 时间 ${g.acquiredAt??'未知'}`).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).layoutWeight(1)
        Button('撤销',{type:ButtonType.Normal}).height(44).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.danger).enabled(!this.busy).onClick(()=>this.revoke(g.id))
      }.width('100%').padding({top:8,bottom:8}).border({width:{bottom:1},color:AppTheme.line})
    },(g:KnowledgeRecord)=>String(g.id))
  }
  @Builder
  private previewForm(){
    Text('预览已保存的场景、事实和消息授权，不调用 AI。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
    Button('刷新资料预览',{type:ButtonType.Normal}).id('scenePreview').height(48).width('100%').borderRadius(0)
      .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy).onClick(()=>this.runAction('preview'))
    if(this.preview){Text(this.preview).fontSize(14).lineHeight(22).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.InApp).id('scenePreviewContent')}
  }

  private async getStore(): Promise<ConversationStore> {
    if (this.store === undefined) { this.store = new ConversationStore(getContext(this)); await this.store.init() }
    return this.store
  }
  private async load(): Promise<void> {
    const store = await this.getStore(); const memory = await store.getNarrativeMemory()
    const token = await memory.capture(this.conversationId)
    if (this.index === undefined) { this.index = new StoryIndexStore(getContext(this)); await this.index.init() }
    this.objects = await this.index.listStoryObjects(token.storyId)
    this.messages = (await store.getMessages(this.conversationId)).filter((m: ChatMessage) => !m.isError).reverse()
    this.sourceIndex = 0
    const scene = await (await store.getNarrativeScene()).getScene(this.conversationId)
    if (scene !== undefined) {
      this.timeText = token.storyTime === null ? '' : `${token.storyTime}`; this.locationId = scene.locationId === null ? '' : `${scene.locationId}`
      this.focusId = scene.focusId === null ? '' : `${scene.focusId}`
      this.actorsText = scene.actors.map((a: SceneActor) => `${a.objectId}`).join(',')
      this.slots = scene.actors.filter((a: SceneActor) => a.slotIndex >= 0).map((a: SceneActor) => `${a.slotIndex}:${a.objectId}`).join(',')
      this.pending = scene.pendingAction
    }
    const facts: NarrativeFact[] = []
    for (const o of this.objects) { facts.push(...await memory.listFacts(token, o.id, false, true)) }
    this.facts = facts; this.grants = await (await store.getNarrativeScene()).listKnowledge(this.conversationId)
    this.plotNodes=await memory.plotNodes(this.conversationId)
  }
  private number(v: string): number | null {
    if (v.trim().length === 0) { return null }
    if (!/^-?\d+$/.test(v.trim()) || !Number.isSafeInteger(Number(v))) { throw new Error('ID 或时间需填写整数') }
    return Number(v)
  }
  private async action(kind: string): Promise<void> {
    if (this.busy) { return }; this.busy = true; this.preview = ''
    try {
      const store = await this.getStore(); const memory = await store.getNarrativeMemory(); const scenes = await store.getNarrativeScene()
      const token = await memory.capture(this.conversationId)
      const msg = this.messages[this.sourceIndex]
      const source = msg === undefined ? null : await memory.messageDependency(this.conversationId, msg.id)
      if (kind === 'scene') {
        const draft = new NarrativeSceneDraft(); draft.requestKey = this.requestKey(); draft.storyTime = this.number(this.timeText)
        draft.locationId = this.number(this.locationId); draft.userId = null; draft.focusId = this.number(this.focusId)
        draft.pendingAction = this.pending; draft.source = source
        draft.actors = this.actorsText.trim().length === 0 ? [] : this.actorsText.split(/[,，]/).map((s: string) => new SceneActor(this.number(s) ?? 0))
        if (this.slots.trim().length > 0) {
          for (const binding of this.slots.split(/[,，]/)) {
            const parts = binding.split(':'); const id = this.number(parts[1] ?? '')
            const actor = draft.actors.find((a: SceneActor) => a.objectId === id)
            if (parts.length !== 2 || actor === undefined) { throw new Error('AI 绑定格式应为槽位:在场人物ID') }
            actor.slotIndex = this.number(parts[0]) ?? -1
          }
        }
        await scenes.saveScene(token, draft)
      } else if (kind === 'preview') {
        const packet = await scenes.compile(this.conversationId)
        this.preview = `${packet.context}\n已授权消息 ID：${packet.messageIds.join(',')}`
      } else {
        if (msg === undefined || source === null) { throw new Error('需先选择一条有效的消息作为证据') }
        if(kind==='fork'){
          await memory.startPlotBranch(token,source)
        } else if (kind === 'fact') {
          const draft = new NarrativeFactDraft(); draft.requestKey = this.requestKey(); draft.storyId = token.storyId
          draft.subjectId = this.number(this.subjectId) ?? 0; draft.predicate = this.predicate; draft.value = this.value
          draft.kind = 'branch'; draft.confirmed = true; draft.validFrom = this.number(this.timeText)
          draft.evidenceMessageId = msg.id; draft.dependencies = [source]; draft.evidenceStart = 0; draft.evidenceEnd = msg.content.length; draft.quote = msg.content
          await memory.saveFact(draft, token)
        } else if (kind === 'grant') {
          const draft = new KnowledgeDraft(); draft.requestKey = this.requestKey(); draft.factId = this.number(this.factId) ?? 0
          draft.knowerId = this.number(this.knowerId) ?? 0; draft.acquiredAt = this.number(this.acquired)
          draft.mode = ['witnessed', 'told', 'inferred'][this.grantMode] as 'witnessed' | 'told' | 'inferred'
          draft.source = source; draft.evidenceStart = 0; draft.evidenceEnd = msg.content.length; draft.quote = msg.content
          await scenes.grant(token, draft)
        } else if (kind === 'hide-message') { await scenes.hideMessage(token, source, this.number(this.knowerId) ?? 0) }
        else { await scenes.exposeMessage(token, source, [this.number(this.knowerId) ?? 0]) }
      }
      await this.load(); this.status = '已完成并核对数据库记录'
    } catch (e) { this.status = `操作失败：${String(e)}` } finally { this.busy = false }
  }
  private async revoke(id: number): Promise<void> {
    if (this.busy) { return }; this.busy = true
    try {
      const store = await this.getStore()
      await (await store.getNarrativeScene()).revoke(await (await store.getNarrativeMemory()).capture(this.conversationId), id)
      await this.load(); this.status = '已撤销知情授权'
    } catch (e) { this.status = String(e) } finally { this.busy = false }
  }
  private requestKey(): string { return `manual:${Date.now()}:${Math.random()}` }
  private sourceLabel(): string { const m = this.messages[this.sourceIndex]; return m === undefined ? '无消息（可确认初始场景）' : `#${m.id} ${m.content.substring(0, 32)}` }
  private messageOptions(): SelectOption[] { return this.messages.map((m: ChatMessage): SelectOption => { return { value: `#${m.id} ${m.content.substring(0, 40)}` } }) }
}
