import { relationalStore } from '@kit.ArkData'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { proseMemoryEligible } from './ProseMemoryPolicy'
import { RAW_HISTORY_MESSAGES } from './ProseHistoryWindow'

class OrganizedHistorySource {
  id:number;length:number
  end:number=0
  complete:boolean=false
  invalid:boolean=false
  indexed:boolean=false
  constructor(id:number,length:number){this.id=id;this.length=length}
}

/** Completion alone is not enough: all source segments must be current,
 * contiguous, pending-free and contain indexed information. No text is summarized. */
export async function organizedHistoryMessagesIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,validEvidence:string):Promise<number[]>{
  const sources:OrganizedHistorySource[]=[]
  const rows=await tx.querySql(`SELECT m.id,m.content FROM messages m
    JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
    WHERE m.conversation_id=? AND m.is_error=0 AND m.content=v.content AND m.role=v.role AND m.timestamp=v.timestamp
    ORDER BY m.id DESC LIMIT ?`,[token.conversationId,RAW_HISTORY_MESSAGES])
  try{if(rows.goToFirstRow()){do{sources.push(new OrganizedHistorySource(rows.getLong(0),rows.getString(1).length))}while(rows.goToNextRow())}}finally{rows.close()}
  if(!sources.length){return []}
  const turns=await tx.querySql(`SELECT t.message_id,t.segment_start,t.segment_end,t.is_complete,t.mode,
    EXISTS(SELECT 1 FROM auto_memory_pending_changes p WHERE p.turn_id=t.id),
    EXISTS(SELECT 1 FROM auto_memory_changes c WHERE c.turn_id=t.id),COALESCE(LENGTH(t.payload_json)>0,0)
    FROM auto_memory_turns t WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validEvidence}
    AND t.message_id IN(SELECT value FROM json_each(?)) ORDER BY t.message_id,t.segment_start,t.id`,
    [token.conversationId,token.storyId,JSON.stringify(sources.map((source)=>source.id))])
  try{if(turns.goToFirstRow()){do{
    const source=sources.find((item)=>item.id===turns.getLong(0))!
    const start=turns.getLong(1),end=turns.getLong(2),complete=turns.getLong(3)===1
    if(source.complete||start!==source.end||end<=start||end>source.length||complete!==(end===source.length)||
      turns.getString(4)==='uncertain'||turns.getLong(5)!==0||turns.getLong(7)===0) {source.invalid=true}
    source.end=end;source.complete=complete;source.indexed=source.indexed||turns.getLong(6)!==0
  }while(turns.goToNextRow())}}finally{turns.close()}
  return sources.filter((source)=>!source.invalid&&source.indexed&&source.complete&&source.end===source.length)
    .map((source)=>source.id).sort((a,b)=>a-b)
}

/** Processing progress and unresolved data are separate; neither implies complete current state. */
export class AutomaticMemoryCoverage {
  unprocessedCount:number=0
  pendingChangeCount:number=0
  pendingSourceCount:number=0
  firstGapMessage:number=0
  firstGapOffset:number=0
  configurationGap:boolean=false
}

export async function automaticMemoryCoverageIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,validEvidence:string):Promise<AutomaticMemoryCoverage>{
  const result=new AutomaticMemoryCoverage()
  const rows=await tx.querySql(`WITH gaps AS (
    SELECT m.id AS message_id,COALESCE((SELECT MAX(part.segment_end) FROM auto_memory_turns part
      WHERE part.conversation_id=m.conversation_id AND part.message_id=m.id AND part.revision=v.revision AND part.status='active'),0) AS source_start,
      1 AS unprocessed,0 AS pending_items
    FROM messages m JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
    WHERE m.conversation_id=? AND m.is_error=0 AND ${proseMemoryEligible('m')} AND NOT EXISTS
      (SELECT 1 FROM auto_memory_turns t WHERE t.conversation_id=m.conversation_id AND t.message_id=m.id
        AND t.revision=v.revision AND t.status='active' AND t.is_complete=1)
    UNION ALL
    SELECT -1,0,1,0 FROM conversations owner WHERE owner.id=? AND owner.story_id=? AND owner.deleted_at=0
      AND (TRIM(owner.setup)!='' OR TRIM(owner.opening)!='')
      AND NOT EXISTS(SELECT 1 FROM auto_memory_configuration cfg JOIN auto_memory_turns t
        ON t.conversation_id=cfg.conversation_id AND t.message_id=-cfg.id AND t.status='active' AND t.is_complete=1
        WHERE cfg.conversation_id=owner.id AND cfg.story_id=owner.story_id AND cfg.status='active'
          AND cfg.setup=owner.setup AND cfg.opening=owner.opening AND cfg.persona_type=owner.persona_type
          AND cfg.persona_character_id=owner.persona_character_id AND cfg.persona_name=owner.persona_name)
    UNION ALL
    SELECT t.message_id,t.segment_start,0,COUNT(*) FROM auto_memory_pending_changes p JOIN auto_memory_turns t ON t.id=p.turn_id
    WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validEvidence} GROUP BY t.id)
    SELECT COALESCE(SUM(unprocessed),0),COALESCE(SUM(pending_items),0),
      COUNT(DISTINCT CASE WHEN pending_items>0 THEN message_id END),COALESCE(MAX(message_id<0),0),
      COALESCE((SELECT message_id FROM gaps WHERE message_id>0 ORDER BY message_id,source_start LIMIT 1),0),
      COALESCE((SELECT source_start FROM gaps WHERE message_id>0 ORDER BY message_id,source_start LIMIT 1),0) FROM gaps`,
    [token.conversationId,token.conversationId,token.storyId,token.conversationId,token.storyId])
  try{if(rows.goToFirstRow()){
    result.unprocessedCount=rows.getLong(0);result.pendingChangeCount=rows.getLong(1);result.pendingSourceCount=rows.getLong(2)
    result.configurationGap=rows.getLong(3)===1;result.firstGapMessage=rows.getLong(4);result.firstGapOffset=rows.getLong(5)
  }}finally{rows.close()}
  return result
}
