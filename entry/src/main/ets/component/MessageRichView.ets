import { MessageRenderBlock,renderPlainText } from '../model/MessageRendering'
import { MessageBubblePresentation,MessageChoice,buildMessageBubble,compactStatusRows,bubbleDisplayText } from '../model/MessageBubble'
import { MarkdownView } from './MarkdownView'
import { AppTheme } from './AppTheme'

@Component
export struct MessageRichView {
  @Prop @Watch('refresh') content:string=''
  @Prop messageKey:string='preview'
  @Prop busy:boolean=false
  @Prop showSystemPanel:boolean=true
  onChooseOption:(value:string)=>void=()=>{}
  @State presentation:MessageBubblePresentation=new MessageBubblePresentation()
  @State systemExpanded:boolean=false
  @State optionsExpanded:boolean=false
  aboutToAppear():void {this.refresh()}
  private refresh():void {
    try{this.presentation=buildMessageBubble(this.content)}catch(_){
      const fallback=new MessageBubblePresentation();const body=new MessageRenderBlock();body.id='fallback'
      body.text=bubbleDisplayText(this.content);fallback.body=[body];this.presentation=fallback
    }
    this.systemExpanded=false;this.optionsExpanded=false
  }
  @Builder
  sectionHeader(title:string,kind:string){
    Button({type:ButtonType.Normal}){
      Row({space:6}){
        Text((kind==='system'?this.systemExpanded:this.optionsExpanded)?'▾':'▸').fontSize(13).fontColor(AppTheme.accent)
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).layoutWeight(1)
        Text((kind==='system'?this.systemExpanded:this.optionsExpanded)?'收起':'展开').fontSize(11).fontColor(AppTheme.muted)
          .id(`messageFooterState_${this.messageKey}_${kind}`)
      }.width('100%').padding({left:8,right:8,top:9,bottom:9})
    }.id(`messageFooter_${this.messageKey}_${kind}`).width('100%').borderRadius(0)
      .backgroundColor(Color.Transparent).accessibilityText(`${title}，点击${(kind==='system'?this.systemExpanded:this.optionsExpanded)?'收起':'展开'}`)
      .onClick(()=>{if(kind==='system'){this.systemExpanded=!this.systemExpanded}else{this.optionsExpanded=!this.optionsExpanded}})
  }
  build(){
    Column({space:4}){
      ForEach(this.presentation.body,(block:MessageRenderBlock)=>{
        MessageRichBlock({block:block,messageKey:this.messageKey})
      },(block:MessageRenderBlock)=>block.id)
      if(this.showSystemPanel&&this.presentation.system.length>0){
        Column({space:0}){
          this.sectionHeader('系统面板','system')
          if(this.systemExpanded){
            Column({space:5}){
              ForEach(this.presentation.system,(block:MessageRenderBlock)=>{
                MessageRichBlock({block:block,messageKey:this.messageKey,compact:true})
              },(block:MessageRenderBlock)=>block.id)
            }.id(`messageFooterBody_${this.messageKey}_system`).width('100%').padding({left:8,right:8,bottom:8})
              .alignItems(HorizontalAlign.Start)
          }
        }.width('100%').margin({top:6}).border({width:{top:0.5},color:AppTheme.line})
      }
      if(this.presentation.choices.length>0 || this.presentation.optionNotes.length>0){
        Column({space:0}){
          this.sectionHeader('选项','options')
          if(this.optionsExpanded){
            Column({space:5}){
              ForEach(this.presentation.choices,(choice:MessageChoice,index:number)=>{
                Button({type:ButtonType.Normal}){
                  Row({space:6}){
                    Text(choice.label+'.').fontSize(13).fontColor(AppTheme.accent).width(20).alignSelf(ItemAlign.Start)
                    Text(choice.text).fontSize(14).fontColor(AppTheme.ink).lineHeight(21).layoutWeight(1)
                  }.width('100%').alignItems(VerticalAlign.Top).padding({left:8,right:8,top:8,bottom:8})
                }.id(`messageChoice_${this.messageKey}_${index}`).width('100%').borderRadius(0)
                  .backgroundColor(AppTheme.surfaceMuted).enabled(!this.busy)
                  .accessibilityText(`填入输入框：${choice.text}`).onClick(()=>{this.onChooseOption(choice.text)})
              },(choice:MessageChoice,index:number)=>`${index}_${choice.label}`)
              if(this.presentation.optionNotes.length>0){MarkdownView({content:bubbleDisplayText(this.presentation.optionNotes)})}
            }.id(`messageFooterBody_${this.messageKey}_options`).width('100%').padding({left:8,right:8,bottom:8})
          }
        }.width('100%').border({width:{top:0.5},color:AppTheme.line})
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
struct MessageRichBlock {
  @Prop @Watch('refresh') block:MessageRenderBlock=new MessageRenderBlock()
  @Prop messageKey:string='preview'
  @Prop compact:boolean=false
  @State expanded:boolean=false
  aboutToAppear():void {this.refresh()}
  private refresh():void {this.expanded=this.block.open}
  build(){
    if(this.block.kind==='panel'){
      Column({space:this.compact?3:0}){
        if(this.compact){
          Text(bubbleDisplayText(this.block.title)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink).width('100%').margin({top:3})
        }else{
          Button({type:ButtonType.Normal}){
            Row({space:6}){
              Text(this.expanded?'▾':'▸').fontSize(14).fontColor(AppTheme.accent)
              Text(bubbleDisplayText(this.block.title)).fontSize(14).fontColor(AppTheme.ink).layoutWeight(1)
            }.width('100%').padding(8)
          }.id(`messagePanel_${this.messageKey}_${this.block.id}`).width('100%').borderRadius(0)
            .backgroundColor(AppTheme.surfaceMuted).onClick(()=>{this.expanded=!this.expanded})
        }
        if(this.compact || this.expanded){
          Column({space:this.compact?3:6}){
            ForEach(this.block.children,(child:MessageRenderBlock)=>{
              MessageRichBlock({block:child,messageKey:this.messageKey,compact:this.compact})
            },(child:MessageRenderBlock)=>child.id)
          }.id(`messagePanelBody_${this.messageKey}_${this.block.id}`).width('100%')
            .padding(this.compact?0:8).alignItems(HorizontalAlign.Start)
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }else if(this.block.kind==='table' && this.compact && this.block.rows[0].length===2){
      Column({space:2}){
        ForEach(compactStatusRows(this.block.rows),(line:string,index:number)=>{
          Text(line).fontSize(13).fontColor(AppTheme.ink).lineHeight(20).width('100%')
        },(line:string,index:number)=>`${index}_${line}`)
      }.id(`messageTable_${this.messageKey}_${this.block.id}`).width('100%').alignItems(HorizontalAlign.Start)
    }else if(this.block.kind==='table' && this.compact && /^(人物|姓名|角色)$/.test(renderPlainText(this.block.rows[0][0]))){
      Column({space:5}){
        ForEach(this.block.rows.slice(1),(row:string[],index:number)=>{
          Column({space:2}){
            Text(bubbleDisplayText(renderPlainText(row[0]))).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.ink)
            Text(row.slice(1).map((cell:string,i:number)=>`${bubbleDisplayText(renderPlainText(this.block.rows[0][i+1]??''))}：${bubbleDisplayText(renderPlainText(cell))}`).join(' · '))
              .fontSize(13).fontColor(AppTheme.ink).lineHeight(20).width('100%')
          }.width('100%').alignItems(HorizontalAlign.Start)
        },(row:string[],index:number)=>`${index}_${row.join('|')}`)
      }.id(`messageTable_${this.messageKey}_${this.block.id}`).width('100%').alignItems(HorizontalAlign.Start)
    }else if(this.block.kind==='table'){
      Scroll(){
        Column({space:0}){
          ForEach(this.block.rows,(row:string[],rowIndex:number)=>{
            Row({space:8}){
              ForEach(row,(cell:string,cellIndex:number)=>{
                Text(bubbleDisplayText(renderPlainText(cell))).fontSize(rowIndex===0?13:14).fontColor(rowIndex===0?AppTheme.muted:AppTheme.ink)
                  .layoutWeight(1).lineHeight(22).padding({top:6,bottom:6})
              },(cell:string,cellIndex:number)=>`${cellIndex}_${cell}`)
            }.width('100%').alignItems(VerticalAlign.Top).border({width:{bottom:0.5},color:AppTheme.line})
          },(row:string[],rowIndex:number)=>`${rowIndex}_${row.join('|')}`)
        }.width(this.block.rows[0].length>3?this.block.rows[0].length*112:'100%')
      }.id(`messageTable_${this.messageKey}_${this.block.id}`).width('100%').scrollable(ScrollDirection.Horizontal)
    }else{
      MarkdownView({content:bubbleDisplayText(this.block.text)})
    }
  }
}
