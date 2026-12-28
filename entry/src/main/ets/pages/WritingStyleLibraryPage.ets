import { router } from '@kit.ArkUI'
import { AppTheme } from '../component/AppTheme'
import { PageHeader } from '../component/PageHeader'
import { WorkspaceRow } from '../component/WorkspaceRow'
import { ConversationStore } from '../service/ConversationStore'
import { importWritingStyleDocument } from '../service/WritingStyleStudySource'
import { WritingStyleLibraryItem } from '../model/WritingStyleLibrary'
import { WritingStyleTemplate,writingStyleTemplates } from '../model/WritingStyleProfile'

@Entry
@Component
struct WritingStyleLibraryPage {
  @State rows:WritingStyleLibraryItem[]=[]
  @State loaded:boolean=false
  @State busy:boolean=false
  @State presetsOpen:boolean=false
  @State status:string=''
  private owner:ConversationStore|undefined
  private visible:boolean=true
  private operation:Promise<void>|undefined
  private readonly presets:WritingStyleTemplate[]=writingStyleTemplates()
  onPageShow():void{this.visible=true;const pending=this.operation;this.operation=this.loadAfter(pending)}
  private async loadAfter(pending:Promise<void>|undefined):Promise<void>{await pending;if(this.visible){await this.load()}}
  aboutToDisappear():void{this.visible=false;const owner=this.owner,pending=this.operation;this.owner=undefined;this.release(owner,pending).catch(()=>console.error('文风库关闭失败'))}
  private async release(owner:ConversationStore|undefined,pending:Promise<void>|undefined):Promise<void>{await pending;await owner?.close()}
  build(){
    Column(){
      PageHeader({title:'文风库',back:true,onBack:()=>router.back(),action:'新增',actionId:'writingLibraryNew',disabled:this.busy||!this.loaded,onAction:()=>{this.operation=this.create()}})
      if(this.status){Text(this.status).id('writingLibraryStatus').fontSize(13).lineHeight(21).fontColor(AppTheme.accent).width('100%').padding({left:20,right:20,bottom:8})}
      if(!this.loaded){LoadingProgress().layoutWeight(1)}
      else{
        Scroll(){
          Column({space:8}){
            WorkspaceRow({title:'导入文风方案',controlId:'writingLibraryImport',disabled:this.busy,onOpen:()=>{this.operation=this.importPlan()}})
            Text('我的文风').fontSize(20).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').padding({top:20,bottom:8})
            if(!this.rows.length){Text('暂无文风').id('writingLibraryEmpty').fontSize(14).lineHeight(24).fontColor(AppTheme.muted).width('100%')}
            ForEach(this.rows,(item:WritingStyleLibraryItem)=>{
              WorkspaceRow({title:item.name,detail:item.ready?`${item.characters} 字符的写作方案`:'尚未添加方案',controlId:'writingLibraryItem_'+item.id,disabled:this.busy,
                onOpen:()=>router.pushUrl({url:'pages/WritingStylePage',params:{libraryId:item.id}})})
            },(item:WritingStyleLibraryItem)=>item.id)
            WorkspaceRow({title:this.presetsOpen?'收起内置文风':'内置文风',detail:`${this.presets.length} 种写法`,controlId:'writingLibraryPresets',disabled:this.busy,onOpen:()=>this.presetsOpen=!this.presetsOpen})
            if(this.presetsOpen){
              ForEach(this.presets,(profile:WritingStyleTemplate,index:number)=>{
                WorkspaceRow({title:profile.name,detail:profile.description,controlId:'writingLibraryPreset_'+index,disabled:this.busy,onOpen:()=>{this.operation=this.copyPreset(index)}})
              },(profile:WritingStyleTemplate)=>profile.name)
            }
            WorkspaceRow({title:'会话使用的文风',controlId:'writingLibraryConversations',disabled:this.busy,onOpen:()=>router.pushUrl({url:'pages/WritingStyleConversationsPage'})})
          }.width('100%').padding({left:20,right:20,top:4,bottom:24}).alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).width('100%').align(Alignment.TopStart)
      }
    }.width('100%').height('100%').backgroundColor(AppTheme.paper)
  }
  private async load():Promise<void>{
    const owner=this.owner??new ConversationStore(getContext(this));this.owner=owner
    try{const rows=await(await owner.getWritingStyleLibrary()).listLibrary();if(this.visible){this.rows=rows}}
    catch(error){if(this.visible){this.status=error instanceof Error?error.message:'读取文风库失败'}}finally{if(this.visible){this.loaded=true}}
  }
  private async create():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true
    try{const id=await(await this.owner.getWritingStyleLibrary()).createLibrary();await router.pushUrl({url:'pages/WritingStylePage',params:{libraryId:id}})}
    catch(error){this.status=error instanceof Error?error.message:'新建失败'}finally{this.busy=false}
  }
  private async importPlan():Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true
    try{const profile=await importWritingStyleDocument(getContext(this));if(!profile){return}
      const id=await(await this.owner.getWritingStyleLibrary()).createLibrary(profile);await router.pushUrl({url:'pages/WritingStylePage',params:{libraryId:id}})
    }catch(error){this.status=error instanceof Error?error.message:'导入失败'}finally{this.busy=false}
  }
  private async copyPreset(index:number):Promise<void>{
    if(!this.owner||this.busy){return};this.busy=true
    try{const id=await(await this.owner.getWritingStyleLibrary()).createLibrary(this.presets[index]);await router.pushUrl({url:'pages/WritingStylePage',params:{libraryId:id}})}
    catch(error){this.status=error instanceof Error?error.message:'复制失败'}finally{this.busy=false}
  }
}
