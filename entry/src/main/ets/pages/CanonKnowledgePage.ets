import { router } from '@kit.ArkUI'
import { preferences } from '@kit.ArkData'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { NavigationEntry } from '../component/NavigationEntry'
import { CanonRecord,CanonStatus,CanonPending,CanonJob,CanonJobOptions,CanonArchiveEntry,CanonRecordScope,CanonSavedResponse,CanonRepairIssue,validateCanonJobOptions,canonJobLabel } from '../model/CanonKnowledge'
import { CanonCostEstimate,CanonTokenRange,canonRangeText,canonTokenText } from '../model/CanonEstimate'
import { CanonKnowledgeStore } from '../service/CanonKnowledgeStore'
import { CanonFormatRule, CanonRuleSection, canonRuleFields, canonRuleEnumFields, canonRuleEnumValues } from '../model/CanonResponse'
import { CanonSpan } from '../model/CanonKnowledge'
import { canonReplacementOptions,canonRecoveryHelp } from '../model/CanonRecovery'
import { canonAiRecoveryLabel } from '../model/CanonAiRecovery'
import { CanonOrganizer, CanonProvider, CanonAutomaticRecovery, CloudCanonProvider, canonOrganizerFailure } from '../service/CanonOrganizer'
import { canonAiConnection,requireCanonConnectionConfig } from '../service/CanonAiConnection'
import { CanonRecoveryOptions,validateCanonRecoveryOptions } from '../model/CanonRecoveryOptions'
import { loadCanonRecoveryOptions,saveCanonRecoveryOptions,requireCanonRecoveryConfig } from '../service/CanonRecoverySettings'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiConnectionProfile } from '../service/AiConnectionProfiles'
import { ConversationStore } from '../service/ConversationStore'
import { AiConfig } from '../service/AiClient'
import { AiCallContext } from '../model/AiCallRecord'

interface CanonPageParams { storyId:string;sourceId:string;name:string; archive?:boolean }
@Entry
@Component
struct CanonKnowledgePage {
  @State title:string='原作整理'
  @State summary:CanonStatus=new CanonStatus()
  @State records:CanonRecord[]=[]
  @State query:string=''
  @State tab:number=-1
  @State showRepairDetail:boolean=false
  @State entries:CanonArchiveEntry[]=[]
  @State selected:CanonArchiveEntry|undefined=undefined
  @State category:number=0
  @State allRecords:boolean=false
  @State moreEntries:boolean=false
  @State moreRecords:boolean=false
  @State archiveBusy:boolean=false
  @State evidenceKey:string=''
  @State estimate:CanonCostEstimate|undefined=undefined
  @State estimating:boolean=false
  @State estimateError:string=''
  @State savedRaw:string=''
  @State showSaved:boolean=false
  @State showModelRaw:boolean=false
  @State selectedResponse:CanonSavedResponse|undefined=undefined
  @State editingResponse:boolean=false
  @State responseDraft:string=''
  @State repairIssues:CanonRepairIssue[]=[]
  @State formatRules:CanonFormatRule[]=[]
  @State showRuleEditor:boolean=false
  @State ruleKind:number=0
  @State ruleSection:number=3
  @State ruleField:number=0
  @State ruleTarget:number=0
  @State ruleFrom:string=''
  @State editingField:boolean=false
  @State showFieldSource:boolean=false
  @State fieldDraft:string=''
  @State tokens:string='16384'
  @State characters:string='10000'
  @State batches:string='1'
  @State timeout:string='0'
  @State mode:number=0
  @State maxRequests:string='1'
  @State job:CanonJob|undefined=undefined
  @State model:string=''
  @State connections:AiConnectionProfile[]=[]
  @State connectionIndex:number=-1
  @State repairTokens:string='16384'
  @State repairTimeout:string='0'
  @State repairAttempts:string='5'
  @State repairRequests:string='0'
  @State repairAutomatic:boolean=true
  @State repairConnectionIndex:number=-1
  @State repairConnectionId:string=''
  @State repairDetails:boolean=false
  @State status:string=''
  @State busy:boolean=false
  @State loaded:boolean=false
  @State pendingItems:CanonPending[]=[]
  @State dataRevision:number=0
  @State reviewChoice:number=-1
  private story:string='';private source:string=''
  private store:CanonKnowledgeStore|undefined
  private organizer:CanonOrganizer=new CanonOrganizer()
  private visible:boolean=true
  private estimateRevision:number=0
  private estimateAgain:boolean=false
  private scroller:Scroller=new Scroller()
  private monitor:number=-1
  private refreshing:boolean=false
  private calls:ConversationStore|undefined
  private async auditConfig(config:AiConfig):Promise<void>{
    if(this.calls===undefined){this.calls=new ConversationStore(getContext(this))}
    const context=new AiCallContext();context.storyId=this.story;context.sourceId=this.source
    config.audit=(await this.calls.getAiCalls()).bind(context)
  }
  private sectionHistory:number[]=[]
  aboutToAppear():void{this.visible=true;if(this.loaded){this.resumeView()}else{this.load()}}
  aboutToDisappear():void{this.visible=false;if(this.monitor>=0){clearInterval(this.monitor);this.monitor=-1};if(!this.busy){this.store?.close();this.calls?.close()}}
  onPageShow():void{
    if(this.loaded&&this.tab===1){if(this.selected!==undefined){this.loadRecords()}else{this.loadArchive()}}
    if(this.loaded&&this.tab===2&&!this.busy){this.refresh()}
  }
  onBackPress():boolean{if(this.tab!==-1){this.back();return true};return false}
  build(){
    Column(){
      PageHeader({title:this.pageTitle(),subtitle:this.title,back:true,onBack:()=>{this.back()},action:this.tab===1&&this.loaded?'管理资料':'',actionId:'canonManage',
        onAction:()=>router.pushUrl({url:'pages/MemoryEditorialPage',params:{kind:'canon',storyId:this.story,sourceId:this.source}})})
      if(this.tab===2&&this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).width('100%')
        .padding({left:20,right:20,bottom:10}).copyOption(CopyOptions.LocalDevice).id('canonRepairStatus')}
      Scroll(this.scroller){
        Column({space:16}){
          if(!this.loaded){
            if(!this.status){LoadingProgress().width(24).height(24)}
            Text(this.status||'正在读取原作档案…').fontSize(14).fontColor(AppTheme.muted).width('100%').id('canonLoading')
            if(this.status){
              Button('重新读取',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
                .onClick(()=>{this.status='';this.load()})
            }
          }else if(this.tab===-1){this.overviewView()}
          else if(this.tab===0){this.taskView()}
          else if(this.tab===2){this.repairView()}
          else if(this.tab===3){
            this.settingsView()
            if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonStatus')}
          }else if(this.tab===4){this.estimateView()}
          else if(this.tab===5){
            this.recoverySettingsView()
            if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonRecoverySettingsStatus')}
          }
          else{this.archiveView()}
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart)
      if(this.tab===0||(this.tab===2&&this.busy)){this.taskActions()}
      if(this.tab===3){
        Row(){
          Button('保存参数并预估',{type:ButtonType.Normal}).borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill).height(48).width('100%')
            .id('canonSave').enabled(this.loaded&&!this.busy).onClick(()=>{this.save()})
        }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
      }
      if(this.tab===5){
        Row(){
          Button('保存恢复设置',{type:ButtonType.Normal}).borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill).height(48).width('100%')
            .id('canonRecoverySave').enabled(this.loaded&&!this.busy).onClick(()=>{this.saveRecovery()})
        }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  private overviewView(){
    Column({space:12}){
      Row(){
        Text('原作整理进度').fontSize(14).fontColor(AppTheme.muted).layoutWeight(1)
        Text(`${this.summary.sourceLength>0?(100*this.summary.savedCharacters/this.summary.sourceLength).toFixed(2):'0.00'}%`)
          .fontSize(24).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
      }.width('100%')
      Progress({value:this.summary.sourceLength>0?100*this.summary.savedCharacters/this.summary.sourceLength:0,total:100,type:ProgressType.Linear})
        .width('100%').color(AppTheme.accent).backgroundColor(AppTheme.line).style({strokeWidth:4})
      Text(`已整理 ${this.summary.savedCharacters} / ${this.summary.sourceLength} 字符`)
        .fontSize(13).fontColor(AppTheme.muted).width('100%')
    }.width('100%').padding({top:4,bottom:20}).border({width:{bottom:1},color:AppTheme.line})
    Column({space:10}){
      this.sectionLink('整理任务',this.busy?'正在运行':this.summary.scannedEnd>0?'可继续整理':'未开始','canonTaskTab',0)
      this.sectionLink('整理参数','','canonSettingsToggle',3)
      this.sectionLink('用量预估','','canonEstimateDetailsToggle',4)
      this.sectionLink('待补处理',this.summary.pending>0?`${this.summary.pending} 段待补`:'暂无待补','canonRepairTab',2)
      this.sectionLink('查阅档案',`已保存 ${this.summary.facts} 条属性与关系`,'canonArchiveTab',1)
      NavigationEntry({title:'AI 调用记录',controlId:'canonAiCalls',
        onOpen:()=>router.pushUrl({url:'pages/AiCallsPage',params:{storyId:this.story,sourceId:this.source}})})
      NavigationEntry({title:'核对重复事件',controlId:'canonEventReview',disabled:!this.loaded||this.busy,
        onOpen:()=>router.pushUrl({url:'pages/CanonEventReviewPage',params:{storyId:this.story,sourceId:this.source,name:this.title}})})
    }.width('100%')
  }
  @Builder
  private sectionLink(title:string,detail:string,id:string,section:number){
    NavigationEntry({title,detail,controlId:id,disabled:!this.loaded,onOpen:()=>{this.openSection(section)}})
  }
  @Builder
  private taskView(){
    Column({space:8}){
      Text(`${this.summary.sourceLength>0?(100*this.summary.savedCharacters/this.summary.sourceLength).toFixed(2):'0.00'}%`)
        .fontSize(34).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').id('canonRemaining')
      Text(`已整理 ${this.summary.savedCharacters} / ${this.summary.sourceLength} 字符 · ${this.summary.batches} 段`)
        .fontSize(14).fontColor(AppTheme.muted).width('100%').id('canonProgress')
      Text(`对象 ${this.summary.entities} · 事件 ${this.summary.events} · 属性与关系 ${this.summary.facts}`)
        .fontSize(14).fontColor(AppTheme.ink).width('100%')
      Text(canonJobLabel(this.job)).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonJob')
    }.width('100%').padding({top:4,bottom:16}).border({width:{bottom:1},color:AppTheme.line})
    Row(){
      Text('本轮整理').fontSize(18).fontColor(AppTheme.ink).layoutWeight(1)
      Text('调整参数 ›').fontSize(14).fontColor(AppTheme.accent).id('canonTaskSettings')
        .onClick(()=>{this.openSection(3)})
    }.width('100%')
    Text(`整理模型：${this.model||'尚未选择连接'}`).fontSize(14).fontColor(AppTheme.ink).width('100%').id('canonModel')
    Text(`最多请求 ${this.maxRequests} 次 · 每次输出预算 ${this.tokens} Token · ${Number(this.timeout)===0?'不限等待时间':'等待 '+this.timeout+' 秒'}`)
      .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonRunPlan')
    Text(this.repairAutomatic?`自动补正已开启 · ${this.repairModelName()} · 每段最多 ${this.repairAttempts} 次额外请求${Number(this.repairRequests)>0?'，本轮合计最多 '+this.repairRequests+' 次':''}`:'自动补正已关闭 · 入库失败时保留待补')
      .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonAutoRecoveryPlan')
    Text('调整自动补正 ›').fontSize(14).fontColor(AppTheme.accent).id('canonTaskRecoverySettings').onClick(()=>{this.openSection(5)})
    if(this.estimate!==undefined){
      Column({space:8}){
        Text(`本轮约 ${this.estimate.runCalls} 次请求`).fontSize(16).fontColor(AppTheme.ink).width('100%').id('canonEstimateRun')
        Text(`预计输入 ${canonRangeText(this.estimate.runInput)} Token`)
          .fontSize(14).fontColor(AppTheme.ink).width('100%')
        Text(this.estimate.outputSamples>0?`预计输出 ${canonRangeText(this.estimate.runOutput)} Token`:'预计输出：样本不足，暂无法估算')
          .fontSize(14).fontColor(AppTheme.ink).width('100%')
        if(this.estimate.outputMayExceedBudget){
          Text('按已有样本，每段输出可能超过当前预算。可缩短每段原文或调高输出预算，再重新预估。')
            .fontSize(13).fontColor(AppTheme.danger).width('100%').id('canonEstimateAdvice')
        }
      }.width('100%')
    }else{
      Text(this.estimating?'正在本地预估…':this.estimateError||'参数已变化，请重新预估用量。').fontSize(14).fontColor(AppTheme.muted).width('100%').id('canonEstimatePending')
    }
    if(this.job!==undefined&&this.job.state!=='completed'&&this.job.requested<this.job.options.maxRequests&&
      (this.job.options.mode==='remaining'||this.job.committed+(this.job.deferred??0)<this.job.options.batches)&&this.summary.scannedEnd<this.summary.sourceLength){
      Button('继续上次任务（沿用原上限）',{type:ButtonType.Normal}).borderRadius(0).id('canonResumeJob')
        .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
        .enabled(this.loaded&&!this.busy&&!this.estimating).onClick(()=>{this.run('resume')})
      Text(`沿用 ${this.job.model} · 原新增请求上限 ${this.job.options.maxRequests}，已发 ${this.job.requested} 次；不会重新计算为一整批。`)
        .fontSize(12).fontColor(AppTheme.muted).width('100%')
    }
    if(this.summary.pending>0){
      Text(`${this.summary.pending} 段需要补充 · 前往处理 ›`).fontSize(14).fontColor(AppTheme.accent).width('100%').padding({top:8,bottom:8})
        .id('canonTaskPending').onClick(()=>{this.openSection(2)})
    }
    if(this.status){Text(this.status).fontSize(13).fontColor(AppTheme.muted).width('100%').id('canonStatus')}
    Text('查看完整用量预估 ›').fontSize(14).fontColor(AppTheme.accent).width('100%').padding({top:12,bottom:8})
      .border({width:{top:1},color:AppTheme.line}).id('canonTaskEstimate').onClick(()=>{this.openSection(4)})
  }
  @Builder
  private taskActions(){
    Row({space:12}){
      if(this.busy){
        Button('立即取消',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.danger).backgroundColor(Color.Transparent).height(48).layoutWeight(1).id('canonCancel')
          .onClick(()=>{this.organizer.stop();this.status='正在取消；已保存的进度保留'})
        Button('本段完成后暂停',{type:ButtonType.Normal}).borderRadius(0).fontColor(Color.White).backgroundColor(AppTheme.accentFill).height(48).layoutWeight(2).id('canonStop')
          .onClick(()=>{this.organizer.pause();this.status='本段保存后暂停，不再发送下一段'})
      }else{
        Button('重新预估',{type:ButtonType.Normal}).borderRadius(0).id('canonEstimate').fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(48).layoutWeight(1)
          .enabled(this.loaded&&!this.estimating).onClick(()=>{this.calculateEstimate()})
        Button(this.estimate===undefined?'先预估用量':this.summary.scannedEnd>0?'继续整理':'开始整理',{type:ButtonType.Normal})
          .borderRadius(0).id('canonStart').backgroundColor(AppTheme.accentFill).fontColor(Color.White).height(48).fontSize(17).fontWeight(FontWeight.Medium).layoutWeight(2)
          .enabled(this.loaded&&!this.estimating&&this.summary.scannedEnd<this.summary.sourceLength).onClick(()=>{this.run('plan')})
      }
    }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
  }
  @Builder
  private estimateView(){
    if(this.estimate!==undefined){
      Text('本轮预估').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
      Column({space:8}){
        Text(`约 ${this.estimate.runCalls} 次请求`).fontSize(16).fontColor(AppTheme.ink).width('100%')
        Text(`输入 ${canonRangeText(this.estimate.runInput)} Token`).fontSize(14).fontColor(AppTheme.ink).width('100%')
        Text(this.estimate.outputSamples>0?`输出 ${canonRangeText(this.estimate.runOutput)} Token`:'输出样本不足，暂无法估算').fontSize(14).fontColor(AppTheme.muted).width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding({bottom:20}).border({width:{bottom:1},color:AppTheme.line})
      Text('剩余原作预估').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
      this.estimateDetailsView()
    }else{
      Text(this.estimating?'正在本地预估…':this.estimateError||'尚未完成预估').fontSize(14).fontColor(AppTheme.muted).width('100%')
    }
    Button('重新预估（不调用 AI）',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
      .id('canonEstimate').enabled(this.loaded&&!this.busy&&!this.estimating).onClick(()=>{this.calculateEstimate()})
  }
  @Builder
  private estimateDetailsView(){
    Column({space:8}){
      if(this.estimate!==undefined){
        Text(`剩余 ${this.estimate.remaining} 字符 · 全书约 ${this.estimate.fullCallsLow}～${this.estimate.fullCallsHigh} 次请求`)
          .fontSize(14).fontColor(AppTheme.ink).width('100%').id('canonEstimateFull')
        Text(`预计输入 ${canonRangeText(this.estimate.input)} Token`).fontSize(14).fontColor(AppTheme.ink).width('100%').id('canonEstimateInput')
        Text(this.estimate.outputSamples>0?`预计输出 ${canonRangeText(this.estimate.output)} Token · 参考 ${this.estimate.outputSamples} 段结果`:'输出样本不足，暂无法估算')
          .fontSize(14).fontColor(AppTheme.ink).width('100%').id('canonEstimateOutput')
        if(this.estimate.outputSamples>0){
          Text(`输入与输出合计约 ${this.totalTokens(this.estimate.input,this.estimate.output)} Token`)
            .fontSize(14).fontColor(AppTheme.ink).width('100%').id('canonEstimateTotal')
        }
        Text(`全书输出预算上限 ${canonTokenText(this.estimate.fullOutputBudget)} Token，不代表实际消耗。`)
          .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonEstimateCeiling')
        Text(`本轮最多 ${this.estimate.runCallsHigh} 次请求，输出预算合计最多 ${canonTokenText(this.estimate.runOutputBudget)} Token${this.estimate.reusable>0?'；可复用 '+this.estimate.reusable+' 段':''}。`)
          .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
      }
      Text(`扫描至 ${this.summary.scannedEnd} · 连续完整至 ${this.summary.coveredEnd}`)
        .fontSize(13).fontColor(AppTheme.muted).width('100%')
      Text('预估在本地完成，不消耗模型额度；实际用量以服务商记录为准。')
        .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
      Text(this.repairAutomatic?`上方预估仅含正常整理。入库失败时先本地恢复，再用 ${this.repairModelName()} 额外补正，每段最多 ${this.repairAttempts} 次；修好即停。恢复每次输出预算 ${this.repairTokens} Token${Number(this.repairRequests)>0?'，本轮最多 '+this.repairRequests+' 次恢复请求':'，总次数按失败段数计算'}。`:'入库失败时保留回复并继续下一段。自动补正已关闭。')
        .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder
  private repairView(){
    if(this.showRuleEditor){
      this.formatRuleView()
    }else if(this.showRepairDetail&&this.selectedResponse!==undefined){
      this.savedResponseView()
    }else{
      Row(){
        Text(this.summary.pending>0?`${this.summary.pending} 段待补`:'暂无待补')
          .fontSize(26).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1).id('canonPendingCount')
        Text('恢复设置 ›').fontSize(14).fontColor(AppTheme.accent).id('canonAiRepairSettings').onClick(()=>{if(!this.busy){this.openSection(5)}})
      }.width('100%').padding({bottom:8})
      if(this.summary.pending>0){
        Column({space:8}){
          Row(){
            Text('本地恢复').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
            Text('免费').fontSize(12).fontColor(AppTheme.muted)
          }.width('100%')
          Text('转换格式、重新入库，不调用 AI。').fontSize(13).fontColor(AppTheme.muted).width('100%')
          Button('恢复全部 · 不调用 AI',{type:ButtonType.Normal}).borderRadius(0).id('canonRepairAll')
            .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44).padding({left:0,right:0})
            .enabled(this.loaded&&!this.busy).onClick(()=>{this.repairAll()})
        }.width('100%').alignItems(HorizontalAlign.Start).padding({bottom:12}).border({width:{bottom:1},color:AppTheme.line})
        Column({space:8}){
          Row(){
            Text('AI 补正').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
            Text('消耗额度').fontSize(12).fontColor(AppTheme.muted)
          }.width('100%')
          this.aiRecoveryActions(0)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({top:4,bottom:20}).border({width:{bottom:1},color:AppTheme.line})
        Text('待补片段').fontSize(18).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:8})
        Text('点开可查看原因或逐项编辑。').fontSize(13).fontColor(AppTheme.muted).width('100%')
        ForEach(this.pendingItems,(item:CanonPending)=>{
          Row({space:12}){
            Column({space:5}){
              Text(`原文 ${item.start}～${item.end}`).fontSize(15).fontColor(AppTheme.ink).width('100%')
              Text(this.repairIssues.find((issue:CanonRepairIssue)=>issue.attemptId===item.attemptId)?.reason??item.reason)
                .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).width('100%')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Text('处理 ›').fontSize(14).fontColor(AppTheme.accent)
          }.width('100%').padding({top:12,bottom:14}).border({width:{bottom:1},color:AppTheme.line})
            .id(`canonPending-${item.attemptId}`).onClick(()=>{this.selectPending(item)})
        },(item:CanonPending)=>String(item.attemptId))
        if(this.pendingItems.length<this.summary.pending){
          Text('查看更多待补片段').fontColor(AppTheme.accent).id('canonPendingMore').onClick(()=>{this.loadPendingMore()})
        }
      }
      Text('管理本背景的格式规则 ›').fontSize(14).fontColor(AppTheme.accent).padding({top:12,bottom:8})
        .id('canonRuleToggle').onClick(()=>{this.showRuleEditor=true;this.scroller.scrollTo({xOffset:0,yOffset:0})})
      if(this.selectedResponse!==undefined){
        Text('查看最近保存的回复 ›').fontSize(14).fontColor(AppTheme.accent).id('canonLastResponse')
          .onClick(()=>{this.showRepairDetail=true;this.scroller.scrollTo({xOffset:0,yOffset:0})})
      }
    }
  }
  @Builder
  private aiRecoveryActions(attemptId:number){
    Text(`${this.repairModelName()} · ${this.repairTokens} Token · ${this.repairTimeout==='0'?'不限等待时间':this.repairTimeout+' 秒'}`)
      .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').id('canonAiRepairConfig')
    Text(`每段最多补正 ${this.repairAttempts} 次，成功即停${Number(this.repairRequests)>0?'；本轮合计最多 '+this.repairRequests+' 次':''}。`)
      .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
    Button(attemptId>0?'AI 补正本段 · 消耗额度':'AI 恢复待补 · 消耗额度',{type:ButtonType.Normal}).borderRadius(0)
      .id(attemptId>0?'canonAiRepairOne':'canonAiRepairAll').fontColor(Color.White).backgroundColor(AppTheme.accentFill).height(48).width('100%')
      .enabled(this.loaded&&!this.busy).onClick(()=>{this.repairWithAi(attemptId)})
  }
  @Builder
  private savedResponseView(){
    Column({space:10}){
      Text(`本段回复已保存 · 原文 ${this.selectedResponse?.input.start}～${this.selectedResponse?.input.end}`)
        .fontSize(17).fontColor(AppTheme.ink).width('100%').id('canonSavedNotice')
      if((this.selectedResponse?.savedFacts??0)>0||(this.selectedResponse?.savedEvents??0)>0){
        Text(`已入库 ${this.selectedResponse?.savedFacts} 项资料、${this.selectedResponse?.savedEvents} 个事件；有效资料可正常使用。${(this.selectedResponse?.remainingIssues??0)>0?'本段仍有待核对内容，尚未计入完整覆盖。':''}`)
          .fontSize(14).lineHeight(22).fontColor(AppTheme.muted).width('100%').id('canonAcceptedRecords')
      }
      Text(this.selectedResponse?.ready?'此段可以尝试本地入库。':this.selectedResponse?.issue||'请核对本段返回')
        .fontSize(14).lineHeight(22).fontColor(AppTheme.ink).width('100%').maxLines(3).textOverflow({overflow:TextOverflow.Ellipsis}).id('canonIssueSummary')
      if(this.selectedResponse?.completionReview){
        Button('确认本段整理完成',{type:ButtonType.Normal}).borderRadius(0).id('canonConfirmCompletion')
          .fontColor(Color.White).backgroundColor(AppTheme.accentFill).height(48).enabled(!this.busy)
          .onClick(()=>{this.confirmCompletion()})
        Text('按现有资料确认本段，解除待补后可继续下一段；原回复保留，不调用 AI。需要补充时仍可使用下方逐项编辑。')
          .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
      }
      if(!this.selectedResponse?.completionReview){
        Button('重试本地入库 · 不调用 AI',{type:ButtonType.Normal}).borderRadius(0).id('canonRetryLocal')
          .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
          .enabled(this.loaded&&!this.busy).onClick(()=>{this.repairAll(this.selectedResponse?.id??0)})
      }
      this.aiRecoveryActions(this.selectedResponse?.id??0)
      Button('逐项编辑本段资料（无需 JSON）',{type:ButtonType.Normal}).borderRadius(0).id('canonManualRecovery')
        .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(48).enabled(!this.busy)
        .onClick(()=>router.pushUrl({url:'pages/CanonRecoveryPage',params:{storyId:this.story,sourceId:this.source,attemptId:this.selectedResponse?.id??0}}))
      Text('恢复设置 ›').fontSize(14).fontColor(AppTheme.accent).id('canonAiRepairSettings').onClick(()=>{if(!this.busy){this.openSection(5)}})
      Text(this.repairDetails?'收起详细诊断与原回复 ∧':'详细诊断与原回复 ∨').fontSize(14).fontColor(AppTheme.accent).width('100%')
        .padding({top:16,bottom:10}).border({width:{top:1},color:AppTheme.line}).id('canonRepairDetailsToggle').onClick(()=>{this.repairDetails=!this.repairDetails})
      if(this.repairDetails){
      Text(this.selectedResponse===undefined?'':canonRecoveryHelp(this.selectedResponse))
        .fontSize(14).lineHeight(23).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.LocalDevice).id('canonSavedIssue')
      ForEach(this.selectedResponse?.adjustments??[],(note:string)=>{
        Text(note).fontSize(12).fontColor(AppTheme.muted).width('100%')
      },(note:string)=>note)
      if(this.selectedResponse?.issueField&&!this.selectedResponse?.completionReview){
        Text(`问题位置：${this.issueLocation()} · ${this.selectedResponse?.issueField}`).fontSize(14).fontColor(AppTheme.ink).width('100%').id('canonIssueLocation')
        if(this.canUseIssueRule()){
          Button('把此分类写法加入自动规则',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
            .enabled(!this.busy).id('canonRuleFromIssue').onClick(()=>{this.ruleFromIssue()})
        }
        if(this.selectedResponse?.fieldEditable){
          Text(this.editingField?'收起字段修改 ∧':'只修改此字段 ∨').fontSize(14).fontColor(AppTheme.accent).id('canonFieldToggle').onClick(()=>{this.openFieldEditor()})
          if(this.editingField){
            Text('文字直接填写；出处编号用 [2,3]，引用列表用 ["e1"]。缺少出处时请核对下方原文编号。').fontSize(13).fontColor(AppTheme.muted).width('100%')
            TextArea({text:this.fieldDraft}).height(130).maxLength(2147483647).borderRadius(0).border({width:1,color:AppTheme.inputLine})
              .backgroundColor(AppTheme.surface).enabled(!this.busy).id('canonFieldDraft').onChange((value:string)=>{this.fieldDraft=value})
            Button('保存此项并继续检查',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
              .enabled(!this.busy).id('canonApplyField').onClick(()=>{this.applyFieldReview()})
            Text(this.showFieldSource?'收起对照原文 ∧':'对照本段原文 ∨').fontSize(14).fontColor(AppTheme.accent).id('canonFieldSourceToggle')
              .onClick(()=>{this.showFieldSource=!this.showFieldSource})
            if(this.showFieldSource){
              ForEach(this.selectedResponse?.input.spans??[],(span:CanonSpan)=>{
                Text(`[${span.id}] ${span.text}`).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.LocalDevice)
              },(span:CanonSpan)=>String(span.id))
            }
          }
        }
      }
      if(this.selectedResponse?.subjectReview!==undefined){
        Text(`第 ${(this.selectedResponse?.subjectReview?.index??0)+1} 项需要核对主体：${this.selectedResponse?.subjectReview?.predicate}`)
          .fontSize(15).fontColor(AppTheme.ink).width('100%').id('canonSubjectReview')
        Text(this.selectedResponse?.subjectReview?.value??'').fontSize(14).fontColor(AppTheme.ink).width('100%')
        Text(`对应原文：${this.selectedResponse?.subjectReview?.excerpt||'此项未提供精确出处，请结合原文核对。'}`)
          .fontSize(13).fontColor(AppTheme.muted).width('100%')
        Select((this.selectedResponse?.subjectReview?.choices??[]).map((choice):SelectOption=>({value:choice.label}))).selected(this.reviewChoice)
          .value(this.selectedResponse?.subjectReview?.choices[this.reviewChoice]?.label??'请选择对应人物或对象')
          .width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink)
          .border({width:1,color:AppTheme.inputLine})
          .enabled(!this.busy).id('canonSubjectChoice').onSelect((index:number)=>{this.reviewChoice=index})
        Button('按所选主体修正并本地入库',{type:ButtonType.Normal}).borderRadius(0).id('canonSubjectApply')
          .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
          .enabled(!this.busy&&this.reviewChoice>=0&&this.reviewChoice<(this.selectedResponse?.subjectReview?.choices.length??0))
          .onClick(()=>{this.applySubjectReview()})
        Text('只修正所选主体，保留原回复和修改记录，不调用 AI。').fontSize(12).fontColor(AppTheme.muted).width('100%')
      }
      Text(this.showSaved?'收起原回复 ∧':'查看已保存的原回复 ∨').fontSize(14).fontColor(AppTheme.accent)
        .id('canonSavedToggle').onClick(()=>{this.toggleSavedResponse()})
      if(this.showSaved){Text(this.savedRaw||'（回复为空）').fontSize(13).fontColor(AppTheme.ink).width('100%')
        .copyOption(CopyOptions.LocalDevice).id('canonSavedRaw')}
      if(this.selectedResponse?.modelRaw&&this.selectedResponse.modelRaw!==this.selectedResponse.raw){
        ForEach(this.selectedResponse.repairNotes,(note:string)=>{Text(note).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')},(note:string)=>note)
        Text(this.showModelRaw?'收起 AI 本次补正返回 ∧':'查看 AI 本次补正原始返回 ∨').fontSize(14).fontColor(AppTheme.accent)
          .id('canonModelRawToggle').onClick(()=>this.showModelRaw=!this.showModelRaw)
        if(this.showModelRaw){Text(this.selectedResponse.modelRaw).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).width('100%')
          .copyOption(CopyOptions.LocalDevice).id('canonModelRaw')}
      }
      Text(this.editingResponse?'收起修改 ∧':'查看原文并修改本段回复 ∨').fontSize(14).fontColor(AppTheme.accent).id('canonEditResponse')
        .onClick(()=>{if(!this.editingResponse){this.responseDraft=this.selectedResponse?.raw??''};this.editingResponse=!this.editingResponse})
      if(this.editingResponse){
        Text('本段原文').fontSize(15).fontColor(AppTheme.ink).width('100%')
        Text(this.selectedResponse?.input.text??'').fontSize(13).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.LocalDevice).id('canonEditSource')
        Text('可逐项修改并保存；若还有问题，下次检查会指出下一项。不调用 AI。').fontSize(13).fontColor(AppTheme.muted).width('100%')
        TextArea({text:this.responseDraft}).height(280).maxLength(2147483647).borderRadius(0).backgroundColor(AppTheme.surface)
          .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).id('canonResponseDraft').onChange((value:string)=>{this.responseDraft=value})
        Button('保存修改并本地入库',{type:ButtonType.Normal}).borderRadius(0).id('canonApplyResponse')
          .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).height(44)
          .enabled(!this.busy).onClick(()=>{this.applyResponseReview()})
      }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({bottom:16}).border({width:{bottom:1},color:AppTheme.line})
  }
  @Builder
  private formatRuleView(){
    Column({space:10}){
      Text('规则只作用于当前背景，用于字段名和分类写法的对应。属性正文请在本段回复中直接修改。').fontSize(13).fontColor(AppTheme.muted).width('100%')
      Text('处理方式').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select([{value:'字段名对应'},{value:'分类写法对应'}]).selected(this.ruleKind).enabled(!this.busy).id('canonRuleKind')
        .value(this.ruleKind===0?'字段名对应':'分类写法对应')
        .width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine})
        .onSelect((index:number)=>{this.ruleKind=index;this.ruleField=0;this.ruleTarget=0})
      Text('处理位置').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select([{value:'整体结果'},{value:'对象'},{value:'事件'},{value:'属性与关系'}]).selected(this.ruleSection).enabled(!this.busy).id('canonRuleSection')
        .value(['整体结果','对象','事件','属性与关系'][this.ruleSection]??'请选择处理位置')
        .width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine})
        .onSelect((index:number)=>{this.ruleSection=index;this.ruleField=0;this.ruleTarget=0})
      if(this.ruleKind===1){
        Text('分类字段').fontSize(14).fontColor(AppTheme.ink).width('100%')
        Select(canonRuleEnumFields(this.ruleScope()).map((name:string):SelectOption=>({value:name}))).selected(this.ruleField).enabled(!this.busy).id('canonRuleField')
          .value(canonRuleEnumFields(this.ruleScope())[this.ruleField]??'暂无分类字段')
          .width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine})
          .onSelect((index:number)=>{this.ruleField=index;this.ruleTarget=0})
      }
      Text('模型返回的原写法').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.ruleFrom,placeholder:this.ruleKind===0?'例如：属性内容':'例如：直接描写'}).height(44).maxLength(2147483647)
        .borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).enabled(!this.busy).id('canonRuleFrom')
        .onChange((value:string)=>{this.ruleFrom=value})
      Text('对应为程序支持的写法').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select(this.ruleTargets().map((name:string):SelectOption=>({value:name}))).selected(this.ruleTarget).enabled(!this.busy).id('canonRuleTarget')
        .value(this.ruleTargets()[this.ruleTarget]??'暂无可选写法')
        .width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine})
        .onSelect((index:number)=>{this.ruleTarget=index})
      Text('例如：属性内容 → value；性格描述本身不会被改变。').fontSize(12).fontColor(AppTheme.muted).width('100%')
      Button('保存规则并检查待补',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy&&!!this.ruleFrom.trim()&&this.ruleTargets().length>0)
        .fontColor(Color.White).backgroundColor(AppTheme.accentFill).height(48).width('100%')
        .id('canonSaveRule').onClick(()=>{this.saveFormatRule()})
      ForEach(this.formatRules,(rule:CanonFormatRule)=>{
        Row({space:8}){
          Text(`${this.ruleSectionName(rule.section)}${rule.field?' · '+rule.field:''}：${rule.fromValue} → ${rule.toValue}`).fontSize(13).fontColor(AppTheme.ink).layoutWeight(1)
          Button('删除',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.danger).backgroundColor(Color.Transparent).height(44)
            .enabled(!this.busy).id(`canonDeleteRule-${rule.id}`).onClick(()=>{this.deleteFormatRule(rule.id)})
        }.width('100%')
      },(rule:CanonFormatRule)=>String(rule.id))
    }.width('100%').alignItems(HorizontalAlign.Start).padding({bottom:16})
  }
  @Builder
  private settingsView(){
    Column({space:10}){
      Text('整理模型').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select(this.connections.map((profile:AiConnectionProfile):SelectOption=>({value:`${profile.name} · ${profile.model}`})))
        .selected(this.connectionIndex).value(this.connectionIndex>=0?`${this.connections[this.connectionIndex].name} · ${this.model}`:'选择已保存的连接')
        .id('canonConnection').width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink)
        .border({width:1,color:AppTheme.inputLine}).enabled(this.loaded&&!this.busy).onSelect((index:number)=>{this.selectConnection(index)})
      Text('整理范围').fontSize(14).fontColor(AppTheme.ink).width('100%')
      Select([{value:'指定片段数'},{value:'持续整理剩余原作'}]).selected(this.mode).id('canonMode')
        .value(this.mode===0?'指定片段数':'持续整理剩余原作')
        .width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine})
        .enabled(this.loaded&&!this.busy).onSelect((index:number)=>{if(this.mode!==index){this.mode=index;this.invalidateEstimate()}})
      Text('每次输出预算（Token）').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.tokens}).type(InputType.Number).height(44).id('canonTokens').onChange((v:string)=>{if(this.tokens!==v){this.tokens=v;this.invalidateEstimate()}})
        .enabled(this.loaded&&!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      Text('每段原文字符数').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.characters}).type(InputType.Number).height(44).id('canonCharacters').onChange((v:string)=>{if(this.characters!==v){this.characters=v;this.invalidateEstimate()}})
        .enabled(this.loaded&&!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      if(this.mode===0){
        Text('本轮整理片段数').fontSize(14).fontColor(AppTheme.ink).width('100%')
        TextInput({text:this.batches}).type(InputType.Number).height(44).id('canonBatches').onChange((v:string)=>{if(this.batches!==v){this.batches=v;this.invalidateEstimate()}})
          .enabled(this.loaded&&!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      }
      Text('本轮最多新增请求数').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.maxRequests}).type(InputType.Number).height(44).id('canonRequests').onChange((v:string)=>{if(this.maxRequests!==v){this.maxRequests=v;this.invalidateEstimate()}})
        .enabled(this.loaded&&!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      Text('每段等待秒数（0为不限时）').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.timeout}).type(InputType.Number).height(44).id('canonTimeout').onChange((v:string)=>{if(this.timeout!==v){this.timeout=v;this.invalidateEstimate()}})
        .enabled(this.loaded&&!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder
  private recoverySettingsView(){
    Column({space:12}){
      Text('入库失败时自动补正').fontSize(20).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
      Row(){
        Text('自动调用 AI 补正').fontSize(15).fontColor(AppTheme.ink).layoutWeight(1)
        Toggle({type:ToggleType.Switch,isOn:this.repairAutomatic}).id('canonRecoveryAutomatic').enabled(!this.busy)
          .onChange((value:boolean)=>{this.repairAutomatic=value})
      }.width('100%')
      Text('先本地修复，再补正失败项；成功就停止。每次返回均保存，达到上限后继续下一段。')
        .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
      Text('补正使用的模型').fontSize(14).fontColor(AppTheme.ink).width('100%').padding({top:12})
      Select(this.connections.map((profile:AiConnectionProfile):SelectOption=>({value:`${profile.name} · ${profile.model}`})))
        .selected(this.repairConnectionIndex).value(this.repairConnectionIndex>=0?`${this.connections[this.repairConnectionIndex].name} · ${this.repairModelName()}`:'选择已保存的连接')
        .id('canonRecoveryConnection').width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink)
        .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onSelect((index:number)=>{
          this.repairConnectionIndex=index;this.repairConnectionId=this.connections[index]?.id??''
        })
      Text('每段最多补正几次').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.repairAttempts}).type(InputType.Number).height(44).id('canonRecoveryAttempts').onChange((v:string)=>{this.repairAttempts=v})
        .enabled(!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      Text('每次输出预算（Token）').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.repairTokens}).type(InputType.Number).height(44).id('canonRecoveryTokens').onChange((v:string)=>{this.repairTokens=v})
        .enabled(!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      Text('等待秒数（0 为不限时）').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.repairTimeout}).type(InputType.Number).height(44).id('canonRecoveryTimeout').onChange((v:string)=>{this.repairTimeout=v})
        .enabled(!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      Text('本轮恢复总请求上限（0 为只限每段次数）').fontSize(14).fontColor(AppTheme.ink).width('100%')
      TextInput({text:this.repairRequests}).type(InputType.Number).height(44).id('canonRecoveryRequests').onChange((v:string)=>{this.repairRequests=v})
        .enabled(!this.busy).borderRadius(0).border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
      Text('恢复参数单独保存，不改变正常整理或聊天模型。补正请求会消耗所选模型的额度。')
        .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').padding({top:8})
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder
  private archiveView(){
    if(this.selected===undefined){
      Text('同一背景共用原作档案；各会话的游玩变化单独保存。').fontSize(13).fontColor(AppTheme.muted).width('100%')
      Row({space:10}){
        Select([{value:'人物'},{value:'事件'},{value:'地点'},{value:'组织'},{value:'物品'},{value:'能力'},{value:'世界规则'}])
          .selected(this.category).value(['人物','事件','地点','组织','物品','能力','世界规则'][this.category]??'人物')
          .layoutWeight(1).height(44).borderRadius(0).backgroundColor(AppTheme.surface).fontColor(AppTheme.ink).border({width:1,color:AppTheme.inputLine})
          .id('canonCategory').onSelect((v:number)=>{this.category=v;this.allRecords=false;this.loadArchive()})
        Text(this.allRecords?'返回分类':'全部属性').fontSize(14).fontColor(AppTheme.accent).id('canonAllRecords')
          .onClick(()=>{this.allRecords=!this.allRecords;this.loadArchive()})
      }.width('100%')
      Row({space:10}){
        TextInput({text:this.query,placeholder:this.allRecords?'人物、属性、关系或关键词':'查找名称或别名'}).height(44).id('canonQuery').layoutWeight(1).borderRadius(0)
          .border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface).onChange((v:string)=>{this.query=v})
        Text('查找').fontSize(16).fontColor(AppTheme.accent).padding(8).id('canonSearch').onClick(()=>{this.loadArchive()})
      }.width('100%')
      if(this.allRecords){this.recordList()}else{
        if(!this.archiveBusy&&this.entries.length===0){Text('还没有符合条件的档案。整理原作后，人物与事件会出现在这里。').fontSize(14).fontColor(AppTheme.muted).width('100%')}
        ForEach(this.entries,(e:CanonArchiveEntry)=>{
          Row({space:12}){
            Column({space:5}){
              Text(e.name).fontSize(18).fontColor(AppTheme.ink).width('100%')
              Text(e.detail||`${e.facts} 条属性与经历`).fontSize(13).fontColor(AppTheme.muted).width('100%')
            }.layoutWeight(1)
            Text('查看 ›').fontSize(14).fontColor(AppTheme.accent)
          }.width('100%').padding({top:12,bottom:16}).border({width:{bottom:1},color:AppTheme.line})
            .id(`canonEntry-${e.type}-${e.id}`).onClick(()=>{this.openEntry(e)})
        },(e:CanonArchiveEntry)=>`${e.type}-${e.id}`)
        if(this.moreEntries){Text('加载更多档案').fontSize(15).fontColor(AppTheme.accent).id('canonMoreEntries').onClick(()=>{this.loadArchive(true)})}
      }
    }else{
      Text(this.selected.name).fontSize(26).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').id('canonEntryTitle')
      Text(this.selected.type==='event'?'本事件中的记录；不会把其他事件的状态当成当前事实。':'各时间版本分别保留；每条属性标出适用事件和依据。')
        .fontSize(13).fontColor(AppTheme.muted).width('100%')
      this.recordList()
    }
    if(this.archiveBusy){Text('正在读取档案…').fontSize(13).fontColor(AppTheme.muted).width('100%')}
    if(this.status){Text(this.status).fontSize(13).fontColor(AppTheme.muted).width('100%')}
  }
  @Builder
  private recordList(){
    if(!this.archiveBusy&&this.records.length===0){Text('暂无符合条件的属性记录。').fontSize(14).fontColor(AppTheme.muted).width('100%')}
    ForEach(this.records,(r:CanonRecord)=>{
      Column({space:7}){
        Text(`${r.subject} · ${r.predicate}`).fontSize(17).fontColor(AppTheme.ink).width('100%')
        if(r.evidenceScope!=='direct'){
          Text(r.evidenceScope==='event_context'?'具体出处待核对：目前仅关联到事件原文范围。':r.evidenceScope==='previous_context'?'具体出处待核对：关联的是本次提供给模型的前段原文范围。':'具体出处待核对：目前仅保留本段原文范围。')
            .fontSize(13).fontColor(AppTheme.muted).width('100%').id(`canonCitation-${r.id}-${r.start}`)
        }
        Text([r.value,r.object&&r.object!==r.value?'关联对象：'+r.object:''].filter((v:string)=>v.length>0).join(' · '))
          .fontSize(15).fontColor(AppTheme.ink).width('100%').id(`canonValue-${r.id}-${r.start}`)
        Text(`${r.timeline||'时间线待定'} · ${r.event||'时点待定'}${r.untilId>0?(r.untilId===r.eventId?' · 仅在事件过程中成立，结束后不沿用':' · 有失效时点'):''}`)
          .fontSize(13).fontColor(AppTheme.accent).width('100%')
        Text(`${r.basis==='inferred'?'分析推断':r.basis==='belief'?'人物观点':'明确记录'}${r.knower?' · 知情者：'+r.knower:(r.kind==='knowledge'||r.basis==='belief')?' · 知情者待确认':''}`)
          .fontSize(12).fontColor(AppTheme.muted).width('100%').id(`canonBasis-${r.id}-${r.start}`)
        if(r.timeUncertain){Text('适用时点未定位，暂不作为某个事件下已确定的状态。')
          .fontSize(12).fontColor(AppTheme.muted).width('100%').id(`canonTime-${r.id}-${r.start}`)}
        Text(this.evidenceKey===`${r.id}-${r.start}-${r.end}`?'收起原文 ∧':r.evidenceScope==='direct'?'查看原文出处 ∨':'查看待核对的原文范围 ∨').fontSize(13).fontColor(AppTheme.accent)
          .id(`canonEvidence-${r.id}-${r.start}`).onClick(()=>{this.evidenceKey=this.evidenceKey===`${r.id}-${r.start}-${r.end}`?'':`${r.id}-${r.start}-${r.end}`})
        if(this.evidenceKey===`${r.id}-${r.start}-${r.end}`){
          Text(`原文 ${r.start}～${r.end}：${r.quote}`).fontSize(13).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.LocalDevice)
            .id(`canonQuote-${r.id}-${r.start}`)
        }
      }.width('100%').padding({top:8,bottom:16}).border({width:{bottom:1},color:AppTheme.line})
    },(r:CanonRecord)=>`${r.id}:${r.start}:${r.end}:${this.dataRevision}`)
    if(this.moreRecords){Text('加载更多记录').fontSize(15).fontColor(AppTheme.accent).id('canonMoreRecords').onClick(()=>{this.loadRecords(true)})}
  }
  private pageTitle():string{
    if(this.tab===2){return this.showRuleEditor?'格式规则':this.showRepairDetail?'修复已保存回复':'待补处理'}
    return this.tab===0?'整理任务':this.tab===1?'查阅档案':this.tab===3?'整理参数':this.tab===4?'用量预估':this.tab===5?'待补恢复设置':'原作档案'
  }
  private openSection(section:number):void{
    if(this.tab!==section){this.sectionHistory.push(this.tab)}
    this.tab=section;this.status='';this.scroller.scrollTo({xOffset:0,yOffset:0})
    if(section===2){this.showRuleEditor=false;this.showRepairDetail=false}
    if(section===1){this.selected=undefined;this.loadArchive()}
    if(section===0&&this.loaded){this.resumeView()}
  }
  private back():void{
    this.scroller.scrollTo({xOffset:0,yOffset:0})
    if(this.tab===2&&this.showRuleEditor){this.showRuleEditor=false;this.showRepairDetail=false;return}
    if(this.tab===2&&this.showRepairDetail){this.showRepairDetail=false;return}
    if(this.tab===1&&this.selected!==undefined){this.selected=undefined;this.loadArchive();return}
    if(this.sectionHistory.length>0){this.tab=this.sectionHistory.pop()!;this.status='';return}
    if(this.tab!==-1){this.tab=-1;return}
    router.back()
  }
  private totalTokens(a:CanonTokenRange,b:CanonTokenRange):string{
    const r=new CanonTokenRange();r.low=a.low+b.low;r.high=a.high+b.high;return canonRangeText(r)
  }
  private invalidateEstimate():void{this.estimateRevision++;this.estimate=undefined;this.estimateError='';if(this.estimating){this.estimateAgain=true}}
  private async calculateEstimate():Promise<void>{
    if(this.store===undefined||this.busy){return}
    if(this.estimating){this.estimateAgain=true;return}
    const revision=++this.estimateRevision;this.estimating=true;this.estimateError=''
    try{const value=await this.store.estimate(this.story,this.source,this.options());if(this.visible&&revision===this.estimateRevision){
      this.estimate=value}}
    catch(error){if(this.visible&&revision===this.estimateRevision){this.estimate=undefined;this.estimateError=error instanceof Error?error.message:'暂时无法预估，请重试'}}
    finally{this.estimating=false;if(this.estimateAgain&&this.visible){this.estimateAgain=false;await this.calculateEstimate()}}
  }
  private async toggleSavedResponse():Promise<void>{
    if(this.showSaved){this.showSaved=false;return}
    try{
      const saved=await this.store?.archived(this.story,this.source,true,this.selectedResponse?.id??0)
      if(saved===undefined){this.status='该段原回复归档未找到，其余待补仍可恢复';return}
      this.selectedResponse=saved
      this.savedRaw=saved.raw;this.showSaved=true
    }catch(_){this.status='原回复读取失败，请重试'}
  }
  private async loadArchive(more:boolean=false):Promise<void>{
    if(this.store===undefined||this.archiveBusy){return};this.archiveBusy=true
    try{
      if(this.allRecords){await this.loadRecords(more)}else{
        const types=['character','event','location','organization','item','ability','world']
        const values=await this.store.archive(this.story,this.source,types[this.category],this.query,more?this.entries.length:0)
        this.entries=more?[...this.entries,...values]:values;this.moreEntries=values.length===50
      }
    }catch(_){this.status='档案读取失败，请重试'}finally{this.archiveBusy=false}
  }
  private async openEntry(entry:CanonArchiveEntry):Promise<void>{this.selected=entry;this.records=[];this.evidenceKey='';this.scroller.scrollTo({xOffset:0,yOffset:0});await this.loadRecords()}
  private async loadRecords(more:boolean=false):Promise<void>{
    if(this.store===undefined){return}
    try{
      const scope=new CanonRecordScope();scope.offset=more?this.records.length:0
      if(this.selected!==undefined){if(this.selected.type==='event'){scope.eventId=this.selected.id}else{scope.subjectId=this.selected.id}}
      const values=await this.store.records(this.story,this.source,this.selected===undefined?this.query:'',80,0,scope)
      this.records=more?[...this.records,...values]:values;this.moreRecords=values.length===80;this.dataRevision++
    }catch(_){this.status='记录读取失败，请重试'}
  }
  private async load():Promise<void>{
    try{
      const p=router.getParams() as CanonPageParams
      this.story=p.storyId;this.source=p.sourceId;this.title=p.name||'原作整理'
      this.tab=p.archive===true?1:-1
      this.store=new CanonKnowledgeStore(getContext(this));await this.store.init()
      const prefs=await preferences.getPreferences(getContext(this),'CanonOrganizer')
      const prefix=`${this.story}/${this.source}/`
      this.tokens=String(await prefs.get(prefix+'tokens',await prefs.get('tokens','16384')))
      this.characters=String(await prefs.get(prefix+'characters',await prefs.get('characters','10000')))
      this.batches=String(await prefs.get(prefix+'batches',await prefs.get('batches','1')))
      this.timeout=String(await prefs.get(prefix+'timeout',await prefs.get('timeout','0')))
      this.maxRequests=String(await prefs.get(prefix+'requests',this.batches))
      this.mode=Number(await prefs.get(prefix+'mode',0))===1?1:0
      this.connections=(await AiConnectionStore.get(getContext(this)).load()).profiles
      try{const profile=await canonAiConnection(getContext(this));this.model=profile.model;this.connectionIndex=this.connections.findIndex((p)=>p.id===profile.id)}catch(_){this.model=''}
      const recovery=await loadCanonRecoveryOptions(getContext(this),this.story,this.source)
      this.repairTokens=String(recovery.tokens);this.repairTimeout=String(recovery.timeout);this.repairRequests=String(recovery.maxRequests)
      this.repairAttempts=String(recovery.attempts);this.repairAutomatic=recovery.automatic;this.repairConnectionId=recovery.connectionId
      this.repairConnectionIndex=this.connections.findIndex((p)=>p.id===recovery.connectionId)
      await this.refresh();this.loaded=true
      if(this.tab===1){await this.loadArchive()}else{await this.resumeView()}
    }catch(_){this.status='原作资料读取失败，请重新进入'}
  }
  private async refresh():Promise<void>{
    if(this.store===undefined){return}
    try{this.summary=await this.store.status(this.story,this.source);this.job=await this.organizer.lastJob(this.store,this.story,this.source)
      this.pendingItems=await this.store.pending(this.story,this.source)
      this.formatRules=await this.store.formatRules(this.story,this.source)
      if(!this.editingResponse){await this.loadSavedResponse()}}
    catch(_){this.status='记录读取失败，请重试'}
  }
  private async resumeView():Promise<void>{
    if(this.store===undefined){return}
    const active=CanonOrganizer.active(this.store,this.story,this.source)
    if(active!==undefined){this.organizer=active;this.busy=true}
    else{this.busy=false}
    await this.refresh()
    if(!this.busy){await this.calculateEstimate();return}
    if(this.monitor>=0){clearInterval(this.monitor)}
    this.monitor=setInterval(()=>{this.pollJob()},1500)
  }
  private async pollJob():Promise<void>{
    if(!this.visible||this.refreshing){return};this.refreshing=true
    try{await this.refresh();if(this.organizer.aiRepairResult!==undefined){this.status=canonAiRecoveryLabel(this.organizer.aiRepairResult)};if(!this.organizer.isRunning()){
      if(this.monitor>=0){clearInterval(this.monitor);this.monitor=-1};this.busy=false;await this.calculateEstimate()
    }}finally{this.refreshing=false}
  }
  private async loadPendingMore():Promise<void>{
    if(this.store===undefined||this.busy){return}
    this.pendingItems=[...this.pendingItems,...await this.store.pending(this.story,this.source,this.pendingItems.length)]
  }
  private async selectPending(item:CanonPending):Promise<void>{
    if(this.store===undefined||this.busy){return}
    try{
    let saved=await this.store.archived(this.story,this.source,true,item.attemptId)
    if(saved===undefined){
      saved=await this.store.openMissingPending(this.story,this.source,item.attemptId)
      if(saved!==undefined){this.status='原回复归档已丢失，已打开本段原文。可手动填写回复后本地入库，或自行选择重新请求；本次没有调用 AI。'}
    }
    if(saved===undefined){this.status='该段原回复归档未找到，其余待补仍可恢复';return}
    this.selectedResponse=saved;this.showSaved=false;this.showModelRaw=false;this.savedRaw='';this.reviewChoice=-1;this.editingResponse=false;this.editingField=false;this.showFieldSource=false
    this.showRepairDetail=true;this.showRuleEditor=false;this.repairDetails=false;this.scroller.scrollTo({xOffset:0,yOffset:0})
    }catch(error){this.status=error instanceof Error?error.message:'读取本段失败，请重试'}
  }
  private ruleScope():CanonRuleSection{return (['root','entity','event','fact'] as CanonRuleSection[])[this.ruleSection]}
  private ruleSectionName(section:string):string{return section==='entity'?'对象':section==='event'?'事件':section==='fact'?'属性与关系':'整体结果'}
  private issueLocation():string{return `${this.ruleSectionName(this.selectedResponse?.issueSection??'')} ${(this.selectedResponse?.issueIndex??-1)>=0?'第 '+((this.selectedResponse?.issueIndex??0)+1)+' 项':''}`}
  private ruleTargets():string[]{return this.ruleKind===0?canonRuleFields(this.ruleScope()):canonRuleEnumValues(this.ruleScope(),canonRuleEnumFields(this.ruleScope())[this.ruleField]??'')}
  private issueGuide():string{
    const saved=this.selectedResponse;if(saved===undefined){return ''}
    const values=canonRuleEnumValues(saved.issueSection as CanonRuleSection,saved.issueField)
    if(values.length>0){return `支持的分类：${values.join('、')}。只是写法不同，可保存对应规则。`}
    if(saved.issueField==='evidence'){return '此处需要对应本段原文的编号列表；在字段修改中可查看各编号对应的原文。'}
    if(['subject','object','event','until','knower','participants','after'].includes(saved.issueField)){return '此处需要本段对象、事件或已知资料的引用编号；不会把未知编号自动猜成其他人物。'}
    return '核对本项的字段内容；可逐项保存，继续检查下一项。'
  }
  private canUseIssueRule():boolean{
    const saved=this.selectedResponse
    return saved!==undefined&&canonRuleEnumValues(saved.issueSection as CanonRuleSection,saved.issueField).length>0&&saved.issueValue.startsWith('"')
  }
  private ruleFromIssue():void{
    const saved=this.selectedResponse;if(saved===undefined){return}
    this.ruleKind=1;this.ruleSection=['root','entity','event','fact'].indexOf(saved.issueSection)
    this.ruleField=canonRuleEnumFields(this.ruleScope()).indexOf(saved.issueField);this.ruleTarget=0
    this.ruleFrom=JSON.parse(saved.issueValue) as string;this.showRuleEditor=true;this.scroller.scrollTo({xOffset:0,yOffset:0})
  }
  private async saveFormatRule():Promise<void>{
    if(this.busy||this.store===undefined){return};this.busy=true
    try{
      const rule=new CanonFormatRule();rule.kind=this.ruleKind===0?'field':'enum';rule.section=this.ruleScope()
      rule.field=rule.kind==='enum'?canonRuleEnumFields(rule.section)[this.ruleField]:'';rule.fromValue=this.ruleFrom;rule.toValue=this.ruleTargets()[this.ruleTarget]
      await this.store.saveFormatRule(this.story,this.source,rule);this.formatRules=await this.store.formatRules(this.story,this.source)
      this.ruleFrom='';this.busy=false;await this.repairAll()
    }catch(error){this.busy=false;this.status=error instanceof Error?error.message:'保存规则失败，请重试'}
  }
  private async deleteFormatRule(id:number):Promise<void>{
    if(this.busy||this.store===undefined){return};this.busy=true
    try{await this.store.deleteFormatRule(this.story,this.source,id);this.formatRules=await this.store.formatRules(this.story,this.source)
      await this.loadSavedResponse();this.status='规则已删除，已入库的资料保留'}
    catch(error){this.status=error instanceof Error?error.message:'删除规则失败，请重试'}finally{this.busy=false}
  }
  private async loadSavedResponse():Promise<void>{
    if(this.store===undefined){return}
    let saved=this.selectedResponse===undefined?undefined:await this.store.archived(this.story,this.source,true,this.selectedResponse.id)
    if(saved===undefined){saved=await this.store.archived(this.story,this.source)}
    if(saved?.id!==this.selectedResponse?.id){this.showSaved=false;this.savedRaw='';this.reviewChoice=-1;this.editingField=false}
    this.selectedResponse=saved
  }
  private options():CanonJobOptions{
    if(![this.tokens,this.characters,this.batches,this.timeout,this.maxRequests].every((v:string)=>/^\d+$/.test(v))){throw new Error('整理参数请填写整数，等待时间可填0')}
    const value=new CanonJobOptions();value.mode=this.mode===1?'remaining':'batches'
    value.tokens=Number(this.tokens);value.characters=Number(this.characters);value.batches=Number(this.batches)
    value.timeout=Number(this.timeout);value.maxRequests=Number(this.maxRequests);validateCanonJobOptions(value);return value
  }
  private async persistOptions():Promise<void>{
    const prefs=await preferences.getPreferences(getContext(this),'CanonOrganizer');const prefix=`${this.story}/${this.source}/`
    await prefs.put(prefix+'tokens',this.tokens);await prefs.put(prefix+'characters',this.characters)
    await prefs.put(prefix+'batches',this.batches);await prefs.put(prefix+'timeout',this.timeout)
    await prefs.put(prefix+'requests',this.maxRequests);await prefs.put(prefix+'mode',this.mode);await prefs.flush()
  }
  private async save():Promise<void>{
    try{this.options();await this.persistOptions();await this.calculateEstimate();this.status='参数已保存；预估不会启动 AI 请求'}
    catch(error){this.status=error instanceof Error?error.message:'参数保存失败，请重试'}
  }
  private async repairAll(attemptId:number=0):Promise<void>{
    if(this.busy||this.store===undefined){return};this.busy=true;this.repairIssues=[];this.status='本地修复网关正在检查已保存回复，不调用 AI…'
    try{
      const result=await this.organizer.repairPending(this.store,this.story,this.source,attemptId,async(value:CanonStatus)=>{
        if(this.visible){this.summary=value;this.pendingItems=await this.store!.pending(this.story,this.source);this.job=await this.store!.job(this.story,this.source)}
      })
      if(this.visible){this.repairIssues=result.issues;await this.refresh();this.status=`本地检查 ${result.checked} 段，恢复 ${result.recovered} 段，剩余待补 ${result.remaining} 段；${result.issues.length>0?'具体原因已逐段列出，可点击处理；':''}未发起付费请求`}
    }catch(error){if(this.visible){await this.refresh();this.status=canonOrganizerFailure(error as Error,'commit')}}
    finally{this.busy=false;if(this.visible){await this.calculateEstimate()}else{await this.store?.close()}}
  }
  private async repairWithAi(attemptId:number=0):Promise<void>{
    if(this.busy||this.store===undefined){return};this.busy=true;this.repairIssues=[]
    let started=false
    try{
      const options=this.recoveryOptions()
      const base=await requireCanonRecoveryConfig(getContext(this),options)
      await this.auditConfig(base)
      await saveCanonRecoveryOptions(getContext(this),this.story,this.source,options)
      const provider=new CloudCanonProvider(base,options.tokens,options.timeout)
      this.status='先尝试本地恢复，仍有问题的片段再交给 AI…'
      started=true
      const result=await this.organizer.repairPendingWithAi(this.store,this.story,this.source,provider,base.model,options.maxRequests,attemptId,async(value,progress)=>{
        if(this.visible){this.summary=value;this.status=canonAiRecoveryLabel(progress);this.pendingItems=await this.store!.pending(this.story,this.source)}
      },options.attempts)
      if(this.visible){this.repairIssues=result.issues;await this.refresh();this.status=canonAiRecoveryLabel(result)}
    }catch(error){if(this.visible){await this.refresh();this.status=started&&this.organizer.aiRepairResult?.failure?this.organizer.aiRepairResult.failure:canonOrganizerFailure(error as Error,'preparing')}}
    finally{this.busy=false;if(this.visible){await this.calculateEstimate()}else{await this.store?.close()}}
  }
  private repairModelName():string{return this.connections[this.repairConnectionIndex]?.model??'请选择恢复模型'}
  private recoveryOptions():CanonRecoveryOptions{
    if(![this.repairTokens,this.repairTimeout,this.repairAttempts,this.repairRequests].every((v:string)=>/^\d+$/.test(v))){throw new Error('恢复设置请填写整数，等待时间和总请求上限可填0')}
    const options=new CanonRecoveryOptions();options.automatic=this.repairAutomatic;options.connectionId=this.repairConnectionId
    options.tokens=Number(this.repairTokens);options.timeout=Number(this.repairTimeout);options.attempts=Number(this.repairAttempts);options.maxRequests=Number(this.repairRequests)
    validateCanonRecoveryOptions(options);return options
  }
  private async saveRecovery():Promise<void>{
    try{const options=this.recoveryOptions();await saveCanonRecoveryOptions(getContext(this),this.story,this.source,options);this.status='恢复设置已保存，正常整理参数未改变'}
    catch(error){this.status=error instanceof Error?error.message:'恢复设置保存失败，请重试'}
  }
  private async confirmCompletion():Promise<void>{
    if(this.busy||this.store===undefined||this.selectedResponse===undefined){return};this.busy=true
    try{
      const id=await this.store.confirmCompletion(this.story,this.source,this.selectedResponse.id)
      this.busy=false;await this.repairAll(id)
    }catch(error){this.busy=false;this.status=error instanceof Error?error.message:'确认失败，原回复仍保留';await this.refresh()}
  }
  private async applySubjectReview():Promise<void>{
    const review=this.selectedResponse?.subjectReview,choice=review?.choices[this.reviewChoice]
    if(this.busy||this.store===undefined||review===undefined||choice===undefined){return};this.busy=true
    try{
      const id=await this.store.reviewSubject(this.story,this.source,this.selectedResponse!.id,review.index,choice.ref)
      this.busy=false;await this.repairAll(id)
    }catch(error){this.busy=false;this.status=canonOrganizerFailure(error as Error,'commit');await this.refresh();await this.calculateEstimate()}
  }
  private async applyResponseReview():Promise<void>{
    if(this.busy||this.store===undefined||this.selectedResponse===undefined){return};this.busy=true
    try{
      const id=await this.store.reviewResponse(this.story,this.source,this.selectedResponse.id,this.responseDraft)
      this.editingResponse=false;this.selectedResponse=await this.store.archived(this.story,this.source,true,id)
      this.busy=false;await this.repairAll(id)
    }catch(error){this.busy=false;this.status=canonOrganizerFailure(error as Error,'commit')}
  }
  private openFieldEditor():void{
    if(!this.editingField){
      const raw=this.selectedResponse?.issueValue??''
      try{const value=JSON.parse(raw) as Object;this.fieldDraft=typeof value==='string'?value:raw}catch(_){this.fieldDraft=''}
    }
    this.editingField=!this.editingField
  }
  private async applyFieldReview():Promise<void>{
    if(this.busy||this.store===undefined||this.selectedResponse===undefined){return};this.busy=true
    try{
      const id=await this.store.reviewField(this.story,this.source,this.selectedResponse.id,this.fieldDraft)
      this.editingField=false;this.busy=false;await this.repairAll(id)
    }catch(error){this.busy=false;this.status=error instanceof Error?error.message:'保存本项失败，输入仍保留'}
  }
  private async run(mode:'plan'|'local'|'replace'|'resume'='plan'):Promise<void>{
    if(this.busy||this.store===undefined){return}
    if(mode==='local'){await this.repairAll(this.selectedResponse?.id??0);return}
    if(mode!=='replace'&&this.estimate===undefined){await this.calculateEstimate();this.status='用量已重新预估，请查看后开始整理';return}
    this.busy=true
    const previousJobId=this.job?.id??''
    try{
      const options=mode==='replace'?canonReplacementOptions(this.tokens,this.timeout,(this.selectedResponse?.input.end??0)-(this.selectedResponse?.input.start??0)):
        mode==='resume'&&this.job!==undefined?JSON.parse(JSON.stringify(this.job.options)) as CanonJobOptions:this.options()
      const replacement=mode==='replace'?this.selectedResponse?.id??0:0
      if(mode==='replace'&&replacement<1){this.status='归档状态已变化，请重新打开对应待补片段';return}
      if(mode!=='replace'&&this.estimate!==undefined){
        const latest=await this.store.status(this.story,this.source)
        if(latest.scannedEnd!==this.estimate.coveredEnd||latest.sourceLength-latest.scannedEnd!==this.estimate.remaining){
          this.invalidateEstimate();this.summary=latest;this.status='原作进度已变化，已刷新预估；请查看后重新开始';return
        }
      }
      const base=await requireCanonConnectionConfig(getContext(this));this.model=base.model
      await this.auditConfig(base)
      const provider:CanonProvider=new CloudCanonProvider(base,options.tokens,options.timeout);if(mode==='plan'){await this.persistOptions()}
      const repairOptions=mode==='resume'&&this.job?.recoveryOptions!==undefined?this.job.recoveryOptions:this.recoveryOptions()
      let recovery:CanonAutomaticRecovery|undefined=undefined
      if(repairOptions.automatic){
        const repairBase=await requireCanonRecoveryConfig(getContext(this),repairOptions)
        await this.auditConfig(repairBase)
        recovery={options:repairOptions,provider:new CloudCanonProvider(repairBase,repairOptions.tokens,repairOptions.timeout),model:repairBase.model}
      }
      if(mode==='plan'){await saveCanonRecoveryOptions(getContext(this),this.story,this.source,repairOptions)}
      this.status='正在整理原作…'
      this.summary=await this.organizer.run(this.store,this.story,this.source,provider,this.model,options.batches,options.characters,async(value:CanonStatus)=>{
        if(this.visible){this.summary=value;this.job=await this.store?.job(this.story,this.source);this.pendingItems=await this.store!.pending(this.story,this.source)
          this.status=this.organizer.aiRepairResult!==undefined?canonAiRecoveryLabel(this.organizer.aiRepairResult):`已保存 ${value.batches} 段，待补 ${value.pending} 段，继续处理…`}
      },options,replacement,0,mode==='resume',recovery)
      if(this.visible){await this.refresh();this.status=canonJobLabel(this.job)+'；出处和记录可在下方查看'}
    }catch(error){
      if(this.visible){
        await this.refresh()
        this.status=this.job?.id!==previousJobId&&this.job?.failure?canonJobLabel(this.job):canonOrganizerFailure(error as Error,'preparing')
      }
    }finally{this.busy=false;if(!this.visible){await this.store?.close()}else{await this.calculateEstimate()}}
  }
  private async selectConnection(index:number):Promise<void>{
    if(this.busy||index<0||index>=this.connections.length){return}
    try{
      const profile=this.connections[index],prefs=await preferences.getPreferences(getContext(this),'CanonOrganizer')
      await prefs.put('connectionId',profile.id);await prefs.flush()
      this.connectionIndex=index;this.model=profile.model;this.invalidateEstimate()
    }catch(_){this.status='整理模型选择未能保存，请重试'}
  }
}
