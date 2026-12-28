import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { NavigationEntry } from '../component/NavigationEntry'
import { CanonKnowledgeStore } from '../service/CanonKnowledgeStore'
import { CanonEventMaintenance } from '../service/CanonEventMaintenance'
import { CanonEventCandidate,CanonEventDetail,CanonEventMerge,CanonEventQuote } from '../model/CanonEventReview'

interface EventReviewRoute { storyId?:string;sourceId?:string;name?:string }
@Component
struct CanonEventDetailPanel {
  @Prop detail:CanonEventDetail=new CanonEventDetail()
  @Prop first:boolean=true
  @Prop keep:number=0
  @Prop page:number=0
  @Prop busy:boolean=false
  onKeep:(id:number)=>void=()=>{}
  onPage:(next:boolean)=>void=()=>{}
  build(){
      Column({space:10}){
        Text(this.detail.event.title).fontSize(19).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
        Text(`${this.detail.event.timeline} · T${this.detail.event.id} · ${this.detail.facts} 条关联资料`).fontSize(13).fontColor(AppTheme.muted).width('100%')
        if(this.detail.event.participants){Text(`参与：${this.detail.event.participants}`).fontSize(14).fontColor(AppTheme.ink).width('100%')}
        if(this.detail.event.location){Text(`地点：${this.detail.event.location}`).fontSize(14).fontColor(AppTheme.ink).width('100%')}
        Button(this.keep===this.detail.event.id?'✓ 保留此名称':'保留此名称',{type:ButtonType.Normal}).id(this.first?'canonEventKeepFirst':'canonEventKeepSecond').height(44)
          .fontColor(this.keep===this.detail.event.id?AppTheme.accent:AppTheme.muted).backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.busy).onClick(()=>this.onKeep(this.detail.event.id))
        ForEach(this.detail.quotes,(quote:CanonEventQuote)=>{
          Text(`原文 ${quote.start}～${quote.end}`).fontSize(12).fontColor(AppTheme.muted).width('100%')
          Text(quote.text).fontSize(14).lineHeight(23).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.LocalDevice)
        },(quote:CanonEventQuote)=>`${quote.start}-${quote.end}`)
        Row({space:16}){
          if(this.page>0){Button('前一页出处',{type:ButtonType.Normal}).height(44).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.busy).onClick(()=>this.onPage(false))}
          if(this.detail.more){Button('更多出处',{type:ButtonType.Normal}).height(44).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.busy).onClick(()=>this.onPage(true))}
        }.width('100%')
      }.width('100%').padding({top:8,bottom:20}).border({width:{bottom:1},color:AppTheme.line})
  }
}

@Entry
@Component
struct CanonEventReviewPage {
  @State name:string='原作档案'
  @State candidates:CanonEventCandidate[]=[]
  @State selected:CanonEventCandidate|undefined=undefined
  @State first:CanonEventDetail|undefined=undefined
  @State second:CanonEventDetail|undefined=undefined
  @State keep:number=0
  @State page:number=0
  @State more:boolean=false
  @State firstPage:number=0
  @State secondPage:number=0
  @State history:CanonEventMerge[]=[]
  @State showHistory:boolean=false
  @State busy:boolean=false
  @State status:string=''
  private story:string='';private source:string=''
  private store:CanonKnowledgeStore|undefined
  private service:CanonEventMaintenance|undefined
  private work:Promise<void>=Promise.resolve()
  private scroller:Scroller=new Scroller()
  aboutToAppear():void{
    const route=router.getParams() as EventReviewRoute;this.story=route?.storyId??'';this.source=route?.sourceId??'';this.name=route?.name??'原作档案'
    this.run('load')
  }
  aboutToDisappear():void{this.work.finally(async()=>{await this.store?.close()}).catch(()=>{})}
  onBackPress():boolean{if(this.selected!==undefined){this.back();return true};return false}
  private back():void{if(this.selected!==undefined){this.selected=undefined;this.first=undefined;this.second=undefined;this.scroller.scrollTo({xOffset:0,yOffset:0})}else{router.back()}}
  private run(action:string,candidate?:CanonEventCandidate,id:number=0):void{if(!this.busy){this.work=this.action(action,candidate,id)}}
  private async action(action:string,candidate?:CanonEventCandidate,id:number=0):Promise<void>{
    this.busy=true
    try{
      if(this.store===undefined){this.store=new CanonKnowledgeStore(getContext(this));await this.store.init();this.service=await this.store.eventMaintenance()}
      const service=this.service!
      if(action==='detail'&&candidate!==undefined){this.selected=candidate;this.first=undefined;this.second=undefined;this.keep=candidate.first.id;this.firstPage=0;this.secondPage=0;this.status=''}
      if(action==='merge'&&this.selected!==undefined){
        const removed=this.keep===this.selected.first.id?this.selected.second.id:this.selected.first.id
        await service.merge(this.story,this.source,this.keep,removed);this.selected=undefined;this.page=0;this.status='已合并事件及关联资料；原始模型返回保留，可在合并记录中撤销。'
      }else if(action==='undo'){await service.undo(this.story,this.source,id);this.page=0;this.status='已撤销本次合并，事件与关联资料已恢复。'}
      else if(action==='load'){this.page=0}else if(action==='next'){this.page++}else if(action==='previous'){this.page=Math.max(0,this.page-1)}
      else if(action==='firstNext'){this.firstPage++}else if(action==='firstPrevious'){this.firstPage=Math.max(0,this.firstPage-1)}
      else if(action==='secondNext'){this.secondPage++}else if(action==='secondPrevious'){this.secondPage=Math.max(0,this.secondPage-1)}
      if(this.selected!==undefined){
        this.first=await service.detail(this.story,this.source,this.selected.first.id,this.firstPage*30)
        this.second=await service.detail(this.story,this.source,this.selected.second.id,this.secondPage*30)
      }else{this.candidates=await service.candidates(this.story,this.source,this.page*100);this.more=service.lastScanCount===100}
      this.history=await service.history(this.story,this.source);this.scroller.scrollTo({xOffset:0,yOffset:0})
    }catch(error){this.status=error instanceof Error?error.message:'操作未完成，请重试'}finally{this.busy=false}
  }
  build(){
    Column(){
      PageHeader({title:this.selected===undefined?'核对重复事件':'对照事件',subtitle:this.name,back:true,onBack:()=>this.back()})
      Scroll(this.scroller){
        Column({space:16}){
          if(this.status){Text(this.status).fontSize(14).lineHeight(23).fontColor(AppTheme.accent).width('100%').copyOption(CopyOptions.LocalDevice).id('canonEventReviewStatus')}
          if(this.busy){LoadingProgress().width(24).height(24)}
          if(this.selected===undefined){
            Text('标题相近或引用了同一组原文的记录会列在这里。请对照原文，确认是同一件事再合并。')
              .fontSize(13).lineHeight(22).fontColor(AppTheme.muted).width('100%')
            if(!this.busy&&this.candidates.length===0){Text(this.more?'本页没有匹配候选，可继续扫描下一页。':'本页暂无疑似重复事件。')
              .fontSize(15).fontColor(AppTheme.ink).width('100%').id('canonEventReviewEmpty')}
            ForEach(this.candidates,(item:CanonEventCandidate)=>{
              NavigationEntry({title:item.first.title,detail:`与“${item.second.title}”对照 · ${item.evidenceMatch?'出处包含，可能是同一事件中的不同动作':item.sharedEvidence+' 处重叠出处'}`,
                controlId:`canonEventPair_${item.first.id}_${item.second.id}`,disabled:this.busy,onOpen:()=>this.run('detail',item)})
            },(item:CanonEventCandidate)=>`${item.first.id}-${item.second.id}`)
            Row({space:20}){
              if(this.page>0){Button('上一页',{type:ButtonType.Normal}).id('canonEventPrevious').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0).height(44).enabled(!this.busy).onClick(()=>this.run('previous'))}
              Text(`第 ${this.page+1} 页`).fontSize(13).fontColor(AppTheme.muted).layoutWeight(1)
              if(this.more){Button('继续扫描',{type:ButtonType.Normal}).id('canonEventNext').backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0).height(44).enabled(!this.busy).onClick(()=>this.run('next'))}
            }.width('100%')
            Button('重新检查',{type:ButtonType.Normal}).id('canonEventRefresh').height(44).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).borderRadius(0).enabled(!this.busy).onClick(()=>this.run('load'))
            Text(this.showHistory?'合并记录 ∧':'合并记录 ∨').fontSize(16).fontColor(AppTheme.ink).width('100%').padding({top:20,bottom:12})
              .border({width:{top:1},color:AppTheme.line}).id('canonEventHistoryToggle').onClick(()=>this.showHistory=!this.showHistory)
            if(this.showHistory){
              if(this.history.length===0){Text('暂无合并记录').fontSize(13).fontColor(AppTheme.muted)}
              ForEach(this.history,(item:CanonEventMerge)=>{
                Column({space:8}){
                  Text(item.title).fontSize(15).fontColor(AppTheme.ink).width('100%')
                  Text(`T${item.removed} → T${item.keep}${item.undone?' · 已撤销':''}`).fontSize(13).fontColor(AppTheme.muted).width('100%').id(`canonEventHistoryState_${item.id}`)
                  if(!item.undone){Button('撤销此次合并',{type:ButtonType.Normal}).id(`canonEventUndo_${item.id}`).height(44).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).borderRadius(0).enabled(!this.busy).onClick(()=>this.run('undo',undefined,item.id))}
                }.width('100%').padding({bottom:12}).border({width:{bottom:1},color:AppTheme.line})
              },(item:CanonEventMerge)=>`${item.id}-${item.undone?'undone':'active'}`)
            }
          }else{
            Text('选择保留的事件名称。合并后保留两边的资料、出处与可用时间关系；旧编号仍能关联到保留事件。').fontSize(13).lineHeight(22).fontColor(AppTheme.muted).width('100%')
            if(this.first!==undefined){
              CanonEventDetailPanel({detail:this.first,first:true,keep:this.keep,page:this.firstPage,busy:this.busy,
                onKeep:(id:number)=>this.keep=id,onPage:(next:boolean)=>this.run(next?'firstNext':'firstPrevious')})
            }
            if(this.second!==undefined){
              CanonEventDetailPanel({detail:this.second,first:false,keep:this.keep,page:this.secondPage,busy:this.busy,
                onKeep:(id:number)=>this.keep=id,onPage:(next:boolean)=>this.run(next?'secondNext':'secondPrevious')})
            }
            Text('确认两条记录描述同一事件后再合并。若各自描述独立动作，可以保留两条。').fontSize(13).lineHeight(22).fontColor(AppTheme.muted).width('100%')
            Button('确认合并',{type:ButtonType.Normal}).id('canonEventMerge').height(48).width('100%').backgroundColor(AppTheme.accentFill).fontColor(Color.White).borderRadius(0).enabled(!this.busy&&this.keep>0&&this.first!==undefined&&this.second!==undefined).onClick(()=>this.run('merge'))
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding(20)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
}
