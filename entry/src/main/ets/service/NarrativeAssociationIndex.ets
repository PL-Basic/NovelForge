import { relationalStore } from '@kit.ArkData'
import { AutoMemoryTurn, AutoMemoryChange, AutoMemoryCurrentState, NarrativeTurnMode } from '../model/AutomaticNarrativeMemory'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { ragTerms } from './RagStore'
import { worldbookReferenceReplySql } from './WorldbookMemoryScope'
import { AutomaticMemoryCoverage } from './AutomaticMemoryCoverage'

export class AssociationFrame {
  recallQuery:string|undefined=undefined
  current: string = ''
  lastKnown: string = ''
  history: string = ''
  directory: string = ''
  states: AutoMemoryCurrentState[] = []
  evidenceMessages: number[] = []
  requestedEventMessages: number[] = []
  cursor: number = 0
  records: AssociationRecord[] = []
}
export class NarrativeTimePoint {
  id: number = 0
  label: string = ''
  messageId: number = 0
  mode: string = ''
  parents: number[] = []
}
export class AssociationRecord {
  basis: string = 'explicit'
  targetId: number = 0
  facet: string = ''
  id: number = 0
  subject: number = 0
  name: string = ''
  attribute: string = ''
  value: string = ''
  quote: string = ''
  message: number = 0
  revision: number = 0
  node: number = 0
  label: string = ''
  mode: string = ''
  knower: number = 0
  current: boolean = false
  lastKnown: boolean = false
  sourceEnd: number = 0
  confirmedLater: boolean = false
  validBefore: number = 0
}
export class PendingMemoryRecord {
  id: number = 0
  messageId: number = 0
  ordinal: number = 0
  reason: string = ''
  raw: string = ''
}
export class AssociationSnapshot {
  pendingChanges: PendingMemoryRecord[] = []
  pendingChangeCount: number = 0
  frame: AssociationFrame = new AssociationFrame()
  nodes: NarrativeTimePoint[] = []
  cursor: number = 0
  pendingCount: number = 0
  more: boolean = false
}

/** Saved SQL facts remain usable even when an old response envelope is damaged. */
function storedTurn(raw:string,messageId:number,mode:string,quote:string):AutoMemoryTurn{
  const turn=new AutoMemoryTurn();turn.messageId=messageId;turn.timeQuote=quote
  turn.mode=['advance','recall','forecast','question','correction','uncertain'].includes(mode)?mode as NarrativeTurnMode:'uncertain'
  try{const parsed=JSON.parse(raw) as AutoMemoryTurn
    if(parsed!==null&&Array.isArray(parsed.changes)){
      turn.changes=parsed.changes.filter((c:AutoMemoryChange)=>c!==null&&Number.isSafeInteger(c.subjectId)&&typeof c.attribute==='string'&&typeof c.value==='string'&&typeof c.quote==='string')
      const time=parsed.time
      if(time!==undefined&&time!==null&&Number.isSafeInteger(time.nodeId)&&time.nodeId>=0&&['at','after','before','unplaced'].includes(time.relation)&&typeof time.label==='string'){turn.time=time}
    }
  }catch(_){ }
  return turn
}

interface StoredEditorialIndex {
  subject_id:number;attribute:string;value:string;quote:string;knower_id:number;temporal_mode:string;node:number;links:number[]
}

/** 原文仍在messages/auto_memory_changes；这些表只存可重建的关联和故事时点索引。 */
export async function ensureAssociationSchemaIn(tx: relationalStore.Transaction): Promise<void> {
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_time_nodes(id INTEGER PRIMARY KEY AUTOINCREMENT,
    conversation_id TEXT NOT NULL,story_id TEXT NOT NULL,source_turn_id INTEGER NOT NULL UNIQUE,label TEXT NOT NULL,placement TEXT NOT NULL)`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_time_nodes_scope ON narrative_time_nodes(conversation_id,story_id,id)')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_time_terms(node_id INTEGER NOT NULL,term TEXT NOT NULL,PRIMARY KEY(node_id,term))`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_time_terms_lookup ON narrative_time_terms(term,node_id)')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_time_edges(before_id INTEGER NOT NULL,after_id INTEGER NOT NULL,
    PRIMARY KEY(before_id,after_id))`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_time_edges_after ON narrative_time_edges(after_id,before_id)')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_turn_time(turn_id INTEGER PRIMARY KEY,node_id INTEGER NOT NULL,moves_cursor INTEGER NOT NULL)`)
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_change_time(change_id INTEGER PRIMARY KEY,node_id INTEGER NOT NULL)`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_change_time_node ON narrative_change_time(node_id,change_id)')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_change_links(change_id INTEGER NOT NULL,object_id INTEGER NOT NULL,
    relation TEXT NOT NULL,PRIMARY KEY(change_id,object_id,relation))`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_change_links_object ON narrative_change_links(object_id,change_id)')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_change_terms(change_id INTEGER NOT NULL,term TEXT NOT NULL,
    PRIMARY KEY(change_id,term))`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_change_terms_lookup ON narrative_change_terms(term,change_id)')
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS association_change_delete AFTER DELETE ON auto_memory_changes BEGIN
    DELETE FROM narrative_change_time WHERE change_id=OLD.id; DELETE FROM narrative_change_links WHERE change_id=OLD.id;
    DELETE FROM narrative_change_terms WHERE change_id=OLD.id; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS association_turn_delete AFTER DELETE ON auto_memory_turns BEGIN
    DELETE FROM narrative_time_edges WHERE before_id IN(SELECT id FROM narrative_time_nodes WHERE source_turn_id=OLD.id)
      OR after_id IN(SELECT id FROM narrative_time_nodes WHERE source_turn_id=OLD.id);
    DELETE FROM narrative_turn_time WHERE turn_id=OLD.id;
    DELETE FROM narrative_time_terms WHERE node_id IN(SELECT id FROM narrative_time_nodes WHERE source_turn_id=OLD.id);
    DELETE FROM narrative_time_nodes WHERE source_turn_id=OLD.id; END`)
}

/** 节点仅沿有证据的先后边相连。消息写入顺序与故事顺序分别保存，回忆/假设不移动游玩指针。 */
export class NarrativeAssociationIndex {
  private async cursorIn(tx: relationalStore.Transaction, token: NarrativeBranchToken): Promise<number> {
    const rows=await tx.querySql(`SELECT tt.node_id FROM narrative_turn_time tt JOIN auto_memory_turns t ON t.id=tt.turn_id
      JOIN narrative_time_nodes n ON n.id=tt.node_id JOIN auto_memory_turns origin ON origin.id=n.source_turn_id
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND origin.status='active' AND tt.moves_cursor=1
      AND NOT ${worldbookReferenceReplySql('t')} AND NOT ${worldbookReferenceReplySql('origin')}
      ORDER BY t.message_id DESC,t.id DESC LIMIT 1`,[token.conversationId,token.storyId])
    try{return rows.goToFirstRow()?rows.getLong(0):0}finally{rows.close()}
  }

  async nodeIdsIn(tx: relationalStore.Transaction, token: NarrativeBranchToken): Promise<number[]> {
    const rows=await tx.querySql(`SELECT n.id FROM narrative_time_nodes n JOIN auto_memory_turns t ON t.id=n.source_turn_id
      WHERE n.conversation_id=? AND n.story_id=? AND t.status='active' AND NOT ${worldbookReferenceReplySql('t')}`,[token.conversationId,token.storyId])
    const ids:number[]=[];try{if(rows.goToFirstRow()){do{ids.push(rows.getLong(0))}while(rows.goToNextRow())}}finally{rows.close()};return ids
  }

  async indexTurnIn(tx: relationalStore.Transaction, token: NarrativeBranchToken, turnId: number, turn: AutoMemoryTurn, repair:boolean=false, preserve:boolean=false): Promise<void> {
    const existing=await tx.querySql('SELECT node_id FROM narrative_turn_time WHERE turn_id=?',[turnId])
    try{if(existing.goToFirstRow()&&!repair){return}}finally{existing.close()}
    let cursor=await this.cursorIn(tx,token);let owned=0
    if(repair){
      const prior=await tx.querySql(`SELECT tt.node_id FROM narrative_turn_time tt JOIN auto_memory_turns t ON t.id=tt.turn_id
        JOIN auto_memory_turns current ON current.id=? WHERE t.conversation_id=? AND t.status='active' AND tt.moves_cursor=1
        AND (t.message_id<current.message_id OR(t.message_id=current.message_id AND t.segment_start<current.segment_start))
        AND NOT ${worldbookReferenceReplySql('t')} ORDER BY t.message_id DESC,t.segment_start DESC LIMIT 1`,[turnId,token.conversationId])
      try{cursor=prior.goToFirstRow()?prior.getLong(0):0}finally{prior.close()}
      const node=await tx.querySql('SELECT id FROM narrative_time_nodes WHERE source_turn_id=?',[turnId])
      try{if(node.goToFirstRow()){owned=node.getLong(0)}}finally{node.close()}
      await tx.execute('DELETE FROM narrative_turn_time WHERE turn_id=?',[turnId])
      if(owned&&!preserve){await tx.execute('DELETE FROM narrative_time_edges WHERE after_id=?',[owned])}
    }
    const reference=await tx.querySql(`SELECT t.id FROM auto_memory_turns t WHERE t.id=? AND ${worldbookReferenceReplySql('t')}`,[turnId])
    let isReference=false;try{isReference=reference.goToFirstRow()}finally{reference.close()}
    if(isReference){await tx.insert('narrative_turn_time',{turn_id:turnId,node_id:cursor,moves_cursor:0});return}
    const moving=turn.mode==='advance'||turn.mode==='correction'
    const time=turn.time
    let node=0
    if(time!==undefined&&time.nodeId>0&&time.relation==='at'){node=time.nodeId}
    else if(time===undefined&&cursor>0&&(turn.mode==='correction'||(!moving&&turn.changes.length===0))){node=cursor}
    else {
      let label=time?.label||turn.timeQuote||turn.changes[0]?.quote.substring(0,120)||''
      if(!label){const evidence=await tx.querySql(`SELECT m.content,t.segment_start FROM auto_memory_turns t JOIN messages m ON m.id=t.message_id
        AND m.conversation_id=t.conversation_id WHERE t.id=?`,[turnId]);try{if(evidence.goToFirstRow()){label=evidence.getString(0).substring(evidence.getLong(1),evidence.getLong(1)+120)}}finally{evidence.close()}}
      if(owned){node=owned;if(!preserve){await tx.execute('UPDATE narrative_time_nodes SET label=?,placement=? WHERE id=?',[label,time?.relation??(moving?'sequence':'unplaced'),owned])}}
      else{node=await tx.insert('narrative_time_nodes',{conversation_id:token.conversationId,story_id:token.storyId,source_turn_id:turnId,
        label:label,
        placement:time?.relation??(moving?'sequence':'unplaced')})}
      // nodeId=0 denotes a new event, not the absence of its preceding event.
      // An advancing new event still follows the current cursor when relation is after.
      const target=time!==undefined&&time.nodeId>0?time.nodeId:(moving?cursor:0)
      const relation=time?.relation??(moving?'after':'unplaced')
      if(!(owned&&preserve)){
        if(target>0&&target!==node&&relation==='after'){await tx.execute('INSERT OR IGNORE INTO narrative_time_edges(before_id,after_id) VALUES(?,?)',[target,node])}
        if(target>0&&target!==node&&relation==='before'){await tx.execute('INSERT OR IGNORE INTO narrative_time_edges(before_id,after_id) VALUES(?,?)',[node,target])}
      }
    }
    await tx.insert('narrative_turn_time',{turn_id:turnId,node_id:node,moves_cursor:moving?1:0})
    const source=await tx.querySql(`SELECT m.content,t.segment_start,t.segment_end,n.label FROM auto_memory_turns t JOIN messages m ON m.id=t.message_id AND m.conversation_id=t.conversation_id
      JOIN narrative_time_nodes n ON n.source_turn_id=t.id WHERE t.id=?`,[turnId])
    try{if(source.goToFirstRow()){const text=source.getString(0);const end=source.getLong(2)
      for(const term of ragTerms(`${source.getString(3)} ${text.substring(source.getLong(1),end>0?end:text.length)}`).keys()){
      await tx.execute('INSERT OR IGNORE INTO narrative_time_terms(node_id,term) VALUES(?,?)',[node,term])
    }}}finally{source.close()}
    await this.indexChangesIn(tx,token,turnId,turn,node,preserve)
  }

  private async indexChangesIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,turnId:number,turn:AutoMemoryTurn,node:number,rebuild:boolean=false):Promise<number>{
    const objects=await tx.querySql(`SELECT id,canonical_name,aliases FROM story_objects WHERE story_id=? AND id IN
      (SELECT subject_id FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id WHERE t.conversation_id=? AND t.status='active')`,[token.storyId,token.conversationId])
    const names=new Map<number,string[]>()
    try{if(objects.goToFirstRow()){do{names.set(objects.getLong(0),[objects.getString(1),...objects.getString(2).split(/[,，、;；\n|]/)].filter((n:string)=>n.trim().length>1).map((n:string)=>n.trim()))}while(objects.goToNextRow())}}finally{objects.close()}
    const objectIds=new Set<number>([0,...Array.from(names.keys())])
    if(rebuild){const allowed=await tx.querySql(`SELECT o.id FROM story_objects o WHERE o.story_id=? AND NOT EXISTS
      (SELECT 1 FROM narrative_cast_identities b WHERE b.object_id=o.id AND b.conversation_id<>?)`,[token.storyId,token.conversationId])
      try{if(allowed.goToFirstRow()){do{objectIds.add(allowed.getLong(0))}while(allowed.goToNextRow())}}finally{allowed.close()}}
    const nodeIds=new Set<number>(rebuild?[0,...await this.nodeIdsIn(tx,token)]:[])
    const changes=await tx.querySql('SELECT id,subject_id,attribute,value,quote,knower_id,temporal_mode,target_id FROM auto_memory_changes WHERE turn_id=? ORDER BY id',[turnId])
    const consumed=new Set<number>();let count=0
    try{if(changes.goToFirstRow()){do{
      const id=changes.getLong(0)
      const retained=await tx.querySql('SELECT 1 FROM narrative_change_time WHERE change_id=?',[id]);let indexed=false
      try{indexed=retained.goToFirstRow()}finally{retained.close()}
      // Match evidence, not row position: manual inserts and partially rebuilt
      // indexes must not shift another fact's time or related-object metadata.
      const match=turn.changes.findIndex((c:AutoMemoryChange,i:number)=>!consumed.has(i)&&c.subjectId===changes.getLong(1)&&c.attribute===changes.getString(2)&&
        c.value===changes.getString(3)&&c.quote===changes.getString(4)&&(c.knowerId??0)===changes.getLong(5)&&c.mode===changes.getString(6))
      if(match>=0){consumed.add(match)}
      if(indexed&&!rebuild){continue}
      const change=match>=0?turn.changes[match]:undefined;const mode=changes.getString(6)
      let editorial:StoredEditorialIndex|undefined
      if(rebuild){const edits=await tx.querySql(`SELECT after_json FROM memory_manual_edits WHERE scope='play' AND owner=? AND record_id=? AND undone=0 AND after_json<>'' ORDER BY id DESC LIMIT 1`,[token.conversationId,id])
        try{if(edits.goToFirstRow()){try{const data=JSON.parse(edits.getString(0)) as StoredEditorialIndex
          if(data!==null&&data.subject_id===changes.getLong(1)&&data.attribute===changes.getString(2)&&data.value===changes.getString(3)&&data.quote===changes.getString(4)&&
            data.knower_id===changes.getLong(5)&&data.temporal_mode===mode){editorial=data}
        }catch(_){ }}}finally{edits.close()}
      }
      // 没有落点的旧事/预测保持未定位，不偷用“现在”的时点。
      const effective=editorial?.node??change?.effectiveNodeId??((mode==='current'||turn.time!==undefined)?node:0)
      if(!indexed){await tx.insert('narrative_change_time',{change_id:id,node_id:!rebuild||nodeIds.has(effective)?effective:0})}
      const links=new Set<number>([changes.getLong(1),...(Array.isArray(change?.relatedIds)?change!.relatedIds!:[]),...(Array.isArray(editorial?.links)?editorial!.links:[])])
      if(changes.getLong(5)>0){links.add(changes.getLong(5))}
      if(changes.getLong(7)>0){links.add(changes.getLong(7))}
      names.forEach((aliases:string[],objectId:number)=>{if(aliases.some((name:string)=>changes.getString(4).includes(name))){links.add(objectId)}})
      const related=/^(?:关系|经历|事件)\/(\d+)(?:\/|$)/.exec(changes.getString(2));if(related!==null&&names.has(Number(related[1]))){links.add(Number(related[1]))}
      for(const objectId of links){if(!rebuild||objectIds.has(objectId)){await tx.execute('INSERT OR IGNORE INTO narrative_change_links(change_id,object_id,relation) VALUES(?,?,?)',[id,objectId,objectId===changes.getLong(1)?'subject':'related'])}}
      if(rebuild){await tx.execute('DELETE FROM narrative_change_terms WHERE change_id=?',[id])}
      const labels=Array.isArray(change?.relatedLabels)?change!.relatedLabels!.join(' '):''
      for(const term of ragTerms(`${changes.getString(2)} ${changes.getString(3)} ${changes.getString(4)} ${labels}`).keys()){
        await tx.execute('INSERT OR IGNORE INTO narrative_change_terms(change_id,term) VALUES(?,?)',[id,term])
      }
      count++
    }while(changes.goToNextRow())}}finally{changes.close()}
    return count
  }

  /** User-invoked, no model request. Keep facts, provenance, node IDs and cursor. */
  async rebuildIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,validEvidence:string):Promise<number>{
    const rows=await tx.querySql(`SELECT t.id FROM auto_memory_turns t
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validEvidence} ORDER BY t.message_id,t.segment_start,t.id`,[token.conversationId,token.storyId])
    const ids:number[]=[]
    try{if(rows.goToFirstRow()){do{ids.push(rows.getLong(0))}while(rows.goToNextRow())}}finally{rows.close()}
    const nodeIds=new Set<number>([0,...await this.nodeIdsIn(tx,token)]);let count=0
    for(const id of ids){
      const source=await tx.querySql(`SELECT t.message_id,t.mode,t.time_quote,t.payload_json,COALESCE(tt.node_id,0),tt.turn_id,
        COALESCE(m.content,cfg.content,''),t.segment_start,t.segment_end FROM auto_memory_turns t
        LEFT JOIN narrative_turn_time tt ON tt.turn_id=t.id LEFT JOIN messages m ON m.id=t.message_id AND m.conversation_id=t.conversation_id
        LEFT JOIN auto_memory_configuration cfg ON cfg.id=-t.message_id AND cfg.conversation_id=t.conversation_id WHERE t.id=?`,[id])
      let turn=new AutoMemoryTurn();let node=0;let missing=false;let text=''
      try{if(source.goToFirstRow()){
        turn=storedTurn(source.getString(3),source.getLong(0),source.getString(1),source.getString(2));node=source.getLong(4);missing=source.isColumnNull(5)
        const original=source.getString(6);text=original.substring(source.getLong(7),source.getLong(8)>0?source.getLong(8):original.length)
      }}finally{source.close()}
      if(turn.time!==undefined&&!nodeIds.has(turn.time.nodeId)){turn.time=undefined}
      if(missing){
        await this.indexTurnIn(tx,token,id,turn,true,true)
        const current=await tx.querySql('SELECT node_id FROM narrative_turn_time WHERE turn_id=?',[id])
        try{if(current.goToFirstRow()){node=current.getLong(0);nodeIds.add(node)}}finally{current.close()}
      }
      count+=await this.indexChangesIn(tx,token,id,turn,node,true)
      const owned=await tx.querySql('SELECT id,label FROM narrative_time_nodes WHERE source_turn_id=? AND conversation_id=?',[id,token.conversationId])
      try{if(owned.goToFirstRow()){
        const node=owned.getLong(0);await tx.execute('DELETE FROM narrative_time_terms WHERE node_id=?',[node])
        for(const term of ragTerms(`${owned.getString(1)} ${text}`).keys()){await tx.execute('INSERT INTO narrative_time_terms(node_id,term) VALUES(?,?)',[node,term])}
      }}finally{owned.close()}
    }
    await this.repairNewEventEdgesIn(tx,token)
    return count
  }

  /** 老数据原文不动，按保存的结构化证据建索引；旧节点只标记sequence，不伪称已解析日历。 */
  async synchronizeIn(tx: relationalStore.Transaction, token: NarrativeBranchToken): Promise<void> {
    const rows=await tx.querySql(`SELECT t.id,t.message_id,t.mode,t.time_quote,t.payload_json FROM auto_memory_turns t
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND NOT EXISTS
      (SELECT 1 FROM narrative_turn_time tt WHERE tt.turn_id=t.id) ORDER BY t.message_id,t.id`,[token.conversationId,token.storyId])
    const ids:number[]=[];const turns:AutoMemoryTurn[]=[]
    try{if(rows.goToFirstRow()){do{
      const turn=storedTurn(rows.getString(4),rows.getLong(1),rows.getString(2),rows.getString(3))
      ids.push(rows.getLong(0));turns.push(turn)
    }while(rows.goToNextRow())}}finally{rows.close()}
    for(let i=0;i<ids.length;i++){await this.indexTurnIn(tx,token,ids[i],turns[i],true,true)}
    await this.repairNewEventEdgesIn(tx,token)
  }

  /** Repair only derived edges omitted by the old nodeId=0 interpretation; preserve evidence and node IDs. */
  private async repairNewEventEdgesIn(tx:relationalStore.Transaction,token:NarrativeBranchToken):Promise<void>{
    const rows=await tx.querySql(`SELECT n.id,t.id,t.message_id,t.payload_json FROM narrative_time_nodes n
      JOIN auto_memory_turns t ON t.id=n.source_turn_id JOIN narrative_turn_time tt ON tt.turn_id=t.id
      WHERE n.conversation_id=? AND n.story_id=? AND t.status='active' AND tt.moves_cursor=1 AND NOT ${worldbookReferenceReplySql('t')}
      AND n.placement IN('after','sequence') AND NOT EXISTS(SELECT 1 FROM narrative_time_edges edge WHERE edge.after_id=n.id)
      ORDER BY t.message_id,t.id`,[token.conversationId,token.storyId])
    const nodes:number[]=[];const turns:number[]=[];const messages:number[]=[]
    try{if(rows.goToFirstRow()){do{
      if(!rows.getString(3)){continue}
      const turn=storedTurn(rows.getString(3),rows.getLong(2),'advance','')
      if((turn.time===undefined||(turn.time.nodeId===0&&turn.time.relation==='after'))&&(turn.mode==='advance'||turn.mode==='correction')){
        nodes.push(rows.getLong(0));turns.push(rows.getLong(1));messages.push(rows.getLong(2))
      }
    }while(rows.goToNextRow())}}finally{rows.close()}
    for(let i=0;i<nodes.length;i++){
      const previous=await tx.querySql(`SELECT tt.node_id FROM narrative_turn_time tt
        JOIN auto_memory_turns t ON t.id=tt.turn_id JOIN narrative_time_nodes n ON n.id=tt.node_id
        JOIN auto_memory_turns origin ON origin.id=n.source_turn_id WHERE t.conversation_id=? AND t.story_id=?
        AND t.status='active' AND origin.status='active' AND tt.moves_cursor=1
        AND NOT ${worldbookReferenceReplySql('t')} AND NOT ${worldbookReferenceReplySql('origin')}
        AND (t.message_id<? OR (t.message_id=? AND t.id<?)) ORDER BY t.message_id DESC,t.id DESC LIMIT 1`,
        [token.conversationId,token.storyId,messages[i],messages[i],turns[i]])
      try{if(previous.goToFirstRow()&&previous.getLong(0)!==nodes[i]){
        await tx.execute('INSERT OR IGNORE INTO narrative_time_edges(before_id,after_id) VALUES(?,?)',[previous.getLong(0),nodes[i]])
      }}finally{previous.close()}
    }
  }

  async compileIn(tx: relationalStore.Transaction,token: NarrativeBranchToken,query: string,actorId: number|null,narrator: boolean,
    playerIdentity: string,validEvidence: string,asOfNode: number=0,coverage?:AutomaticMemoryCoverage,turnScoped:boolean=false,readOnly:boolean=false): Promise<AssociationFrame> {
    if(!readOnly){await this.synchronizeIn(tx,token)}
    const frame=new AssociationFrame();frame.cursor=asOfNode||await this.cursorIn(tx,token)
    const terms=Array.from(ragTerms(query).keys())
    const selected=new Set<number>()
    // 稳定身份与历史姓名/别名都能召回对象；不按最近N轮截断对象目录。
    const objects=await tx.querySql(`SELECT DISTINCT o.id FROM story_objects o WHERE o.story_id=? AND o.id IN
      (SELECT link.object_id FROM narrative_change_links link JOIN auto_memory_changes c ON c.id=link.change_id
        JOIN auto_memory_turns t ON t.id=c.turn_id WHERE t.conversation_id=? AND t.status='active' AND ${validEvidence}) AND
      (INSTR(?,o.canonical_name)>0 OR EXISTS(SELECT 1 FROM narrative_change_links l JOIN auto_memory_changes c ON c.id=l.change_id
        JOIN auto_memory_turns t ON t.id=c.turn_id WHERE l.object_id=o.id AND t.conversation_id=? AND t.status='active'
        AND ${validEvidence} AND c.attribute IN('姓名','别名') AND INSTR(?,c.value)>0))`,[token.storyId,token.conversationId,query,token.conversationId,query])
    try{if(objects.goToFirstRow()){do{selected.add(objects.getLong(0))}while(objects.goToNextRow())}}finally{objects.close()}
    const aliases=await tx.querySql(`SELECT DISTINCT o.id,o.aliases FROM story_objects o JOIN narrative_change_links l ON l.object_id=o.id
      JOIN auto_memory_changes c ON c.id=l.change_id JOIN auto_memory_turns t ON t.id=c.turn_id
      WHERE o.story_id=? AND t.conversation_id=? AND t.status='active' AND ${validEvidence} AND o.aliases!=''`,[token.storyId,token.conversationId])
    try{if(aliases.goToFirstRow()){do{if(aliases.getString(1).split(/[,，、;；\n|]/).some((name:string)=>name.trim().length>1&&query.includes(name.trim()))){selected.add(aliases.getLong(0))}}while(aliases.goToNextRow())}}finally{aliases.close()}
    // 对“继续”沿用最后实际节点涉及对象；不能依靠窗口保住远期设定。
    const focus=await tx.querySql(`WITH RECURSIVE earlier(id) AS(SELECT ? UNION SELECT e.before_id FROM narrative_time_edges e JOIN earlier ON e.after_id=earlier.id)
      SELECT DISTINCT l.object_id FROM narrative_change_links l JOIN narrative_change_time ct ON ct.change_id=l.change_id
      JOIN auto_memory_changes c ON c.id=l.change_id JOIN auto_memory_turns t ON t.id=c.turn_id
      WHERE ct.node_id IN(SELECT tt.node_id FROM narrative_turn_time tt JOIN auto_memory_turns focus ON focus.id=tt.turn_id
        WHERE focus.conversation_id=? AND focus.status='active' AND tt.moves_cursor=1 AND NOT ${worldbookReferenceReplySql('focus')} AND tt.node_id IN(SELECT id FROM earlier)
        AND EXISTS(SELECT 1 FROM narrative_change_time linked WHERE linked.node_id=tt.node_id)
        ORDER BY focus.message_id DESC,focus.id DESC LIMIT ?)
      AND t.conversation_id=? AND t.status='active' AND ${validEvidence}`,[frame.cursor,token.conversationId,turnScoped?2:1,token.conversationId])
    try{if(focus.goToFirstRow()){do{selected.add(focus.getLong(0))}while(focus.goToNextRow())}}finally{focus.close()}
    // 生死等不可丢失的后果独立保留，不能靠最近场景恰好再次提及才能记住。
    const consequences=await tx.querySql(`SELECT DISTINCT c.subject_id FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validEvidence} AND
      ?=0 AND (c.attribute LIKE '%生死%' OR c.attribute LIKE '%存亡%' OR c.value IN('死亡','已死','被杀','身亡'))`,[token.conversationId,token.storyId,turnScoped?1:0])
    try{if(consequences.goToFirstRow()){do{selected.add(consequences.getLong(0))}while(consequences.goToNextRow())}}finally{consequences.close()}
    const objectIds=Array.from(selected)
    const objectMatch=objectIds.length?`EXISTS(SELECT 1 FROM narrative_change_links l WHERE l.change_id=c.id AND l.object_id IN(${objectIds.map(()=>'?').join(',')}))`:'0'
    const termMatch=`EXISTS(SELECT 1 FROM narrative_change_terms term WHERE term.change_id=c.id AND term.term IN(SELECT value FROM json_each(?)))`
    // A related participant or search term may match only an old version.
    // Complete that attribute's versions before projecting story time; otherwise
    // a newer value without the old participant/keyword silently disappears.
    const rows=await tx.querySql(`WITH matched_keys AS (
      SELECT DISTINCT c.subject_id,c.attribute,c.knower_id FROM auto_memory_changes c
      JOIN auto_memory_turns t ON t.id=c.turn_id JOIN narrative_change_time ct ON ct.change_id=c.id
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validEvidence}
      AND (${objectMatch} OR ${termMatch} OR ct.node_id=?))
      SELECT c.id,c.subject_id,COALESCE(o.canonical_name,'当前玩家本人'),c.attribute,c.value,c.quote,
      t.message_id,t.revision,ct.node_id,COALESCE(n.label,''),c.temporal_mode,c.knower_id,
      EXISTS(SELECT 1 FROM narrative_facts confirmed WHERE confirmed.conversation_id=t.conversation_id AND confirmed.story_id=t.story_id
        AND confirmed.branch_id=? AND confirmed.subject_id=c.subject_id AND confirmed.predicate=c.attribute
        AND confirmed.kind IN('branch','override') AND confirmed.confirmed=1 AND confirmed.status='active'
        AND ? IS NOT NULL AND confirmed.valid_from<=? AND confirmed.evidence_message_id>=t.message_id),
      CASE WHEN json_valid(t.payload_json) THEN CASE WHEN json_extract(t.payload_json,'$.time.relation')='before'
        THEN COALESCE(json_extract(t.payload_json,'$.time.nodeId'),0) ELSE 0 END ELSE 0 END,c.basis,c.target_id,c.facet,c.end_offset
      FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id JOIN narrative_change_time ct ON ct.change_id=c.id
      LEFT JOIN narrative_time_nodes n ON n.id=ct.node_id LEFT JOIN story_objects o ON o.id=c.subject_id AND o.story_id=t.story_id
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validEvidence}
      AND (o.id IS NOT NULL OR(c.subject_id=0 AND c.player_signature=?))
      AND (?=1 OR c.knower_id=? OR(c.knower_id=0 AND(c.subject_id=? OR EXISTS
        (SELECT 1 FROM narrative_message_audience a WHERE a.conversation_id=t.conversation_id AND a.message_id=t.message_id
          AND a.revision=t.revision AND a.knower_id=? AND a.status='active' AND a.acquired_at IS NOT NULL AND ? IS NOT NULL AND a.acquired_at<=?))))
      AND EXISTS(SELECT 1 FROM matched_keys matched WHERE matched.subject_id=c.subject_id
        AND matched.attribute=c.attribute AND matched.knower_id=c.knower_id) ORDER BY t.message_id,c.id`,
      [token.conversationId,token.storyId,...objectIds,JSON.stringify(terms),frame.cursor,token.branchId,token.storyTime,token.storyTime,
        token.conversationId,token.storyId,playerIdentity,narrator?1:0,actorId??-1,actorId??-1,actorId??-1,token.storyTime,token.storyTime])
    const records:AssociationRecord[]=[]
    try{if(rows.goToFirstRow()){do{const r=new AssociationRecord();r.id=rows.getLong(0);r.subject=rows.getLong(1);r.name=rows.getString(2);r.attribute=rows.getString(3);
      r.value=rows.getString(4);r.quote=rows.getString(5);r.message=rows.getLong(6);r.revision=rows.getLong(7);r.node=rows.getLong(8);r.label=rows.getString(9);
      r.mode=rows.getString(10);r.knower=rows.getLong(11);r.confirmedLater=rows.getLong(12)===1;r.validBefore=rows.getLong(13);
      r.basis=rows.getString(14);r.targetId=rows.isColumnNull(15)?0:rows.getLong(15);r.facet=rows.getString(16);r.sourceEnd=rows.getLong(17);records.push(r)
    }while(rows.goToNextRow())}}finally{rows.close()}
    const edges=await tx.querySql(`SELECT e.before_id,e.after_id FROM narrative_time_edges e JOIN narrative_time_nodes a ON a.id=e.before_id
      JOIN narrative_time_nodes b ON b.id=e.after_id JOIN auto_memory_turns ta ON ta.id=a.source_turn_id JOIN auto_memory_turns tb ON tb.id=b.source_turn_id
      WHERE a.conversation_id=? AND b.conversation_id=? AND ta.status='active' AND tb.status='active'`,[token.conversationId,token.conversationId])
    const parents=new Map<number,number[]>()
    try{if(edges.goToFirstRow()){do{const child=edges.getLong(1);const list=parents.get(child)??[];list.push(edges.getLong(0));parents.set(child,list)}while(edges.goToNextRow())}}finally{edges.close()}
    const ancestors=(node:number):Set<number>=>{
      const result=new Set<number>();const pending=[node];while(pending.length){const next=pending.pop()!;if(next<=0||result.has(next)){continue};result.add(next);pending.push(...(parents.get(next)??[]))};return result
    }
    const visible=ancestors(frame.cursor)
    const grouped=new Map<string,Map<number,AssociationRecord>>()
    for(const r of records){
      // 预言/计划/未定位回忆永不覆盖当前；明确挂到旧节点的已发生事实可参与该时点的投影。
      if(!visible.has(r.node)||!['current','past'].includes(r.mode)||r.confirmedLater){continue}
      // "Before event X" supplies an upper time bound, not an indefinitely
      // continuing current state. The original record remains available at its past point.
      if(r.mode==='past'&&r.validBefore>0&&visible.has(r.validBefore)){continue}
      const key=JSON.stringify([r.subject,r.attribute,r.knower]);const versions=grouped.get(key)??new Map<number,AssociationRecord>()
      versions.set(r.node,r);grouped.set(key,versions)
    }
    // 从当前节点反向找每条路径最近的版本；不为每个历史节点缓存全部祖先，避免长会话平方级内存。
    grouped.forEach((versions:Map<number,AssociationRecord>)=>{
      const seen=new Set<number>();const frontier=new Set<number>();const pending=[frame.cursor]
      while(pending.length){const node=pending.pop()!;if(seen.has(node)){continue};seen.add(node)
        if(versions.has(node)){frontier.add(node)}else{pending.push(...(parents.get(node)??[]))}}
      const dominated=new Set<number>();const older:number[]=[];frontier.forEach((node:number)=>older.push(...(parents.get(node)??[])))
      while(older.length){const node=older.pop()!;if(dominated.has(node)){continue};dominated.add(node);older.push(...(parents.get(node)??[]))}
      frontier.forEach((node:number)=>{if(!dominated.has(node)){versions.get(node)!.current=true}})
    })
    // This boundary concerns unverified source coverage, not a new story-time position.
    // Keep older facts available as last-known evidence; do not present them as freshly confirmed current state.
    if(asOfNode===0&&coverage!==undefined){
      for(const r of records){
        // An unresolved initial setup is a baseline gap, not a later event
        // that could have changed already verified gameplay facts.
        r.lastKnown=r.current&&(coverage.firstGapMessage>0&&
          (r.message<coverage.firstGapMessage||r.message===coverage.firstGapMessage&&r.sourceEnd<=coverage.firstGapOffset))
        if(r.lastKnown){r.current=false}
      }
    }
    // A person's name selects their identity, not their entire life archive.
    // Inspection/organizing still sees all saved versions; turn delivery reads
    // baseline state and only the history actually mentioned in this turn.
    let detailQuery=query
    if(turnScoped){
      for(const name of Array.from(new Set<string>(records.map((r)=>r.name))).sort((a,b)=>b.length-a.length)){
        if(name.length>1){detailQuery=detailQuery.split(name).join(' ')}
      }
      const knownAliases=await tx.querySql(`SELECT DISTINCT o.aliases FROM story_objects o JOIN narrative_change_links l ON l.object_id=o.id
        JOIN auto_memory_changes c ON c.id=l.change_id JOIN auto_memory_turns t ON t.id=c.turn_id
        WHERE o.story_id=? AND t.conversation_id=? AND t.status='active' AND ${validEvidence} AND o.aliases!=''`,[token.storyId,token.conversationId])
      try{if(knownAliases.goToFirstRow()){do{for(const name of knownAliases.getString(0).split(/[,，、;；\n|]/)){
        if(name.trim().length>1){detailQuery=detailQuery.split(name.trim()).join(' ')}
      }}while(knownAliases.goToNextRow())}}finally{knownAliases.close()}
    }
    const detailTerms=turnScoped?Array.from(ragTerms(detailQuery).keys()).filter((term)=>!['推进','剧情','接着','然后','现在','下去','发展'].includes(term)):terms
    if(turnScoped){frame.recallQuery=detailTerms.join(' ')}
    const relevance=(r:AssociationRecord):number=>detailTerms.reduce((score:number,term:string)=>score+(`${r.attribute} ${r.value} ${r.quote}`.includes(term)?1:0),0)
    const baseline=(r:AssociationRecord):boolean=>/^(?:名称|姓名|别名|性格|修为|境界|形态|身份|位置|状态|生死|存亡|目标|动机|立场|情绪|外貌|年龄|性别|原作阅读)(?:\/|$)/.test(r.attribute) ||
      (/^关系(?:\/|$)/.test(r.attribute)&&r.targetId>0&&selected.has(r.targetId))
    const needed=(r:AssociationRecord):boolean=>!turnScoped||r.node===frame.cursor||relevance(r)>0||baseline(r)
    const historical=records.filter((r:AssociationRecord)=>!r.current&&(narrator||visible.has(r.node))&&(!turnScoped||relevance(r)>0))
      .sort((a:AssociationRecord,b:AssociationRecord)=>relevance(b)-relevance(a)||b.message-a.message)
    const recalled=new Set<number>(historical.slice(0,24).map((r:AssociationRecord)=>r.id))
    const current:string[]=[];const lastKnown:string[]=[];const history:string[]=[];const directory=new Map<number,string>();const evidence=new Set<number>()
    for(const r of records){
      if(!narrator&&!visible.has(r.node)){continue}
      if(!r.current&&!r.lastKnown&&!recalled.has(r.id)){continue}
      if(!needed(r)){continue}
      const scope=r.lastKnown?'last-known':r.current?'current':r.mode==='future'?'future':r.mode==='past'||visible.has(r.node)?'past':'unplaced'
      const line=JSON.stringify({objectId:r.subject,name:r.name,attribute:r.attribute,value:r.value,knowerId:r.knower,basis:r.basis,targetId:r.targetId||undefined,facet:r.facet||undefined,
        timeNodeId:r.node,timeLabel:turnScoped?undefined:(narrator?r.label:''),temporalMode:scope,timePlacement:visible.has(r.node)?'at-or-before-current':'unplaced',beforeTimeNodeId:r.validBefore||undefined,
        messageId:r.message,revision:r.revision,quote:narrator?r.quote:'',origin:turnScoped?undefined:'当前游玩分支；记录顺序与故事时间分别保存'})
      if(r.current){current.push(line);const state=new AutoMemoryCurrentState();state.subjectId=r.subject;state.attribute=r.attribute;state.value=r.value;state.knowerId=r.knower;state.messageId=r.message;state.revision=r.revision;state.basis=r.basis;frame.states.push(state)}
      else if(r.lastKnown){lastKnown.push(line)}else{history.push(line)}
      // A baseline field already carries its exact value and quotation. It
      // must not pull every full source message into the selector every turn.
      if(r.message>0&&(!turnScoped||relevance(r)>0)){evidence.add(r.message)}
      if(r.node>0&&narrator){directory.set(r.node,r.label)}
    }
    // 事件本身即使没有属性变更也有检索标记，跨轮次命中后回取当次原文。
    if(narrator){
      const eventTerms=JSON.stringify(turnScoped?detailTerms:terms)
      const eventTermMatch=`OR EXISTS(SELECT 1 FROM narrative_time_terms term WHERE term.node_id=n.id AND term.term IN(SELECT value FROM json_each(?)))`
      const score=`(SELECT COUNT(*) FROM narrative_time_terms term WHERE term.node_id=n.id AND term.term IN(SELECT value FROM json_each(?)))`
      const nodes=await tx.querySql(`SELECT n.id,n.label,t.message_id FROM narrative_time_nodes n JOIN auto_memory_turns t ON t.id=n.source_turn_id
        WHERE n.conversation_id=? AND n.story_id=? AND t.status='active' AND ${validEvidence} AND
        (n.id=? OR (n.label<>'' AND INSTR(?,n.label)>0) ${eventTermMatch})
        ORDER BY CASE WHEN n.label<>'' AND INSTR(?,n.label)>0 THEN 0 WHEN n.id=? THEN 1 ELSE 2 END,
        (${score}) DESC,n.id DESC LIMIT 32`,
        [token.conversationId,token.storyId,frame.cursor,query,eventTerms,query,frame.cursor,eventTerms])
      try{if(nodes.goToFirstRow()){do{
        const label=nodes.getString(1).trim(),message=nodes.getLong(2)
        directory.set(nodes.getLong(0),label)
        if(message>0){
          evidence.add(message)
          // Processing a source successfully does not mean its event label
          // contains all facts. An explicit label reference needs the source
          // even when the selector omits it. Generic continuation and a shared
          // word alone must not request every previous scene.
          if(turnScoped&&query.includes(label)&&Array.from(ragTerms(label).keys()).some((term)=>detailTerms.includes(term))){
            frame.requestedEventMessages.push(message)
          }
        }
      }while(nodes.goToNextRow())}}finally{nodes.close()}
    }
    frame.current=`游玩时间节点=${frame.cursor||'未定位'}；属性按故事先后关系投影，记录日期与消息序号不等于故事时间。同一属性若有不可比较的多个值，保留分歧，不擅自定为最新。\n${current.join('\n')}`
    frame.lastKnown=lastKnown.join('\n')
    frame.history=history.join('\n')+(historical.length>24?'\n还有历史版本保存在关联索引中；本次按相关性召回，不表示未列出的经历不存在。':'');frame.evidenceMessages=Array.from(evidence)
    frame.records=records.filter((r:AssociationRecord)=>narrator||visible.has(r.node))
    const points:NarrativeTimePoint[]=[];directory.forEach((label:string,id:number)=>{const point=new NarrativeTimePoint();point.id=id;point.label=label;points.push(point)})
    frame.directory=JSON.stringify(points)
    return frame
  }

  async inspectIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,query:string,playerIdentity:string,validEvidence:string,
    asOfNode:number=0,beforeId:number=0,coverage?:AutomaticMemoryCoverage):Promise<AssociationSnapshot>{
    const result=new AssociationSnapshot()
    if(asOfNode>0){const ids=await this.nodeIdsIn(tx,token);if(!ids.includes(asOfNode)){throw new Error('该故事时点已失效或不属于本游玩线')}}
    result.frame=await this.compileIn(tx,token,query,null,true,playerIdentity,validEvidence,asOfNode,coverage)
    result.cursor=await this.cursorIn(tx,token)
    const nodes=await tx.querySql(`SELECT n.id,n.label,t.message_id,t.mode FROM narrative_time_nodes n JOIN auto_memory_turns t ON t.id=n.source_turn_id
      WHERE n.conversation_id=? AND n.story_id=? AND t.status='active' AND ${validEvidence} AND (?=0 OR n.id<?)
      AND EXISTS(SELECT 1 FROM narrative_turn_time visible WHERE visible.node_id=n.id)
      ORDER BY n.id DESC LIMIT 41`,[token.conversationId,token.storyId,beforeId,beforeId])
    try{if(nodes.goToFirstRow()){do{const point=new NarrativeTimePoint();point.id=nodes.getLong(0);point.label=nodes.getString(1);point.messageId=nodes.getLong(2);point.mode=nodes.getString(3);result.nodes.push(point)}while(nodes.goToNextRow())}}finally{nodes.close()}
    result.more=result.nodes.length>40;result.nodes=result.nodes.slice(0,40)
    for(const point of result.nodes){const parents=await tx.querySql('SELECT before_id FROM narrative_time_edges WHERE after_id=?',[point.id]);try{if(parents.goToFirstRow()){do{point.parents.push(parents.getLong(0))}while(parents.goToNextRow())}}finally{parents.close()}}
    return result
  }
}
