import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { CanonKnowledgeStore } from '../service/CanonKnowledgeStore'
import { CanonOrganizer,canonOrganizerFailure } from '../service/CanonOrganizer'
import { CanonSavedResponse,CanonSpan,parseCanonPlan,CanonFactError } from '../model/CanonKnowledge'
import { CanonResponseError,CanonFormatRule } from '../model/CanonResponse'
import { CanonRecoveryRow,CanonRecoveryField,CanonRecoverySection,canonRecoveryFields,canonRecoveryLabel,canonRecoveryDraft,newCanonRecoveryRow,canonRecoveryRaw,canonRecoveryHelp } from '../model/CanonRecovery'
import { analysisList,analysisReferenceList } from '../model/LabeledAnalysis'

interface CanonRecoveryRoute { storyId:string;sourceId:string;attemptId:number }
class RecoveryChoice { ref:string;label:string;constructor(ref:string,label:string){this.ref=ref;this.label=label} }

@Entry
@Component
struct CanonRecoveryPage {
  @State saved:CanonSavedResponse|undefined=undefined
  @State rows:CanonRecoveryRow[]=[]
  @State rowIndex:number=-1
  @State fields:Record<string,string>={}
  @State status:string=''
  @State busy:boolean=false
  @State done:boolean=false
  @State showSource:boolean=false
  @State picker:string=''
  @State query:string=''
  @State issueField:string=''
  @State originalRaw:string=''
  @State editingText:boolean=false
  @State replyDraft:string=''
  @State problem:string=''
  private store:CanonKnowledgeStore|undefined
  private rules:CanonFormatRule[]=[]
  private scroller:Scroller=new Scroller()
  private story:string='';private source:string='';private attempt:number=0
  private active:boolean=true
  private work:Promise<void>=Promise.resolve()
  aboutToAppear():void{this.work=this.load()}
  aboutToDisappear():void{this.active=false;this.work.finally(()=>this.store?.close()).catch(()=>{})}
  onBackPress():boolean{if(this.editingText){this.editingText=false;return true};if(this.picker){this.picker='';return true};if(this.rowIndex>=0){this.stash();this.rowIndex=-1;return true};return false}
  private back():void{if(this.editingText){this.editingText=false}else if(this.picker){this.picker=''}else if(this.rowIndex>=0){this.stash();this.rowIndex=-1}else{router.back()};this.scroller.scrollTo({xOffset:0,yOffset:0})}
  build(){
    Column(){
      PageHeader({title:this.editingText?'修改回复文本':this.picker?'选择引用':this.rowIndex>=0?'编辑资料条目':'逐项编辑本段资料',back:true,onBack:()=>this.back()})
      if(this.status){Text(this.status).fontSize(13).lineHeight(21).fontColor(AppTheme.ink).width('100%').padding({left:20,right:20,bottom:10}).copyOption(CopyOptions.LocalDevice).id('canonRecoveryStatus')}
      if(this.busy){LoadingProgress().width(24).height(24)}
      Scroll(this.scroller){
        Column({space:14}){
          if(this.problem){Text(`上次检查结果\n${this.problem}`).fontSize(14).lineHeight(23).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.LocalDevice).id('canonRecoveryProblem')}
          if(this.saved===undefined){
            Button('重新读取',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy).id('canonRecoveryReload').onClick(()=>{this.work=this.load()})
          }else if(this.editingText){
            TextArea({text:this.replyDraft}).height(360).maxLength(2147483647).width('100%').borderRadius(0)
              .border({width:1,color:AppTheme.inputLine}).backgroundColor(AppTheme.surface)
              .enabled(!this.busy).id('canonRecoveryReplyDraft').onChange((value:string)=>{this.replyDraft=value})
            Button(this.showSource?'收起原文':'对照本段原文',{type:ButtonType.Normal}).borderRadius(0)
              .onClick(()=>{this.showSource=!this.showSource})
            if(this.showSource){
              ForEach(this.saved.input.spans,(span:CanonSpan)=>{
                Text(`[${span.id}] ${span.text}`).fontSize(13).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.LocalDevice)
              },(span:CanonSpan)=>String(span.id))
            }
          }else if(this.picker){this.pickerView()}
          else if(this.rowIndex>=0){this.rowView()}
          else{
            Text(`原文 ${this.saved.input.start}～${this.saved.input.end} · ${this.rows.length} 个条目`).fontSize(14).fontColor(AppTheme.muted).width('100%')
            Text('修改或添加对象、事件和属性；编号与存储格式由软件处理。保存草稿和确认入库均不调用 AI，原始回复继续保留。')
              .fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')
            if(!this.done&&(this.saved.issueField==='text'||this.saved.problems.some((issue)=>issue.field==='text'))){
              Button('修改回复文本',{type:ButtonType.Normal}).borderRadius(0).enabled(!this.busy)
                .id('canonRecoveryEditReply').onClick(()=>{this.replyDraft=this.saved?.raw??'';this.editingText=true})
            }
            ForEach(this.rows,(row:CanonRecoveryRow,index:number)=>{
              Row({space:12}){
                Column({space:5}){
                  Text(row.fields['name']||row.fields['title']||row.fields['predicate']||'未填写条目').fontSize(16).fontColor(AppTheme.ink).width('100%')
                  Text(`${this.sectionName(row.section)}${row.fields['ref']?' · '+row.fields['ref']:''}${row.fields['subject']?' · '+row.fields['subject']:''}`).fontSize(13).fontColor(AppTheme.muted)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text('编辑 ›').fontSize(14).fontColor(AppTheme.accent)
              }.width('100%').padding({top:10,bottom:14}).border({width:{bottom:1},color:AppTheme.line})
                .id(`canonRecoveryRow-${index}`).onClick(()=>this.edit(index))
            },(row:CanonRecoveryRow,index:number)=>`${index}-${row.section}`)
            if(!this.done){
              Row({space:10}){
                Button('添加对象',{type:ButtonType.Normal}).borderRadius(0).layoutWeight(1).id('canonRecoveryAddEntity').onClick(()=>this.add('entity'))
                Button('添加事件',{type:ButtonType.Normal}).borderRadius(0).layoutWeight(1).id('canonRecoveryAddEvent').onClick(()=>this.add('event'))
                Button('添加属性',{type:ButtonType.Normal}).borderRadius(0).layoutWeight(1).id('canonRecoveryAddFact').onClick(()=>this.add('fact'))
              }.width('100%')
            }
          }
          if(this.saved!==undefined&&!this.picker){
            Text(this.showSource?'收起本段原文与原回复 ∧':'对照本段原文与原回复 ∨').fontSize(14).fontColor(AppTheme.accent).id('canonRecoverySourceToggle').onClick(()=>{this.showSource=!this.showSource})
            if(this.showSource){
              Text('本段原文与出处编号').fontSize(15).fontColor(AppTheme.ink).width('100%')
              ForEach(this.saved.input.spans,(span:CanonSpan)=>{
                Text(`[${span.id}] ${span.text}`).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.LocalDevice)
              },(span:CanonSpan)=>String(span.id))
              Text('保存的原回复').fontSize(15).fontColor(AppTheme.ink).width('100%')
              Text(this.originalRaw||'（原回复为空）').fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%').copyOption(CopyOptions.LocalDevice)
            }
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart)
      if(this.editingText&&!this.done){
        Button('保存修改并本地入库',{type:ButtonType.Normal}).borderRadius(0).height(48).width('100%')
          .fontColor(Color.White).backgroundColor(AppTheme.accentFill).enabled(!this.busy&&this.replyDraft.trim().length>0)
          .id('canonRecoveryApplyReply').onClick(()=>{this.work=this.persistReply()})
      }else if(this.saved!==undefined&&!this.picker&&!this.done){
        Row({space:12}){
          Button('保存草稿',{type:ButtonType.Normal}).borderRadius(0).layoutWeight(1).height(48).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
            .enabled(!this.busy).id('canonRecoverySave').onClick(()=>{this.work=this.persist(false)})
          Button('确认本段资料并入库',{type:ButtonType.Normal}).borderRadius(0).layoutWeight(2).height(48).fontColor(Color.White).backgroundColor(AppTheme.accentFill)
            .enabled(!this.busy).id('canonRecoveryCommit').onClick(()=>{this.work=this.persist(true)})
        }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
      }else if(this.done){Button('返回待补处理',{type:ButtonType.Normal}).borderRadius(0).width('100%').height(48).fontColor(Color.White).backgroundColor(AppTheme.accentFill).id('canonRecoveryDone').onClick(()=>router.back())}
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder private rowView(){
    Text(`${this.sectionName(this.rows[this.rowIndex]?.section??'fact')} · 第 ${this.rowIndex+1} 条`).fontSize(18).fontColor(AppTheme.ink).width('100%')
    ForEach(canonRecoveryFields(this.rows[this.rowIndex]?.section??'fact'),(field:CanonRecoveryField)=>{
      Column({space:7}){
        Row(){
          Text(field.label).fontSize(14).fontColor(this.issueField===field.key?AppTheme.danger:AppTheme.ink).layoutWeight(1)
          if(this.canChoose(field.key)){Text('选择 ›').fontSize(14).fontColor(AppTheme.accent).id(`canonRecoveryChoose-${field.key}`).onClick(()=>{this.picker=field.key;this.query='';this.scroller.scrollTo({xOffset:0,yOffset:0})})}
        }.width('100%')
        if(field.choices.length>0){
          Select(field.choices.map((v:string):SelectOption=>({value:canonRecoveryLabel(v)}))).selected(field.choices.indexOf(this.fields[field.key]??''))
            .value(canonRecoveryLabel(this.fields[field.key]??'请选择')).width('100%').height(44).borderRadius(0).backgroundColor(AppTheme.surface)
            .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy&&!this.done).id(`canonRecoveryField-${field.key}`)
            .onSelect((i:number)=>{this.fields[field.key]=field.choices[i]})
        }else if(field.multiline){
          TextArea({text:this.fields[field.key]??''}).height(180).maxLength(2147483647).borderRadius(0).backgroundColor(AppTheme.surface)
            .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy&&!this.done).id(`canonRecoveryField-${field.key}`).onChange((v:string)=>{this.fields[field.key]=v})
        }else{
          TextInput({text:this.fields[field.key]??''}).height(44).maxLength(2147483647).borderRadius(0).backgroundColor(AppTheme.surface)
            .border({width:1,color:AppTheme.inputLine}).enabled(!this.busy&&!this.done).id(`canonRecoveryField-${field.key}`).onChange((v:string)=>{this.fields[field.key]=v})
        }
      }.width('100%')
    },(field:CanonRecoveryField)=>field.key)
    if(!this.done){Button('移除此条',{type:ButtonType.Normal}).borderRadius(0).fontColor(AppTheme.danger).backgroundColor(Color.Transparent).id('canonRecoveryRemove').enabled(!this.busy).onClick(()=>{this.rows=this.rows.filter((row:CanonRecoveryRow,i:number)=>i!==this.rowIndex);this.rowIndex=-1;this.fields={}})}
  }
  @Builder private pickerView(){
    if(this.picker==='evidence'){
      Text('点击编号可加入或移除出处；选完返回编辑即可。').fontSize(13).fontColor(AppTheme.muted).width('100%')
      ForEach(this.saved?.input.spans??[],(span:CanonSpan)=>{
        Text(`${analysisList(this.fields['evidence']??'').includes(String(span.id))?'已选 · ':''}[${span.id}] ${span.text}`).fontSize(14).lineHeight(22).fontColor(AppTheme.ink)
          .width('100%').padding({top:10,bottom:12}).border({width:{bottom:1},color:AppTheme.line}).id(`canonRecoveryEvidence-${span.id}`).onClick(()=>this.choose(String(span.id)))
      },(span:CanonSpan)=>String(span.id))
    }else{
      TextInput({text:this.query,placeholder:'搜索本段与当前背景内的名称或编号'}).height(44).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).id('canonRecoveryReferenceQuery').onChange((v:string)=>{this.query=v})
      ForEach(this.choices(),(choice:RecoveryChoice)=>{
        Text(choice.label).fontSize(14).lineHeight(22).fontColor(AppTheme.ink).width('100%').padding({top:12,bottom:14})
          .border({width:{bottom:1},color:AppTheme.line}).id(`canonRecoveryReference-${choice.ref}`).onClick(()=>this.choose(choice.ref))
      },(choice:RecoveryChoice)=>choice.ref)
      if(this.choices().length===0){Text('没有匹配项。可返回添加本段对象或事件，也可直接填写明确名称。').fontSize(13).fontColor(AppTheme.muted)}
    }
    Button('返回条目编辑',{type:ButtonType.Normal}).borderRadius(0).id('canonRecoveryPickerDone').onClick(()=>{this.picker='';this.scroller.scrollTo({xOffset:0,yOffset:0})})
  }
  private sectionName(section:CanonRecoverySection):string{return section==='entity'?'对象':section==='event'?'事件':'属性与关系'}
  private canChoose(field:string):boolean{return ['subject','object','event','until','knower','participants','after','location','evidence'].includes(field)}
  private choices():RecoveryChoice[]{
    const choices:RecoveryChoice[]=[],input=this.saved?.input;if(input===undefined){return choices}
    const add=(ref:string,label:string):void=>{if(!choices.some((c)=>c.ref===ref)&&(!this.query||`${label} ${ref}`.includes(this.query))){choices.push(new RecoveryChoice(ref,`${label} · ${ref}`))}}
    if(['subject','object','knower','participants','location'].includes(this.picker)){
      for(const row of this.rows){if(row.section==='entity'){add(row.fields['ref'],row.fields['name'])}}
      for(const e of input.known.entities){add(e.ref,e.name)}
    }
    if(['subject','event','until','after'].includes(this.picker)){
      for(const row of this.rows){if(row.section==='event'){add(row.fields['ref'],`${row.fields['title']}（${row.fields['timeline']}）`)}}
      for(const e of input.known.events){add(e.ref,`${e.title}（${e.timeline}）`)}
    }
    return choices
  }
  private choose(value:string):void{
    if(['object','participants','after','evidence'].includes(this.picker)){
      const names=this.choices().map((choice:RecoveryChoice)=>choice.ref)
      const input=this.saved?.input
      if(this.picker==='after'){
        names.push(...this.rows.filter((row:CanonRecoveryRow)=>row.section==='event').map((row:CanonRecoveryRow)=>row.fields['title']),...(input?.known.events??[]).map((e)=>e.title))
      }else if(this.picker!=='evidence'){
        for(const row of this.rows){if(row.section==='entity'){names.push(row.fields['name'],...analysisList(row.fields['aliases']??''))}}
        for(const e of input?.known.entities??[]){names.push(e.name,...e.aliases)}
      }
      const list=this.picker==='evidence'?analysisList(this.fields[this.picker]??''):analysisReferenceList(this.fields[this.picker]??'',names)
      this.fields[this.picker]=JSON.stringify(list.includes(value)?list.filter((v)=>v!==value):[...list,value])
    }else{this.fields[this.picker]=value;this.picker=''}
  }
  private stash():void{
    if(this.rowIndex<0||this.rowIndex>=this.rows.length){return}
    const row=new CanonRecoveryRow();row.section=this.rows[this.rowIndex].section;row.fields=JSON.parse(JSON.stringify(this.fields)) as Record<string,string>
    this.rows=this.rows.map((r:CanonRecoveryRow,i:number)=>i===this.rowIndex?row:r)
  }
  private edit(index:number):void{this.stash();this.rowIndex=index;this.fields=JSON.parse(JSON.stringify(this.rows[index].fields)) as Record<string,string>;this.issueField='';this.scroller.scrollTo({xOffset:0,yOffset:0})}
  private add(section:CanonRecoverySection):void{if(this.saved===undefined){return};this.stash();this.rows=[...this.rows,newCanonRecoveryRow(section,this.rows,this.saved.input)];this.edit(this.rows.length-1)}
  private async load():Promise<void>{
    this.busy=true
    try{
      const p=router.getParams() as CanonRecoveryRoute;this.story=p.storyId;this.source=p.sourceId;this.attempt=p.attemptId
      if(this.store===undefined){this.store=new CanonKnowledgeStore(getContext(this));await this.store.init()}
      const saved=await this.store.archived(this.story,this.source,true,this.attempt)??await this.store.openMissingPending(this.story,this.source,this.attempt)
      if(saved===undefined){throw new Error('本段已入库或资料范围已变化，请返回待补列表刷新')}
      this.saved=saved;this.attempt=saved.id;this.rules=await this.store.formatRules(this.story,this.source)
      this.originalRaw=await this.store.originalResponse(this.story,this.source,saved.id)
      this.problem=saved.ready?'':canonRecoveryHelp(saved)
      const draft=canonRecoveryDraft(saved.raw,saved.input,this.rules);this.rows=draft.rows;this.rowIndex=-1
      this.status=draft.issue?`${draft.issue}。原回复保留在下方；可手动添加或修改条目。`:'已把返回转换为可编辑条目；修改后可直接确认入库。'
    }catch(error){this.status=error instanceof Error?error.message:'读取本段资料失败，请重试'}finally{this.busy=false}
  }
  private locate(error:Error):void{
    if(!(error instanceof CanonFactError)&&!(error instanceof CanonResponseError)){return}
    const section=error instanceof CanonFactError?'fact':error.section,index=error.recordIndex
    const indexes=this.rows.map((r:CanonRecoveryRow,i:number)=>r.section===section?i:-1).filter((i:number)=>i>=0)
    if(index>=0&&indexes[index]!==undefined){this.edit(indexes[index]);this.issueField=error.field}
  }
  private async persistReply():Promise<void>{
    if(this.busy||this.saved===undefined||this.store===undefined||!this.replyDraft.trim()){return}
    this.busy=true
    try{
      // Archive the edited copy first, preserving the paid response as its parent.
      const saved=this.saved
      const id=await this.store.reviewResponse(this.story,this.source,saved.id,this.replyDraft)
      this.attempt=id
      try{await this.store.commit(saved.input,this.replyDraft,saved.model)}catch(error){
        if(!(error instanceof CanonResponseError)&&!(error instanceof CanonFactError)){throw error as Error}
        const issue=error as Error
        await this.store.defer(saved.input,id,canonOrganizerFailure(issue,'commit'),issue)
        this.saved=await this.store.archived(this.story,this.source,true,id)
        this.problem=this.saved===undefined?'':canonRecoveryHelp(this.saved)
        this.status='修改已保存。请对照上方位置继续修改。';return
      }
      this.status='本段资料已入库，原回复仍保留。';this.done=true;this.editingText=false;this.problem=''
    }catch(error){this.status=canonOrganizerFailure(error as Error,'commit')}finally{this.busy=false}
  }
  private async persist(commit:boolean):Promise<void>{
    if(this.busy||this.saved===undefined||this.store===undefined){return}
    this.stash();if(commit&&this.rows.length===0){this.status='请先添加需要入库的对象、事件或属性；原回复仍保留。';return}
    this.busy=true
    let archived=false
    try{
      const raw=canonRecoveryRaw(this.rows,this.saved.input,commit)
      const id=await this.store.reviewResponse(this.story,this.source,this.saved.id,raw);this.attempt=id;archived=true
      this.saved=await this.store.archived(this.story,this.source,true,id)
      if(this.saved===undefined){throw new Error('资料范围已变化，请返回刷新；本次编辑返回已归档')}
      if(!commit){await this.store.notePendingFailure(this.story,this.source,id,'手动编辑草稿已保存，尚未确认入库');this.problem='';this.issueField='';this.status='草稿已保存，可以离开后继续编辑；未调用 AI。';return}
      try{parseCanonPlan(raw,this.saved.input,this.rules)}catch(error){
        await this.store.notePendingFailure(this.story,this.source,id,canonOrganizerFailure(error as Error,'commit'),error as Error)
        this.problem=canonRecoveryHelp(this.saved)
        this.locate(error as Error);throw error as Error
      }
      const result=await new CanonOrganizer().repairPending(this.store,this.story,this.source,id)
      if(result.recovered!==1){
        const saved=await this.store.archived(this.story,this.source,true,id)
        if(saved!==undefined){this.saved=saved;this.problem=canonRecoveryHelp(saved)
          this.locate(new CanonResponseError(saved.issue,saved.issueSection as 'root'|'entity'|'event'|'fact',saved.issueIndex,saved.issueField) as Error)}
        this.status='本段尚未入库，具体问题和填写方式已列在下方；编辑已保存，可以继续修改。';return
      }
      this.done=true;this.rowIndex=-1;this.problem='';this.status='本段资料已入库，待补已解除；未调用 AI。'
    }catch(error){this.status=`未入库：${canonOrganizerFailure(error as Error,'commit')}。${archived?'本次编辑已保存为归档':'输入仍保留在此页面'}，可继续修改。`}
    finally{this.busy=false;if(!this.active){await this.store?.close()}}
  }
}
