import { router } from '@kit.ArkUI'
import { PageHeader } from '../component/PageHeader'
import { AppTheme } from '../component/AppTheme'
import { WorkspaceRow } from '../component/WorkspaceRow'
import { MarkdownView } from '../component/MarkdownView'
import { ConversationStore } from '../service/ConversationStore'
import { WritingStyleProfile,WritingStyleComponent,WritingStyleTemplate,writingStyleTemplates,writingStyleTemplateIndex,writingStyleLabel,selectWritingStyle,copyWritingStyleComponents,writingStyleCharacters } from '../model/WritingStyleProfile'
import { WritingStyleLibraryItem } from '../model/WritingStyleLibrary'
import { WritingStyleStore } from '../service/WritingStyleStore'
import { saveWritingStyleDocument } from '../service/WritingStyleStudySource'

interface WritingStyleRoute {conversationId?:string;libraryId?:string}
@Entry
@Component
struct WritingStylePage {
  @State loading:boolean=true
  @State saving:boolean=false
  @State styleEnabled:boolean=false
  @State templateIndex:number=-1
  @State templatesOpen:boolean=false
  @State advanced:boolean=false
  @State previewOpen:boolean=false
  @State status:string=''
  @State savedLabel:string='尚未读取'
  @State name:string=''
  @State plan:string=''
  @State sample:string=''
  @State components:WritingStyleComponent[]=[]
  @State editingComponent:string=''
  @State libraryItems:WritingStyleLibraryItem[]=[]
  @State libraryOpen:boolean=false
  @State legacySource:boolean=false
  @State deleteOpen:boolean=false
  private libraryId:string=''
  private conversationId:string=''
  private store:ConversationStore|undefined
  private operation:Promise<void>|undefined
  private savedSnapshot:string=''
  private loadVersion:number=0
  private visible:boolean=true
  private readonly templates:WritingStyleTemplate[]=writingStyleTemplates()

  aboutToAppear():void{const params=router.getParams() as WritingStyleRoute;this.conversationId=params?.conversationId??'';this.libraryId=params?.libraryId??''}
  onPageShow():void{this.visible=true;const pending=this.operation;this.operation=this.reloadAfter(pending)}
  private async reloadAfter(pending:Promise<void>|undefined):Promise<void>{await pending;if(this.visible){await this.load()}}
  aboutToDisappear():void{
    this.visible=false;this.loadVersion++;const store=this.store,operation=this.operation;this.store=undefined
    this.release(store,operation).catch(()=>console.error('写作配置资源关闭失败'))
  }
  private async release(store:ConversationStore|undefined,operation:Promise<void>|undefined):Promise<void>{await operation;await store?.close()}
  build(){
    Column(){
      PageHeader({title:this.libraryId?'编辑文风':'会话文风',subtitle:this.libraryId?'全局文风库 · 任意会话可选用':'当前会话 · 只影响正文写法',back:true,onBack:()=>router.back(),action:this.saving?'保存中':'保存',
        disabled:this.saving||this.loading,actionId:'writingSave',onAction:()=>{this.operation=this.save()}})
      if(this.status){Text(this.status).id('writingStatus').fontSize(13).lineHeight(21).fontColor(AppTheme.accent).width('100%').padding({left:20,right:20,bottom:8})}
      if(this.loading){LoadingProgress().layoutWeight(1)}
      else{
        Scroll(){
          Column({space:12}){
            if(!this.libraryId){Row(){
              Column({space:5}){
                Text('使用文风组合').fontSize(17).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
                Text(this.savedLabel).id('writingSavedState').fontSize(12).fontColor(AppTheme.muted)
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Toggle({type:ToggleType.Switch,isOn:this.styleEnabled}).id('writingEnabled').selectedColor(AppTheme.accent).enabled(!this.saving)
                .onChange((v:boolean)=>{if(v!==this.styleEnabled){this.styleEnabled=v;this.dirty()}})
            }.width('100%').padding({top:8,bottom:8})}
            if(this.libraryId){
              Text('文风名称').fontSize(13).fontColor(AppTheme.muted).width('100%')
              TextInput({text:this.name,placeholder:'给这份写法起个名字'}).id('writingName').height(46).borderRadius(0).padding({left:12,right:12})
                .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).onChange((v:string)=>{if(v!==this.name){this.name=v;this.dirty()}})
              WorkspaceRow({title:'从小说或文章学习',controlId:'writingStudy',disabled:this.saving,
                onOpen:()=>{this.operation=this.openStudy()}})
            }else{
              if(this.components.length){
                Text('已选文风 · '+this.components.length+' 项').id('writingSelectedCount').fontSize(13).fontColor(AppTheme.muted).width('100%')
                ForEach(this.components,(item:WritingStyleComponent)=>{
                  Row(){
                    WorkspaceRow({title:item.name||'未命名文风',detail:this.editingComponent===item.id?'调整中':'',controlId:'writingSelected_'+item.id,
                      onOpen:()=>this.editingComponent=this.editingComponent===item.id?'':item.id}).layoutWeight(1)
                    Button('移除',{type:ButtonType.Normal}).id('writingRemove_'+item.id).height(44).borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent)
                      .onClick(()=>this.removeComponent(item.id))
                  }.width('100%')
                  if(this.editingComponent===item.id){
                    Row(){
                      Text('写作方案').fontSize(13).fontColor(AppTheme.muted).layoutWeight(1)
                      Button('清空方案',{type:ButtonType.Normal}).id('writingComponentClearPlan_'+item.id).height(44).borderRadius(0).fontColor(AppTheme.accent)
                        .backgroundColor(Color.Transparent).onClick(()=>this.updateComponent(item.id,'',false))
                    }.width('100%')
                    TextArea({text:this.componentText(item.id,false),placeholder:'写作方案'}).id('writingComponentPlan_'+item.id).height(200).width('100%').borderRadius(0).padding(12)
                      .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).onChange((value:string)=>this.updateComponent(item.id,value,false))
                    Row(){
                      Text('表达样文').fontSize(13).fontColor(AppTheme.muted).layoutWeight(1)
                      Button('清空样文',{type:ButtonType.Normal}).id('writingComponentClearSample_'+item.id).height(44).borderRadius(0).fontColor(AppTheme.accent)
                        .backgroundColor(Color.Transparent).onClick(()=>this.updateComponent(item.id,'',true))
                    }.width('100%')
                    TextArea({text:this.componentText(item.id,true),placeholder:'表达样文（可选）'}).id('writingComponentSample_'+item.id).height(120).width('100%').borderRadius(0).padding(12)
                      .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).onChange((value:string)=>this.updateComponent(item.id,value,true))
                  }
                },(item:WritingStyleComponent)=>item.id)
              }
              WorkspaceRow({title:this.libraryOpen?'收起我的文风':'从文风库添加',controlId:'writingLibraryChoose',disabled:this.saving,onOpen:()=>this.libraryOpen=!this.libraryOpen})
              if(this.libraryOpen){
                if(!this.libraryItems.length){Text('暂无自定义文风').fontSize(13).fontColor(AppTheme.muted).width('100%')}
                ForEach(this.libraryItems,(item:WritingStyleLibraryItem)=>{
                  WorkspaceRow({title:item.name+(this.hasComponent('library:'+item.id)?' · 已选':''),detail:item.ready?(this.hasComponent('library:'+item.id)?'再次点击移除':`${item.characters} 字符 · 点击添加`):'尚未添加方案',controlId:'writingLibraryChoice_'+item.id,disabled:this.saving||!item.ready,onOpen:()=>{this.operation=this.chooseLibrary(item.id)}})
                },(item:WritingStyleLibraryItem)=>item.id)
              }
              WorkspaceRow({title:'管理全局文风库',controlId:'writingStudy',disabled:this.saving,onOpen:()=>router.pushUrl({url:'pages/WritingStyleLibraryPage'})})
              WorkspaceRow({title:'保存为全局文风',controlId:'writingPromote',disabled:this.saving,onOpen:()=>{this.operation=this.promote()}})
              if(this.legacySource){WorkspaceRow({title:'此前的参考文章',controlId:'writingLegacyStudy',disabled:this.saving,onOpen:()=>router.pushUrl({url:'pages/WritingStyleStudyPage',params:{conversationId:this.conversationId}})})}
            }
            if(this.plan||this.sample||this.components.length){
              Text(this.components.length?'组合预览':this.name||'当前写作方案').fontSize(19).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:8})
              if(this.previewOpen){MarkdownView({content:this.previewText(true)})}
              else{Text(this.previewText()).fontSize(14).lineHeight(24).fontColor(AppTheme.ink).width('100%').maxLines(5).textOverflow({overflow:TextOverflow.Ellipsis})}
              Button(this.previewOpen?'收起方案':'展开完整方案',{type:ButtonType.Normal}).id('writingPreviewToggle').height(44).padding(0).borderRadius(0)
                .fontColor(AppTheme.accent).backgroundColor(Color.Transparent).onClick(()=>this.previewOpen=!this.previewOpen)
            }else{
              Text('还没有写作方案').fontSize(19).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:8})
            }
            WorkspaceRow({title:this.templatesOpen?'收起文风列表':'选择现成写法',detail:this.templateDescription(),detailId:'writingTemplateDetail',controlId:'writingTemplate',disabled:this.saving,onOpen:()=>this.templatesOpen=!this.templatesOpen})
            if(this.templatesOpen){
              ForEach(this.templates,(profile:WritingStyleTemplate,index:number)=>{
                WorkspaceRow({title:profile.name+((this.libraryId?this.templateIndex===index:this.hasComponent('template:'+profile.name))?' · 已选':''),detail:profile.description+(profile.reference?'\n参考：'+profile.reference:''),detailId:'writingTemplateDetail_'+index,controlId:'writingTemplateOption_'+index,
                  onOpen:()=>{this.templateIndex=index;this.applyTemplate();if(this.libraryId){this.templatesOpen=false}}})
              },(profile:WritingStyleTemplate)=>profile.name)
            }
            WorkspaceRow({title:this.advanced?'收起手动调整':'手动调整',controlId:'writingAdvanced',disabled:this.saving,onOpen:()=>this.advanced=!this.advanced})
            if(this.advanced){
              if(!this.libraryId){Text('方案名称').fontSize(13).fontColor(AppTheme.muted).width('100%')
              TextInput({text:this.name,placeholder:'给这份写法起个名字'}).id('writingName').height(46).borderRadius(0).padding({left:12,right:12})
                .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).onChange((v:string)=>{if(v!==this.name){this.name=v;this.dirty()}})}
              Text('写作方案').fontSize(13).fontColor(AppTheme.muted).width('100%')
              TextArea({text:this.plan,placeholder:'分析得到的方案也可以在这里调整'}).id('writingPlan').height(220).width('100%').borderRadius(0).padding(12)
                .backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine}).onChange((v:string)=>{if(v!==this.plan){this.plan=v;this.dirty()}})
              Row(){
                Text('表达样文').fontSize(13).fontColor(AppTheme.muted).layoutWeight(1)
                Button('清空样文',{type:ButtonType.Normal}).id('writingClearSample').height(44).borderRadius(0).fontColor(AppTheme.accent)
                  .backgroundColor(Color.Transparent).onClick(()=>{this.sample='';this.dirty()})
              }.width('100%')
              TextArea({text:this.sample,placeholder:'可选：少量示例将随正文发送。长篇参考请用上面的“从小说或文章学习”。'}).id('writingSample')
                .height(160).width('100%').borderRadius(0).padding(12).backgroundColor(AppTheme.surface).border({width:1,color:AppTheme.inputLine})
                .onChange((v:string)=>{if(v!==this.sample){this.sample=v;this.dirty()}})
              Button(this.libraryId?'清空方案内容':'清除本会话文风',{type:ButtonType.Normal}).id('writingClearAll').height(44).width('100%').borderRadius(0)
                .backgroundColor(Color.Transparent).fontColor(AppTheme.accent).onClick(()=>{this.operation=this.clear()})
            }
            if(this.libraryId){
              WorkspaceRow({title:'导出文风方案',controlId:'writingExport',disabled:this.saving,onOpen:()=>{this.operation=this.exportPlan()}})
              WorkspaceRow({title:'删除这份文风',detail:'已选用它的会话保留各自方案',controlId:'writingDelete',disabled:this.saving,onOpen:()=>this.deleteOpen=!this.deleteOpen})
              if(this.deleteOpen){Button('确认删除',{type:ButtonType.Normal}).id('writingDeleteConfirm').height(44).width('100%').borderRadius(0).fontColor(AppTheme.accent).backgroundColor(Color.Transparent).onClick(()=>{this.operation=this.deleteStyle()})}
            }
            Text(`文风参考 · ${writingStyleCharacters(this.currentProfile())} 字符`)
              .fontSize(12).lineHeight(20).fontColor(AppTheme.muted).width('100%').padding({top:8})
          }.width('100%').padding({left:20,right:20,top:4,bottom:24}).alignItems(HorizontalAlign.Start).enabled(!this.saving&&Boolean(this.libraryId||this.conversationId))
        }.layoutWeight(1).width('100%').align(Alignment.TopStart)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  private templateDescription():string{
    if(!this.libraryId&&this.components.length){return `${this.templates.length} 种文风 · 可多选搭配`}
    const profile=this.templates[this.templateIndex]
    return profile?`${this.templates.length} 种文风 · ${profile.name}`:`${this.templates.length} 种文风 · ${this.plan||this.sample?'当前为自定义方案':'点击选择'}`
  }
  private dirty():void{
    this.templateIndex=writingStyleTemplateIndex(new WritingStyleProfile(this.name,this.plan))
    this.status='有未保存修改'
  }
  private applyTemplate():void{
    const profile=this.templates[this.templateIndex];if(!profile){return}
    if(this.libraryId){this.name=profile.name;this.plan=profile.plan;this.components=[];this.styleEnabled=true}
    else{this.applySelection('template:'+profile.name,profile)}
    this.previewOpen=false;this.dirty()
  }
  private currentProfile():WritingStyleProfile{
    const profile=new WritingStyleProfile(this.name,this.plan,this.sample,this.libraryId?false:this.styleEnabled)
    profile.components=copyWritingStyleComponents(this.components);return profile
  }
  private hasComponent(id:string):boolean{return this.components.some((item)=>item.id===id)}
  private applySelection(id:string,choice:WritingStyleProfile):void{
    const profile=selectWritingStyle(this.currentProfile(),id,choice);this.components=profile.components;this.styleEnabled=profile.enabled;this.dirty()
  }
  private removeComponent(id:string):void{
    this.components=this.components.filter((item)=>item.id!==id)
    if(!this.components.length&&!this.plan.trim()&&!this.sample.trim()){this.styleEnabled=false}
    if(this.editingComponent===id){this.editingComponent=''};this.dirty()
  }
  private updateComponent(id:string,value:string,isSample:boolean):void{
    const current=this.components.find((item)=>item.id===id)
    if(!current){return}
    const plan=isSample?current.plan:value,sample=isSample?value:current.sample
    if(current.plan===plan&&current.sample===sample){return}
    this.components=this.components.map((item)=>item.id===id?new WritingStyleComponent(item.id,item.name,plan,sample):item);this.dirty()
  }
  private componentText(id:string,isSample:boolean):string{
    const item=this.components.find((part)=>part.id===id);return item?(isSample?item.sample:item.plan):''
  }
  private previewText(markdown:boolean=false):string{
    const parts:string[]=[]
    if(this.plan||this.sample){parts.push((this.components.length&&this.name?(markdown?'### ':'')+this.name+'\n':'')+[this.plan,this.sample].filter((text)=>Boolean(text)).join('\n\n'))}
    for(const item of this.components){parts.push((markdown?'### ':'')+(item.name||'未命名文风')+'\n'+[item.plan,item.sample].filter((text)=>Boolean(text)).join('\n\n'))}
    return parts.join('\n\n')
  }
  private async load():Promise<void>{
    const version=++this.loadVersion;this.loading=true;const owner=this.store??new ConversationStore(getContext(this));this.store=owner
    try{
      const styles=await this.repository(owner),profile=await styles.get(this.libraryId||this.conversationId)
      const items=await(await owner.getWritingStyleLibrary()).listLibrary()
      const legacy=!this.libraryId&&(await styles.study(this.conversationId)).sourceId.length>0
      if(version!==this.loadVersion){return}
      const snapshot=JSON.stringify(profile)
      if(snapshot!==this.savedSnapshot){this.name=profile.name;this.plan=profile.plan;this.sample=profile.sample;this.components=copyWritingStyleComponents(profile.components);this.editingComponent='';this.styleEnabled=profile.enabled;this.templateIndex=writingStyleTemplateIndex(profile);this.status=''}
      this.savedSnapshot=snapshot;this.savedLabel=writingStyleLabel(profile);this.libraryItems=items;this.legacySource=legacy
    }catch(_){if(version===this.loadVersion){this.status='读取失败，请返回设置后重试'}}finally{if(version===this.loadVersion){this.loading=false}}
  }
  private async save():Promise<void>{
    const owner=this.store;if(!owner||this.loading||this.saving){return};this.saving=true
    this.getUIContext().getFocusController().clearFocus()
    try{const profile=this.currentProfile();if(this.libraryId){profile.name=profile.name.trim()||'未命名文风'};await(await this.repository(owner)).save(this.libraryId||this.conversationId,profile)
      this.name=profile.name
      this.savedSnapshot=JSON.stringify(profile);this.savedLabel=writingStyleLabel(profile);this.status=this.libraryId?'已保存到全局文风库':'已保存，下一轮生效'}
    catch(error){this.status=error instanceof Error?error.message:'保存失败，草稿保留'}finally{this.saving=false}
  }
  private async clear():Promise<void>{
    const owner=this.store;if(!owner||this.loading||this.saving){return};this.saving=true
    try{const styles=await this.repository(owner);await styles.clear(this.libraryId||this.conversationId);const profile=await styles.get(this.libraryId||this.conversationId);this.savedSnapshot=JSON.stringify(profile)
      this.name=profile.name;this.plan='';this.sample='';this.components=[];this.editingComponent='';this.styleEnabled=false;this.templateIndex=-1;this.savedLabel='未启用';this.status=this.libraryId?'已清空方案内容':'已清除本会话文风'}
    catch(error){this.status=error instanceof Error?error.message:'清除失败'}finally{this.saving=false}
  }
  private async repository(owner:ConversationStore):Promise<WritingStyleStore>{return this.libraryId?await owner.getWritingStyleLibrary():await owner.getWritingStyle()}
  private async chooseLibrary(id:string):Promise<void>{
    if(!this.store||this.saving){return};this.saving=true
    try{if(this.hasComponent('library:'+id)){this.removeComponent('library:'+id)}else{const profile=await(await this.store.getWritingStyleLibrary()).get(id);this.applySelection('library:'+id,profile)}}
    catch(error){this.status=error instanceof Error?error.message:'选用失败'}finally{this.saving=false}
  }
  private async promote():Promise<void>{
    if(!this.store||this.saving){return};this.saving=true
    try{const profile=this.currentProfile();profile.enabled=false;const id=await(await this.store.getWritingStyle()).promoteToLibrary(this.conversationId,profile);await router.pushUrl({url:'pages/WritingStylePage',params:{libraryId:id}})}
    catch(error){this.status=error instanceof Error?error.message:'另存失败'}finally{this.saving=false}
  }
  private async openStudy():Promise<void>{
    await this.save();if(!this.status.startsWith('已保存')){return};await router.pushUrl({url:'pages/WritingStyleStudyPage',params:{libraryId:this.libraryId}})
  }
  private async exportPlan():Promise<void>{
    if(this.saving){return};this.saving=true
    try{if(await saveWritingStyleDocument(getContext(this),this.currentProfile())){this.status='文风方案已导出'}}
    catch(error){this.status=error instanceof Error?error.message:'导出失败'}finally{this.saving=false}
  }
  private async deleteStyle():Promise<void>{
    if(!this.store||this.saving){return};this.saving=true
    try{await(await this.store.getWritingStyleLibrary()).deleteLibrary(this.libraryId);router.back()}
    catch(error){this.status=error instanceof Error?error.message:'删除失败'}finally{this.saving=false}
  }
}
