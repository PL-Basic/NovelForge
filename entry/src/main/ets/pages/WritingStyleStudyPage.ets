import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { WorkspaceRow } from '../component/WorkspaceRow'
import { MarkdownView } from '../component/MarkdownView'
import { ConversationStore } from '../service/ConversationStore'
import { AiConnectionStore } from '../service/AiConnectionStore'
import { AiConnectionProfile } from '../service/AiConnectionProfiles'
import { WritingStyleStudy,WritingStyleStringReader,WritingStyleSourceFile } from '../model/WritingStyleStudy'
import { WritingStyleAnalyzer,writingStyleAnalysisConfig } from '../service/WritingStyleAnalyzer'
import { selectWritingStyleSources } from '../service/WritingStyleStudySource'
import { WritingStyleSourceInput,WritingStyleSourceSequence } from '../model/WritingStyleSources'
import { WritingStyleStore } from '../service/WritingStyleStore'
import { AiCallContext } from '../model/AiCallRecord'
import { callContext } from '../service/AiCallContext'
import { writingStyleOverviewRanges,writingStyleRangeCharacters } from '../model/WritingStyleOverview'

interface StyleStudyRoute {conversationId?:string;libraryId?:string}
@Entry
@Component
struct WritingStyleStudyPage {
  @State loaded:boolean=false
  @State busy:boolean=false
  @State study:WritingStyleStudy=new WritingStyleStudy()
  @State profiles:AiConnectionProfile[]=[]
  @State profileId:string=''
  @State choosingModel:boolean=false
  @State optionsOpen:boolean=false
  @State pasteOpen:boolean=false
  @State referenceName:string=''
  @State referenceText:string=''
  @State tokens:string='4096'
  @State characters:string='6000'
  @State overviewCharacters:string='24000'
  @State mode:'overview'|'sequential'='overview'
  @State requests:string='1'
  @State reportText:string=''
  @State showRaw:boolean=false
  @State editingReport:boolean=false
  @State status:string=''
  @State requestCount:number=0
  @State pendingFiles:WritingStyleSourceInput[]=[]
  @State filesOpen:boolean=false
  private libraryId:string=''
  private conversationId:string=''
  private owner:ConversationStore|undefined
  private analyzer:WritingStyleAnalyzer|undefined
  private operation:Promise<void>|undefined
  private visible:boolean=true
  private loadVersion:number=0

  aboutToAppear():void{const params=router.getParams() as StyleStudyRoute;this.conversationId=params?.conversationId??'';this.libraryId=params?.libraryId??''}
  onPageShow():void{this.visible=true;const pending=this.operation;this.operation=this.reloadAfter(pending)}
  private async reloadAfter(pending:Promise<void>|undefined):Promise<void>{await pending;if(this.visible){await this.load()}}
  aboutToDisappear():void{this.visible=false;this.loadVersion++;this.analyzer?.cancel();const owner=this.owner,operation=this.operation;this.owner=undefined
    this.release(owner,operation).catch(()=>console.error('文风分析资源关闭失败'))}
  private async release(owner:ConversationStore|undefined,operation:Promise<void>|undefined):Promise<void>{await operation;await owner?.close()}
  onBackPress():boolean{this.analyzer?.cancel();return false}
  build(){
    Column(){
      PageHeader({title:'从文章学习文风',subtitle:this.busy&&this.analyzer?`正在分析 · 第 ${this.requestCount} 次请求`:'选参考 → 分析写法 → 采用方案',back:true,
        disabled:this.busy&&this.analyzer===undefined,onBack:()=>{this.analyzer?.cancel();router.back()}})
      if(this.status){Text(this.status).id('styleStudyStatus').fontSize(13).lineHeight(21).fontColor(AppTheme.accent).width('100%').padding({left:20,right:20,bottom:8})}
      if(!this.loaded){LoadingProgress().layoutWeight(1)}
      else{
        Scroll(){
          Column({space:12}){
            Text('参考文章').fontSize(20).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%')
            if(this.study.sourceId){
              Text(this.study.sourceName).fontSize(15).fontColor(AppTheme.ink).width('100%').id('styleStudySourceName')
              Text(this.progressLabel()).fontSize(13).lineHeight(21).fontColor(AppTheme.accent).width('100%').id('styleStudyProgress')
              if(this.study.sourceFiles.length){
                WorkspaceRow({title:`已导入 ${this.study.sourceFiles.length} 份文件`,detail:this.filesOpen?'收起文件顺序':'查看文件顺序',controlId:'styleStudyFiles',onOpen:()=>this.filesOpen=!this.filesOpen})
                if(this.filesOpen){ForEach(this.study.sourceFiles,(file:WritingStyleSourceFile,index:number)=>{Text(`${index+1}. ${file.name} · ${file.end-file.start} 字符`).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')},(file:WritingStyleSourceFile)=>String(file.start))}
              }
            }
            Row({space:12}){
              Button(this.pasteOpen?'收起粘贴':'粘贴文章',{type:ButtonType.Normal}).id('styleStudyPasteToggle').layoutWeight(1).height(44).borderRadius(0)
                .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).border({width:1,color:AppTheme.line}).enabled(!this.busy).onClick(()=>this.pasteOpen=!this.pasteOpen)
              Button('添加 TXT / MD',{type:ButtonType.Normal}).id('styleStudyImport').layoutWeight(1).height(44).borderRadius(0)
                .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).border({width:1,color:AppTheme.line}).enabled(!this.busy).onClick(()=>{this.operation=this.importFile()})
            }.width('100%')
            if(this.pendingFiles.length){
              Text(`待导入 ${this.pendingFiles.length} 份 · 按下列顺序组成一本书`).fontSize(15).fontColor(AppTheme.ink).width('100%')
              TextInput({text:this.referenceName,placeholder:'这部小说的名称（可选）'}).id('styleStudyBookName').height(46).borderRadius(0).padding({left:12,right:12})
                .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).enabled(!this.busy).onChange((v:string)=>this.referenceName=v)
              ForEach(this.pendingFiles,(file:WritingStyleSourceInput,index:number)=>{
                Column(){
                  Text(`${index+1}. ${file.name}`).fontSize(14).fontColor(AppTheme.ink).width('100%')
                  Row({space:8}){
                    Button('上移',{type:ButtonType.Normal}).id('styleStudyFileUp_'+index).height(44).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy&&index>0).onClick(()=>this.moveFile(index,-1))
                    Button('下移',{type:ButtonType.Normal}).id('styleStudyFileDown_'+index).height(44).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.accent).enabled(!this.busy&&index<this.pendingFiles.length-1).onClick(()=>this.moveFile(index,1))
                    Button('移除',{type:ButtonType.Normal}).id('styleStudyFileRemove_'+index).height(44).borderRadius(0).backgroundColor(Color.Transparent).fontColor(AppTheme.muted).enabled(!this.busy).onClick(()=>this.pendingFiles=this.pendingFiles.filter((_,i)=>i!==index))
                  }.width('100%')
                }.width('100%').padding({top:8}).border({width:{bottom:1},color:AppTheme.line})
              },(file:WritingStyleSourceInput)=>file.id)
              Button(this.study.sourceId?'用这些文件替换参考原文':'按此顺序导入',{type:ButtonType.Normal}).id('styleStudyFilesConfirm').height(48).width('100%').borderRadius(0)
                .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy).onClick(()=>{this.operation=this.importPending()})
              Text('替换原文将重置分析进度，保留已保存的方案').fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%')
            }
            if(this.pasteOpen){
              Text('参考名称').fontSize(13).fontColor(AppTheme.muted).width('100%')
              TextInput({text:this.referenceName,placeholder:'参考名称，如《某小说》或某篇文章'}).id('styleStudyName').height(46).borderRadius(0)
                .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).padding({left:12,right:12}).enabled(!this.busy).onChange((v:string)=>this.referenceName=v)
              Text('参考原文').fontSize(13).fontColor(AppTheme.muted).width('100%')
              TextArea({text:this.referenceText,placeholder:'粘贴参考原文'}).id('styleStudyText')
                .height(190).width('100%').borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
                .padding(12).enabled(!this.busy).onChange((v:string)=>this.referenceText=v)
              Button('保存参考文章',{type:ButtonType.Normal}).id('styleStudySourceSave').height(44).width('100%').borderRadius(0)
                .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy&&this.referenceText.trim().length>0)
                .onClick(()=>{this.operation=this.savePasted()})
            }
            WorkspaceRow({title:'分析模型',detail:this.modelLabel(),controlId:'styleStudyModel',disabled:this.busy,onOpen:()=>this.choosingModel=!this.choosingModel})
            if(this.choosingModel){
              ForEach(this.profiles,(p:AiConnectionProfile)=>{
                Button(`${p.name} · ${p.model}${this.profileId===p.id?' ✓':''}`,{type:ButtonType.Normal}).id('styleStudyModel_'+p.id)
                  .fontSize(14).fontColor(AppTheme.ink).backgroundColor(Color.Transparent).width('100%').height(48).borderRadius(0)
                  .onClick(()=>{this.profileId=p.id;this.choosingModel=false})
              },(p:AiConnectionProfile)=>p.id)
              if(!this.profiles.length){Text('暂无 AI 连接').fontSize(13).fontColor(AppTheme.muted)}
            }
            WorkspaceRow({title:'分析参数',detail:`本次最多 ${this.requests} 次请求 · 每次输出 ${this.tokens} Token`,controlId:'styleStudyOptions',disabled:this.busy,
              onOpen:()=>this.optionsOpen=!this.optionsOpen})
            if(this.optionsOpen){
              Text('分析方式').fontSize(14).fontColor(AppTheme.ink).width('100%')
              Button(`全书分布取样${this.mode==='overview'?' ✓':''}`,{type:ButtonType.Normal}).id('styleStudyModeOverview').height(44).width('100%').borderRadius(0)
                .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).onClick(()=>this.mode='overview')
              Button(`逐段通读${this.mode==='sequential'?' ✓':''}`,{type:ButtonType.Normal}).id('styleStudyModeSequential').height(44).width('100%').borderRadius(0)
                .backgroundColor(Color.Transparent).fontColor(AppTheme.muted).onClick(()=>this.mode='sequential')
              if(this.mode==='overview'){this.numberField('每轮取样总字符数','styleStudyOverviewCharacters')}
              else{this.numberField('每段参考字符数','styleStudyCharacters')}
              this.numberField('每次输出 Token','styleStudyTokens')
              this.numberField('本次最多请求次数','styleStudyRequests')
              Button('保存参数',{type:ButtonType.Normal}).id('styleStudyOptionsSave').height(44).width('100%').borderRadius(0).enabled(!this.busy)
                .onClick(()=>{this.operation=this.saveOptions()})
            }
            Text(this.estimate()).fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%').id('styleStudyEstimate')
            if(this.study.warning){Text(this.study.warning).fontSize(13).lineHeight(21).fontColor(AppTheme.muted).width('100%')}
            if(this.study.pendingAnalysis){
              Text('有一份独立分析等待归纳').fontSize(16).fontColor(AppTheme.ink).width('100%')
              MarkdownView({content:this.study.pendingAnalysis})
            }
            if(this.study.report||this.study.rawResponse||this.reportText){
              Text('提炼后的写作方案').fontSize(20).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:12})
              if(this.editingReport){
                TextArea({text:this.reportText,placeholder:'分析结果'}).id('styleStudyReport').height(300).width('100%').borderRadius(0)
                  .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).padding(12).enabled(!this.busy).onChange((v:string)=>this.reportText=v)
              }else{MarkdownView({content:this.reportText})}
              Button(this.editingReport?'预览方案':'编辑这份方案',{type:ButtonType.Normal}).id('styleStudyEdit').height(44).borderRadius(0).enabled(!this.busy)
                .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).onClick(()=>this.editingReport=!this.editingReport)
              if(this.study.rawResponse&&this.study.rawResponse!==this.reportText){
                Button(this.showRaw?'收起本次原始返回':'查看本次原始返回',{type:ButtonType.Normal}).id('styleStudyRawToggle').borderRadius(0).height(44)
                  .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).onClick(()=>this.showRaw=!this.showRaw)
                if(this.showRaw){
                  Text(this.study.rawResponse).fontSize(14).lineHeight(23).fontColor(AppTheme.ink).width('100%').copyOption(CopyOptions.LocalDevice)
                  Button('用这份返回编辑方案',{type:ButtonType.Normal}).id('styleStudyUseRaw').height(44).borderRadius(0).onClick(()=>{this.reportText=this.study.rawResponse;this.editingReport=true})
                }
              }
              Button(this.libraryId?'保存到文风库':'采用方案并启用',{type:ButtonType.Normal}).id('styleStudyApply').height(48).width('100%').borderRadius(0)
                .backgroundColor(AppTheme.accentFill).fontColor(Color.White).enabled(!this.busy&&this.reportText.trim().length>0).onClick(()=>{this.operation=this.apply()})
            }
            WorkspaceRow({title:'查看分析调用记录',controlId:'styleStudyCalls',disabled:this.busy,
              onOpen:()=>router.pushUrl({url:'pages/AiCallsPage',params:{conversationId:this.conversationId,writingStyleId:this.libraryId}})})
          }.width('100%').padding({left:20,right:20,top:8,bottom:20}).alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).width('100%').align(Alignment.TopStart)
        Row(){
          Button(this.busy&&this.analyzer?'停止分析':this.study.pendingAnalysis?'归纳待合并方案':this.mode==='overview'&&this.study.overviewPass>0?'补充全书取样':this.study.progress>0?'继续分析':'开始分析',{type:ButtonType.Normal}).id('styleStudyRun')
            .width('100%').height(48).borderRadius(0).backgroundColor(AppTheme.accentFill).fontColor(Color.White)
            .enabled(this.analyzer!==undefined||!this.busy&&Boolean(this.study.sourceId)&&this.hasMaterial())
            .onClick(()=>{if(this.analyzer){this.analyzer.cancel()}else{this.operation=this.run()}})
        }.width('100%').padding({left:20,right:20,top:10,bottom:14}).border({width:{top:1},color:AppTheme.line})
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  @Builder
  numberField(label:string,id:string){
    Text(label).fontSize(14).fontColor(AppTheme.ink).width('100%')
    TextInput({text:id==='styleStudyTokens'?this.tokens:id==='styleStudyCharacters'?this.characters:id==='styleStudyOverviewCharacters'?this.overviewCharacters:this.requests}).id(id).type(InputType.Number)
      .height(46).borderRadius(0).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).padding({left:12,right:12})
      .onChange((v:string)=>{if(id==='styleStudyTokens'){this.tokens=v}else if(id==='styleStudyCharacters'){this.characters=v}else if(id==='styleStudyOverviewCharacters'){this.overviewCharacters=v}else{this.requests=v}})
  }
  private modelLabel():string{const p=this.profiles.find((p)=>p.id===this.profileId);return p?`${p.name} · ${p.model}`:'选择已保存的模型'}
  private estimate():string{
    if(this.study.pendingAnalysis){return `待归纳 ${this.study.report.length+this.study.pendingAnalysis.length} 字符 · 输出上限 ${this.tokens} Token`}
    if(this.mode==='overview'){
      const amount=Number(this.overviewCharacters),calls=Number(this.requests),output=Number(this.tokens)
      if(!this.study.sourceId){return '尚未导入原文'}
      if(![amount,calls,output].every((n)=>Number.isSafeInteger(n)&&n>0)){return '参数不完整，无法预估'}
      const ranges=writingStyleOverviewRanges(this.study.totalCharacters,amount,this.study.overviewPass,this.study.overviewRanges),chars=writingStyleRangeCharacters(ranges)
      if(!chars){return '已完成全部取样'}
      const low=Math.ceil(chars*0.5)+500,high=Math.ceil(chars*2)+2000
      return `取样 ${ranges.length} 处 · 约 ${chars} 字符 · 预计输入 ${low}～${high} Token · 最多 ${calls} 次请求，输出上限合计 ${calls*output} Token`
    }
    const remaining=this.study.totalCharacters-this.study.progress,size=Number(this.characters)
    return remaining>0&&Number.isSafeInteger(size)&&size>0?`剩余约 ${Math.ceil(remaining/size)} 段 · 最多 ${this.requests} 次请求（含归纳）`:'暂无待分析段落'
  }
  private progressLabel():string{return this.study.mode==='overview'?`全书取样已完成 ${this.study.overviewPass} 轮 · 累计取样 ${writingStyleRangeCharacters(this.study.overviewRanges)} / 原文 ${this.study.totalCharacters} 字符（非逐字通读）`:`逐段已读 ${this.study.progress} / ${this.study.totalCharacters} 字符`}
  private hasMaterial():boolean{
    if(this.study.pendingAnalysis){return true}
    const amount=Number(this.overviewCharacters)
    return this.mode==='overview'?Number.isSafeInteger(amount)&&amount>0&&writingStyleOverviewRanges(this.study.totalCharacters,amount,this.study.overviewPass,this.study.overviewRanges).length>0:this.study.progress<this.study.totalCharacters
  }
  private options():WritingStyleStudy{
    const value=new WritingStyleStudy();value.profileId=this.profileId;value.outputTokens=Number(this.tokens.trim()||'NaN')
    value.chunkCharacters=Number(this.characters.trim()||'NaN');value.maxRequests=Number(this.requests.trim()||'NaN');value.mode=this.mode
    value.overviewCharacters=Number(this.overviewCharacters.trim()||'NaN');return value
  }
  private async load():Promise<void>{
    const version=++this.loadVersion,owner=this.owner??new ConversationStore(getContext(this));this.owner=owner;this.loaded=false
    try{
      const saved=await(await this.repository(owner)).study(this.targetId())
      if(version!==this.loadVersion||!this.visible){return}
      if(!this.profileId||JSON.stringify(saved)!==JSON.stringify(this.study)){
        this.study=saved;this.tokens=String(saved.outputTokens);this.characters=String(saved.chunkCharacters);this.requests=String(saved.maxRequests)
        this.mode=saved.mode;this.overviewCharacters=String(saved.overviewCharacters)
        this.reportText=saved.report||saved.rawResponse;this.pasteOpen=!saved.sourceId
      }
      try{
        const doc=await AiConnectionStore.get(getContext(this)).load()
        if(version!==this.loadVersion||!this.visible){return}
        this.profiles=doc.profiles.map((p)=>new AiConnectionProfile(p.id,p.name,p.provider,'',p.model))
        if(!this.profileId){this.profileId=saved.profileId||this.profiles.find((p)=>p.model==='deepseek-chat')?.id||doc.activeId}
      }catch(_){if(version===this.loadVersion){this.status='模型连接读取失败；已保存的方案仍可查看或采用'}}
    }catch(_){if(version===this.loadVersion){this.status='读取失败，请返回设置后重试'}}finally{if(version===this.loadVersion&&this.visible){this.loaded=true}}
  }
  private async saveOptions():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true
    try{this.study=await(await this.repository(this.owner)).saveStudyOptions(this.targetId(),this.options());this.status='参数已保存'}
    catch(error){this.status=error instanceof Error?error.message:'参数保存失败'}finally{this.busy=false}
  }
  private async savePasted():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true;this.status='正在分段保存参考文章…'
    try{this.study=await(await this.repository(this.owner)).importStudySource(this.targetId(),this.referenceName,new WritingStyleStringReader(this.referenceText))
      this.referenceText='';this.reportText='';this.pasteOpen=false;this.status='参考文章已保存，点击下方开始分析'}
    catch(error){this.status=error instanceof Error?error.message:'参考文章保存失败'}finally{this.busy=false}
  }
  private async importFile():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true
    try{const selected=await selectWritingStyleSources(getContext(this))
      this.pendingFiles=[...this.pendingFiles,...selected.filter((file)=>!this.pendingFiles.some((existing)=>existing.id===file.id))]
      if(selected.length){this.pasteOpen=false;this.status='文件已添加，请核对顺序后导入；可继续添加其他分卷'}
    }
    catch(error){this.status=error instanceof Error?error.message:'文件读取失败，请使用UTF-8文本'}finally{this.busy=false}
  }
  private moveFile(index:number,direction:number):void{
    const target=index+direction;if(this.busy||target<0||target>=this.pendingFiles.length){return}
    const files=this.pendingFiles.slice(),item=files[index];files[index]=files[target];files[target]=item;this.pendingFiles=files
  }
  private async importPending():Promise<void>{
    if(!this.owner||this.busy||!this.pendingFiles.length){return};this.busy=true
    const files=this.pendingFiles.slice(),reader=new WritingStyleSourceSequence(files)
    try{this.status='正在按文件顺序分段保存…'
      const name=this.referenceName.trim()||files[0].name.replace(/\.[^.]+$/,'')+(files.length>1?` 等 ${files.length} 份`:'')
      this.study=await(await this.repository(this.owner)).importStudySource(this.targetId(),name,reader,(characters)=>{if(this.visible){this.status=`本地保存参考原文：${characters} 字符，尚未调用模型…`}})
      this.pendingFiles=[];this.reportText='';this.referenceText='';this.pasteOpen=false;this.status=`${files.length} 份文件已按顺序导入，可开始分析`
    }catch(error){this.status=error instanceof Error?error.message:'导入失败，原参考与方案保留'}finally{this.busy=false}
  }
  private targetId():string{return this.libraryId||this.conversationId}
  private async repository(owner:ConversationStore):Promise<WritingStyleStore>{return this.libraryId?await owner.getWritingStyleLibrary():await owner.getWritingStyle()}
  private async run():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true;this.requestCount=0;this.status='正在准备分析…'
    const owner=this.owner,analyzer=new WritingStyleAnalyzer();this.analyzer=analyzer
    try{
      const styles=await this.repository(owner);this.study=await styles.saveStudyOptions(this.targetId(),this.options())
      const doc=await AiConnectionStore.get(getContext(this)).load()
      const context=this.libraryId?new AiCallContext():callContext(await(await owner.getNarrativeMemory()).capture(this.conversationId));context.writingStyleId=this.libraryId
      const audit=(await owner.getAiCalls()).bind(context)
      const config=writingStyleAnalysisConfig(this.study,doc,audit)
      const result=await analyzer.run(styles,this.targetId(),config,(state,requests)=>{
        if(this.visible){this.study=state;this.requestCount=requests;this.reportText=state.report||state.rawResponse;this.status=`正在分析，第 ${requests} 次请求；${this.progressLabel()}`}
      })
      if(this.visible){this.study=result;this.reportText=result.report||result.rawResponse;this.status=result.warning||(result.pendingAnalysis?'独立分析已保存，继续即可归纳；原文不重发':
        (result.mode==='overview'?`本次完成 ${this.requestCount} 次请求，可以采用方案或换一批位置补充分析。`:result.progress===result.totalCharacters?'这份参考已分析完，可以采用方案':`本次已完成 ${this.requestCount} 次请求，进度已保存，可继续分析或先采用当前方案`))}
    }catch(error){if(this.visible){
      this.status=error instanceof Error?error.message:'分析未完成，已保存的进度保留'
      if(analyzer.lastResponse){this.reportText=analyzer.lastResponse;this.editingReport=true;this.status+='；本次返回保留在方案编辑区，可修改后采用'}
    }}finally{this.analyzer=undefined;if(this.visible){this.busy=false}}
  }
  private async apply():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true
    try{await(await this.repository(this.owner)).applyStudy(this.targetId(),this.study.sourceId,this.reportText);router.back()}
    catch(error){this.status=error instanceof Error?error.message:'采用失败，方案仍保留'}finally{this.busy=false}
  }
}
