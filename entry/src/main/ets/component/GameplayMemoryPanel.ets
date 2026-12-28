import { AppTheme } from './AppTheme'
import { router } from '@kit.ArkUI'
import { ConversationStore } from '../service/ConversationStore'
import { AssociationRecord, AssociationSnapshot, NarrativeTimePoint } from '../service/NarrativeAssociationIndex'

import { NavigationEntry } from './NavigationEntry'

class GameplayPropertyGroup {
  subject: number = 0
  name: string = ''
  records: AssociationRecord[] = []
}

/** 两个入口共用实际发送时使用的关联索引，不另造一份UI专属“时间线”。 */
@Component
export struct GameplayMemoryPanel {
  @Prop conversationId: string = ''
  @Prop sceneMode: boolean = false
  @Prop @Watch('reload') refreshToken: number = 0
  onInspect: () => void = () => {}
  @State snapshot: AssociationSnapshot = new AssociationSnapshot()
  @State query: string = ''
  @State status: string = ''
  @State busy: boolean = false
  @State viewNode: number = 0
  @State showHistory: boolean = false
  @State showSources: boolean = false
  @State showPending: boolean = false
  @State showOptions: boolean = false
  @State visibleCount: number = 40
  @State dataRevision: number = 0
  private store: ConversationStore | undefined
  private active: boolean = true
  private request: number = 0
  private work: Promise<void> = Promise.resolve()
  private reload(): void { this.refresh() }

  aboutToAppear(): void { this.work=this.load() }
  aboutToDisappear(): void {
    this.active=false;this.request++
    this.work.finally(async()=>await this.store?.close()).catch(()=>{})
  }

  build() {
    Column({space:20}) {
      Column({space:8}) {
        Row() {
          Text('本会话 · 当前进度').fontSize(12).fontColor(AppTheme.muted).layoutWeight(1)
          Button('刷新',{type:ButtonType.Normal}).height(32).fontSize(13).borderRadius(0)
            .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).padding({left:12,right:0})
            .id('gameplayRefresh').enabled(!this.busy).onClick(()=>this.refresh())
        }.width('100%')
        Text(this.snapshot.cursor>0?this.nodeName(this.snapshot.cursor):'尚无事件记录')
          .fontSize(18).fontWeight(FontWeight.Medium).lineHeight(27).fontColor(AppTheme.ink).width('100%').id('gameplayCurrentEvent')
        if(this.snapshot.cursor===0){
          Text('整理聊天中的实际剧情后，这里会显示当前进度。').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({bottom:16}).border({width:{bottom:1},color:AppTheme.line})
      if(this.viewNode>0){
        Column({space:8}) {
          Text('正在查看历史').fontSize(12).fontColor(AppTheme.accent).width('100%')
          Text(this.nodeName(this.viewNode)).fontSize(16).lineHeight(24).fontColor(AppTheme.ink).width('100%')
          Button('回到当前进度',{type:ButtonType.Normal}).id('gameplayReturnCurrent').borderRadius(0)
            .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).padding({left:0,right:12}).height(40)
            .enabled(!this.busy).onClick(()=>{this.viewNode=0;this.refresh();this.onInspect()})
        }.width('100%').alignItems(HorizontalAlign.Start).padding({left:12,top:4,bottom:4}).border({width:{left:2},color:AppTheme.accent})
      }
      if(this.snapshot.pendingCount>0||this.snapshot.pendingChangeCount>0){
        Column({space:8}) {
          Row({space:8}) {
            Text(`${this.snapshot.pendingCount} 条来源待整理 · ${this.snapshot.pendingChangeCount} 项待核对`)
              .fontSize(13).lineHeight(21).fontColor(AppTheme.accent).layoutWeight(1)
            Text(this.showPending?'收起':'查看').fontSize(13).fontColor(AppTheme.accent)
          }.width('100%').constraintSize({minHeight:44}).id('gameplayPendingMemory').onClick(()=>this.showPending=!this.showPending)
          if(this.showPending){
            NavigationEntry({title:'查看待处理资料',controlId:'gameplayOpenArchive',
              onOpen:()=>router.pushUrl({url:'pages/MemoryEditorialPage',params:{kind:'play',conversationId:this.conversationId}})})
          }
        }.width('100%')
      }
      Column({space:8}) {
        Row({space:8}) {
          TextInput({text:this.query,placeholder:'查人物、旧名、事件或设定'})
            .height(46).layoutWeight(1).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
            .fontColor(AppTheme.ink).padding({left:12,right:12}).onChange((v:string)=>this.query=v)
            .onSubmit(()=>this.refresh()).id('gameplayAssociationQuery')
          Button('搜索',{type:ButtonType.Normal}).height(46).fontSize(14).borderRadius(0).padding({left:16,right:16})
            .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('gameplaySearch').enabled(!this.busy).onClick(()=>this.refresh())
        }.width('100%')
        if(this.query){
          Button('清除查询',{type:ButtonType.Normal}).height(36).fontSize(13).borderRadius(0).padding({left:0,right:12})
            .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).id('gameplayClearSearch')
            .enabled(!this.busy).onClick(()=>{this.query='';this.refresh()})
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
      if(this.busy){LoadingProgress().width(26).height(26)}
      if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.danger).width('100%').id('gameplayStatus')}
      if(this.sceneMode||this.query.trim().length>0||this.viewNode>0){
        Column({space:0}) {
          Row({space:8}) {
            Text(this.sceneMode?'人物与场景':this.viewNode>0?'该事件时点的属性':'关联资料')
              .fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1).id('gameplayPropertiesTitle')
            Text(this.showOptions?'收起筛选 ∧':'显示筛选 ∨').fontSize(13).fontColor(AppTheme.accent)
          }.width('100%').height(44).id('gameplayDisplayOptions').onClick(()=>this.showOptions=!this.showOptions)
          if(this.showOptions){
            Row({space:12}) {
              Text('历史版本与时间待定位资料').fontSize(13).lineHeight(21).fontColor(AppTheme.ink).layoutWeight(1)
              Toggle({type:ToggleType.Switch,isOn:this.showHistory}).selectedColor(AppTheme.accent)
                .onChange((v:boolean)=>{this.showHistory=v;this.visibleCount=40}).id('gameplayHistoryToggle')
            }.width('100%').constraintSize({minHeight:48})
            Row({space:12}) {
              Text('原始出处').fontSize(13).fontColor(AppTheme.ink).layoutWeight(1)
              Toggle({type:ToggleType.Switch,isOn:this.showSources}).selectedColor(AppTheme.accent)
                .onChange((v:boolean)=>this.showSources=v).id('gameplaySourcesToggle')
            }.width('100%').constraintSize({minHeight:48})
          }
          if(!this.showOptions&&(this.showHistory||this.showSources)){
            Text(`${this.showHistory?'已显示历史版本':''}${this.showHistory&&this.showSources?' · ':''}${this.showSources?'已显示出处':''}`)
              .fontSize(12).fontColor(AppTheme.muted).width('100%')
          }
        }.width('100%')
        Column({space:16}) {
          if(this.filteredRecords().length===0&&!this.busy){
            Text(this.query.trim()?'未找到匹配资料。可换个人物、事件或设定名称搜索。':'尚无已整理的人物状态、场景或知情资料。可从右上角“管理资料”查看整理情况。')
              .fontSize(13).lineHeight(22).fontColor(AppTheme.muted).width('100%').padding({top:8,bottom:16})
          }
          ForEach(this.propertyGroups(),(group:GameplayPropertyGroup)=>{
            Column({space:0}) {
              Text(group.name).fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
                .padding({top:12,bottom:8}).id(`gameplayPerson_${group.subject}`)
              ForEach(group.records,(record:AssociationRecord)=>{this.propertyRow(record)},(record:AssociationRecord)=>`property:${record.id}:${this.dataRevision}`)
            }.width('100%').alignItems(HorizontalAlign.Start)
          },(group:GameplayPropertyGroup)=>`person:${group.subject}:${this.dataRevision}:${this.showHistory}:${this.visibleCount}`)
          if(this.filteredRecords().length>this.visibleCount){
            Button('查看更多资料',{type:ButtonType.Normal}).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
              .id('gameplayMoreProperties').onClick(()=>this.visibleCount+=40)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if(this.sceneMode){
        NavigationEntry({title:'按事件查看历史',controlId:'gameplayOpenTimeline',
          onOpen:()=>router.pushUrl({url:'pages/NarrativeTimelinePage',params:{conversationId:this.conversationId}})})
      }else{
        Column({space:8}) {
          Text('剧情事件').fontSize(17).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').id('gameplayEventsTitle')
          Text('最近的事件在前；查看历史不会改变当前进度。').fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
        }.width('100%')
        Column({space:0}) {
          if(this.snapshot.nodes.length===0&&!this.busy){
            Text('还没有已整理的剧情事件。').fontSize(13).lineHeight(22).fontColor(AppTheme.muted).width('100%').padding(16)
          }
          ForEach(this.snapshot.nodes,(node:NarrativeTimePoint)=>{
            Column({space:0}) {
              Row({space:12}) {
                Column({space:7}) {
                  Text(`${node.id===this.snapshot.cursor?'当前 · ':''}${this.modeLabel(node.mode)}`)
                    .fontSize(12).fontColor(node.id===this.snapshot.cursor?AppTheme.accent:AppTheme.muted).width('100%')
                  Text(node.label||'未命名事件').fontSize(16).fontWeight(FontWeight.Medium).lineHeight(24).fontColor(AppTheme.ink).width('100%')
                  if(node.parents.length>0){
                    Text(`承接 ${node.parents.map((id:number)=>this.nodeName(id)).join('；')}`)
                      .fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
                  }
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text('›').fontSize(24).fontColor(AppTheme.muted)
              }.width('100%').padding({top:16,bottom:16}).id(`gameplayViewEvent_${node.id}`).enabled(!this.busy)
                .accessibilityText(`${node.label||'未命名事件'}，查看该时点的属性`)
                .onClick(()=>{this.viewNode=node.id;this.refresh();this.onInspect()})
              Divider().color(AppTheme.line)
            }.width('100%')
          },(node:NarrativeTimePoint)=>`point:${node.id}:${this.dataRevision}`)
        }.width('100%')
        if(this.snapshot.more){
          Button('查看更早事件',{type:ButtonType.Normal}).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent)
            .id('gameplayEarlierEvents').enabled(!this.busy).onClick(()=>this.refresh(true))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private propertyRow(record:AssociationRecord) {
    Column({space:0}) {
      Row({space:14}) {
        Text(record.attribute).fontSize(13).lineHeight(22).fontColor(AppTheme.muted).width(76)
        Column({space:6}) {
          Text(record.value).fontSize(15).lineHeight(23).fontColor(AppTheme.ink).copyOption(CopyOptions.InApp).width('100%')
          Text(`${record.lastKnown?'上次已知 · 后续待核对':record.current?(this.viewNode>0?'该时点成立':'当前有效'):record.node>0?'历史或其他时点':'时间待定位'}${record.knower>0?` · ${this.personName(record.knower)}的认知`:''}${record.basis==='inferred'?' · 行为推断':record.basis==='belief'?' · 人物认知':''}`)
            .fontSize(12).lineHeight(19).fontColor(AppTheme.muted).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top).padding({top:12,bottom:12})
      if(this.showSources){
        Column({space:6}) {
          Text(`${record.label||'时间待定位'} · ${record.message<0?'初始设定':`聊天消息 ${record.message}`}`)
            .fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
          Text(record.quote).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).copyOption(CopyOptions.InApp).width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start).padding(16).backgroundColor(AppTheme.surfaceMuted).id(`gameplaySource_${record.id}`)
      }
      Divider().color(AppTheme.line)
    }.width('100%').alignItems(HorizontalAlign.Start).id(`gameplayProperty_${record.id}`)
  }

  private nodeName(id:number):string{return this.snapshot.nodes.find((node:NarrativeTimePoint)=>node.id===id)?.label||`事件标记 ${id}`}
  private personName(id:number):string{return this.snapshot.frame.records.find((record:AssociationRecord)=>record.subject===id)?.name||'该人物'}
  private modeLabel(mode:string):string{return mode==='advance'?'实际剧情':mode==='correction'?'设定更正':mode==='recall'?'回忆资料':mode==='forecast'?'假设/未来资料':'资料记录'}
  private filteredRecords():AssociationRecord[]{return this.snapshot.frame.records.filter((r:AssociationRecord)=>this.showHistory||r.current||r.lastKnown).sort((a:AssociationRecord,b:AssociationRecord)=>Number(b.current)-Number(a.current)||b.message-a.message)}
  private propertyGroups():GameplayPropertyGroup[]{
    const groups:GameplayPropertyGroup[]=[]
    const subjects=new Map<number,GameplayPropertyGroup>()
    for(const record of this.filteredRecords().slice(0,this.visibleCount)){
      let group=subjects.get(record.subject)
      if(group===undefined){group=new GameplayPropertyGroup();group.subject=record.subject;group.name=record.name;subjects.set(record.subject,group);groups.push(group)}
      group.records.push(record)
    }
    return groups
  }
  private refresh(earlier:boolean=false):void{this.work=this.load(earlier)}
  private async load(earlier:boolean=false):Promise<void>{
    if(this.busy){return};this.busy=true;const request=++this.request
    try{
      if(!this.conversationId){throw new Error('缺少会话')}
      if(this.store===undefined){this.store=new ConversationStore(getContext(this));await this.store.init()}
      const before=earlier?this.snapshot.nodes[this.snapshot.nodes.length-1]?.id??0:0
      const result=await(await this.store.getAutomaticMemory()).inspectAssociations(this.conversationId,this.query,this.viewNode,before)
      if(!this.active||request!==this.request){return}
      if(earlier){result.nodes=[...this.snapshot.nodes,...result.nodes]}
      this.snapshot=result;this.dataRevision++;this.status='';this.visibleCount=40
    }catch(error){if(this.active&&request===this.request){this.status=error instanceof Error?error.message:String(error)}}
    finally{if(this.active&&request===this.request){this.busy=false}}
  }
}
