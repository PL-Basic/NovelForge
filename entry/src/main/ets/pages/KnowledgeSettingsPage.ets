import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { ConversationStore } from '../service/ConversationStore'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiConnectionProfile } from '../service/AiConnectionProfiles'
import { KnowledgeLoopSettings } from '../model/KnowledgeLoopSettings'
interface KnowledgeSettingsParams {conversationId?:string}
@Entry
@Component
struct KnowledgeSettingsPage {
  @State knowledgeOn:boolean=false
  @State profiles:AiConnectionProfile[]=[]
  @State profileId:string=''
  @State requests:string='3'
  @State queries:string='8'
  @State output:string='1024'
  @State input:string='24000'
  @State page:string='8'
  @State transfer:string='6000'
  @State status:string=''
  @State busy:boolean=true
  private conversationId:string=''
  private store:ConversationStore|undefined
  private work:Promise<void>=Promise.resolve()
  aboutToAppear():void{this.conversationId=(router.getParams() as KnowledgeSettingsParams)?.conversationId??'';this.work=this.load()}
  aboutToDisappear():void{this.work.finally(async()=>await this.store?.close()).catch(()=>{})}
  private options():SelectOption[]{return [{value:'跟随本会话正文连接'},...this.profiles.map((p):SelectOption=>{return {value:`${p.name} · ${p.model}`}})]}
  private selected():number{return this.profileId?this.profiles.findIndex((p)=>p.id===this.profileId)+1:0}
  build(){
    Column(){
      PageHeader({title:'按需查资料',back:true,onBack:()=>{if(!this.busy){router.back()}},action:'保存',actionId:'knowledgeSave',disabled:this.busy,onAction:()=>{this.work=this.save()}})
      if(this.status){Text(this.status).id('knowledgeStatus').fontSize(13).fontColor(AppTheme.muted).width('100%').padding(20)}
      Scroll(){
        Column({space:16}){
          Row(){Text('开启按需查询').fontSize(16).fontColor(AppTheme.ink).layoutWeight(1)
            Toggle({type:ToggleType.Switch,isOn:this.knowledgeOn}).id('knowledgeEnabled').onChange((on:boolean)=>{this.knowledgeOn=on})}.width('100%')
          Text('仅当前会话，可能额外调用模型。')
            .fontSize(13).fontColor(AppTheme.muted).lineHeight(21).width('100%')
          Text('查询模型').fontSize(14).fontColor(AppTheme.ink).width('100%')
          Select(this.options()).selected(this.selected()).value(this.profileId?this.profiles.find((p)=>p.id===this.profileId)?.model??'原连接已删除，请重新选择':'跟随本会话正文连接')
            .id('knowledgeModel').width('100%').onSelect((index:number)=>{this.profileId=index===0?'':this.profiles[index-1]?.id??this.profileId})
          Text('本轮预算').fontSize(18).fontColor(AppTheme.ink).width('100%').padding({top:8})
          this.field('最多模型请求次数','knowledgeRequests')
          this.field('最多本地查询／续取次数','knowledgeQueries')
          this.field('每次查询计划的输出 Token','knowledgeOutput')
          this.field('累计输入估算预算 · 0 为不限','knowledgeInput')
          this.field('每页资料条数','knowledgePage')
          this.field('每次传输字符数','knowledgeTransfer')
          Button('查看本会话调用记录',{type:ButtonType.Normal}).id('knowledgeAudit').borderRadius(0).width('100%')
            .onClick(()=>router.pushUrl({url:'pages/AiCallsPage',params:{conversationId:this.conversationId}}))
        }.width('100%').padding({left:20,right:20,top:8,bottom:24}).enabled(!this.busy)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  private field(label:string,id:string){
    Column({space:6}){Text(label).fontSize(13).fontColor(AppTheme.ink).width('100%')
      // Read reactive state inside the builder; value parameters capture the initial defaults before async load.
      TextInput({text:id==='knowledgeRequests'?this.requests:id==='knowledgeQueries'?this.queries:id==='knowledgeOutput'?this.output:
        id==='knowledgeInput'?this.input:id==='knowledgePage'?this.page:this.transfer})
        .id(id).type(InputType.Number).height(42).borderRadius(0).backgroundColor(AppTheme.surface)
        .border({width:1,color:AppTheme.inputLine}).onChange((value:string)=>{
          if(id==='knowledgeRequests'){this.requests=value}else if(id==='knowledgeQueries'){this.queries=value}
          else if(id==='knowledgeOutput'){this.output=value}else if(id==='knowledgeInput'){this.input=value}
          else if(id==='knowledgePage'){this.page=value}else{this.transfer=value}
        })
    }.width('100%')
  }
  private async load():Promise<void>{
    try{this.store=new ConversationStore(getContext(this))
      const settings=await(await this.store.getKnowledgeSettings()).get(this.conversationId)
      this.knowledgeOn=settings.enabled;this.profileId=settings.profileId;this.requests=String(settings.maxRequests);this.queries=String(settings.maxQueries)
      this.output=String(settings.outputTokens);this.input=String(settings.inputTokens);this.page=String(settings.pageSize);this.transfer=String(settings.transferCharacters)
      this.profiles=(await AiConnectionStore.get(getContext(this)).load()).profiles.map((p)=>new AiConnectionProfile(p.id,p.name,p.provider,'',p.model))
    }catch(error){this.status=error instanceof Error?error.message:'读取失败，请返回会话重试'}finally{this.busy=false}
  }
  private async save():Promise<void>{
    if(this.busy||this.store===undefined){return};this.busy=true;this.getUIContext().getFocusController().clearFocus()
    try{
      if(![this.requests,this.queries,this.output,this.input,this.page,this.transfer].every((value)=>/^\d+$/.test(value))){throw new Error('预算请填写完整的整数，输入预算可填0')}
      const value=new KnowledgeLoopSettings();value.enabled=this.knowledgeOn;value.profileId=this.profileId;value.maxRequests=Number(this.requests);value.maxQueries=Number(this.queries)
      value.outputTokens=Number(this.output);value.inputTokens=Number(this.input);value.pageSize=Number(this.page);value.transferCharacters=Number(this.transfer)
      await(await this.store.getKnowledgeSettings()).save(this.conversationId,value);this.status='已保存，下一轮发送生效'
    }catch(error){this.status=error instanceof Error?error.message:'保存失败，输入仍保留'}finally{this.busy=false}
  }
}
