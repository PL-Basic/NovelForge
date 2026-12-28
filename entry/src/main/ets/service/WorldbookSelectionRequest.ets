import { WorldbookInput, WorldHistoryTask } from '../model/WorldbookTurn'

class SelectionHistoryMessage {
  id:number=0
  role:string='user'
  content:string=''
}
class SelectionPassage {
  id:number=0
  sourceKind:string=''
  sourceKey:string=''
  messageId:number=0
  startOffset:number=0
  endOffset:number=0
  text:string|undefined=undefined
  historyMessageId:number|undefined=undefined
  selectionReason:string=''
}
export class WorldbookSelectionRequest {
  persona:string=''
  setup:string=''
  cast:string=''
  current:string=''
  controlledNames:string[]=[]
  inputId:number=0
  history:SelectionHistoryMessage[]=[]
  tasks:WorldHistoryTask[]=[]
  passages:SelectionPassage[]=[]
  scenePassageIds:number[]=[]
  branchState:string=''
  backgroundRecords:string=''
  timeNodes:string='[]'
  followCanon:boolean=false
}

/** One exact copy of recent prose on the wire. IDs still address the original
 * passages; the selector never generates a replacement summary or story. */
export function worldbookSelectionPayload(input:WorldbookInput):string {
  const wire=new WorldbookSelectionRequest()
  wire.persona=input.persona;wire.setup=input.setup;wire.cast=input.cast;wire.current=input.current
  wire.controlledNames=input.controlledNames;wire.inputId=input.inputId;wire.scenePassageIds=input.scenePassageIds
  wire.branchState=input.branchState;wire.backgroundRecords=input.backgroundRecords;wire.timeNodes=input.timeNodes;wire.followCanon=input.followCanon
  for(const message of input.history){
    if(message.id===input.inputId&&message.content===input.current){continue}
    const item=new SelectionHistoryMessage();item.id=message.id;item.role=message.role;item.content=message.content;wire.history.push(item)
  }
  wire.tasks=input.tasks.filter((task)=>task.messageId===input.inputId||wire.history.some((message)=>message.id===task.messageId))
  for(const passage of input.passages){
    const item=new SelectionPassage();item.id=passage.id;item.sourceKind=passage.sourceKind;item.sourceKey=passage.sourceKey
    item.messageId=passage.messageId;item.startOffset=passage.startOffset;item.endOffset=passage.endOffset;item.selectionReason=passage.selectionReason
    const history=input.history.find((message)=>message.id===passage.messageId&&passage.sourceKind===message.role&&
      message.content.substring(passage.startOffset,passage.endOffset)===passage.text)
    if(history!==undefined){item.historyMessageId=history.id}else{item.text=passage.text}
    wire.passages.push(item)
  }
  return JSON.stringify(wire)
}
