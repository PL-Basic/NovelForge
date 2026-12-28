import { ChatMessage } from '../model/ChatMessage'
import { KnowledgeQueryResult } from '../model/KnowledgeQuery'

/** Request-only projection. No persistent summary, hidden conversation or model call. */
export class KnowledgeHistoryReference {
  id:number
  role:string
  content:string
  agentName?:string
  agentSlot?:number
  constructor(message:ChatMessage){
    this.id=message.id;this.role=message.role;this.content=message.content
    if(message.agentName){this.agentName=message.agentName}
    if(message.agentSlot>=0){this.agentSlot=message.agentSlot}
  }
}

export function knowledgeHistoryReferences(history:ChatMessage[],inputId:number,current:string):KnowledgeHistoryReference[]{
  return history.filter((message)=>!message.isError &&
    !(message.id===inputId&&message.role==='user'&&message.content===current))
    .map((message)=>new KnowledgeHistoryReference(message))
}

class KnowledgeDeliveryGroup {
  key:string
  fragments:string[]=[]
  complete:KnowledgeQueryResult|undefined
  constructor(key:string){this.key=key}
}

/** Reassemble ONLY fully delivered results. Partial sources retain their original
 * fragments and restrictions; an unseen prefix/suffix is never added to a request. */
export class KnowledgeContextCompaction {
  private groups:KnowledgeDeliveryGroup[]=[]
  add(key:string,fragment:string,complete?:KnowledgeQueryResult):void{
    let group=this.groups.find((item)=>item.key===key)
    if(group===undefined){group=new KnowledgeDeliveryGroup(key);this.groups.push(group)}
    if(group.complete!==undefined){return}
    if(complete!==undefined){group.complete=complete;group.fragments=[]}
    else{group.fragments.push(fragment)}
  }
  text():string{
    const rows:string[]=[]
    for(const group of this.groups){
      if(group.complete!==undefined){rows.push(JSON.stringify({result:group.complete}))}
      else{rows.push(...group.fragments)}
    }
    return rows.join('\n')
  }
}
