import { relationalStore } from '@kit.ArkData'
import { validAutoEvidence } from './AutomaticNarrativeMemory'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'
import { canonTerms } from './CanonKnowledgeStore'
import { ragTerms, rebuildConversationRagIn } from './RagStore'
import { AutoMemoryChange } from '../model/AutomaticNarrativeMemory'
import { proseMemoryEligible } from './ProseMemoryPolicy'
import { worldbookReferenceReplySql } from './WorldbookMemoryScope'
import { NarrativeAssociationIndex } from './NarrativeAssociationIndex'

export class EditorialScope {
  kind: string = 'play'
  owner: string = ''
  source: string = ''
}
export class EditorialChoice { id: number = 0; name: string = '' }
export class EditorialRecord {
  id: number = 0; subject: string = ''; attribute: string = ''; value: string = ''; basis: string = ''
  event: string = ''; quote: string = ''; snapshot: string = ''
}
export class EditorialDraft {
  attribute: string = ''; value: string = ''; basis: string = 'explicit'
  subject: number = 0; event: number = 0; until: number = 0; knower: number = 0; target: number = 0
  temporal: string = 'current'; kind: string = 'attribute'
}
export class EditorialData {
  id: number = 0; turn_id: number = 0; batch_id: number = 0; subject_id: number = 0; subject_event_id: number = 0
  links: number[] = []
  attribute: string = ''; predicate: string = ''; value: string = ''; basis: string = 'explicit'
  event_id: number = 0; until_id: number = 0; knower_id: number = 0; object_id: number = 0; target_id: number = 0
  node: number = 0; temporal_mode: string = 'current'; kind: string = 'attribute'; facet: string = ''
  player_signature:string=''
  subject_label:string='';object_label:string='';knower_label:string='';event_label:string='';until_label:string=''
  object_event_id:number=0
  quote:string='';start_offset:number=0;end_offset:number=0;read_original:number=0;read_source_id:string='';read_signature:string=''
}
export class EditorialHistory { id: number = 0; record: number = 0; label: string = ''; created: number = 0 }
export class EditorialPending extends EditorialRecord { message:number=0; reason:string=''; raw:string='' }
export class EditorialSummary { saved:number=0; pending:number=0; unprocessed:number=0; lastFailure:string='' }
export class EditorialSource { id:number=0; revision:number=0; role:string=''; text:string=''; length:number=0 }
export class EditorialRepair { messages:number=0; facts:number=0 }

const PLAY_FIELDS: string[] = ['id','turn_id','subject_id','attribute','value','quote','start_offset','end_offset','temporal_mode','knower_id','read_original','target_id','facet','basis','read_source_id','read_signature','player_signature']
const CANON_FIELDS: string[] = ['id','story_id','source_id','batch_id','subject_id','predicate','value','object_id','event_id','until_id','kind','basis','knower_id','subject_event_id','evidence_scope','subject_label','object_label','knower_label','object_event_id','event_label','until_label']

/** Explicit user edits only. Stored raw model returns, original text, and chat messages stay intact. */
export class MemoryEditorialStore {
  private db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }

  async repairIndexes(scope:EditorialScope):Promise<EditorialRepair>{
    if(scope.kind!=='play'){throw new Error('请选择需要修复检索的会话')}
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const memory=new NarrativeMemoryStore(this.db),token=await memory.readToken(tx,scope.owner)
      const result=new EditorialRepair()
      result.messages=await rebuildConversationRagIn(tx,token.storyId,token.conversationId)
      result.facts=await new NarrativeAssociationIndex().rebuildIn(tx,token,validAutoEvidence('t'))
      await memory.checkToken(tx,token)
      await tx.commit();return result
    }catch(error){await tx.rollback();throw error as Error}
  }

  /** Browse source previews only; load the complete chosen message on demand. */
  async sources(scope:EditorialScope,query:string='',offset:number=0,id:number=0):Promise<EditorialSource[]>{
    if(scope.kind!=='play'){throw new Error('请选择当前会话的聊天原文')}
    const rows=await this.db.querySql(`SELECT m.id,v.revision,m.role,${id>0?'m.content':'SUBSTR(m.content,1,180)'},LENGTH(m.content)
      FROM messages m JOIN conversations owner ON owner.id=m.conversation_id
      JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
      WHERE m.conversation_id=? AND owner.deleted_at=0 AND m.is_error=0 AND ${proseMemoryEligible('m')}
      AND NOT ${worldbookReferenceReplySql('m')} AND (?=0 OR m.id=?) AND (?='' OR INSTR(m.content,?)>0)
      ORDER BY m.id DESC LIMIT 40 OFFSET ?`,[scope.owner,id,id,query.trim(),query.trim(),Math.max(0,offset)])
    const result:EditorialSource[]=[]
    try{if(rows.goToFirstRow()){do{const source=new EditorialSource();source.id=rows.getLong(0);source.revision=rows.getLong(1)
      source.role=rows.getString(2);source.text=rows.getString(3);source.length=rows.getLong(4);result.push(source)
    }while(rows.goToNextRow())}}finally{rows.close()};return result
  }

  /** Manual facts depend on the exact message revision; no AI or existing extraction is required. */
  async createFromSource(scope:EditorialScope,source:EditorialSource,draft:EditorialDraft,quote:string):Promise<number>{
    if(scope.kind!=='play'){throw new Error('请选择当前会话的聊天原文')}
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await this.check(tx,scope)
      const rows=await tx.querySql(`SELECT m.content,owner.story_id FROM messages m JOIN conversations owner ON owner.id=m.conversation_id
        JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
        WHERE m.conversation_id=? AND m.id=? AND v.revision=? AND m.is_error=0 AND NOT ${worldbookReferenceReplySql('m')}`,
        [scope.owner,source.id,source.revision])
      let text='';let story=''
      try{if(!rows.goToFirstRow()){throw new Error('这条聊天已编辑或删除，请重新选择原文')};text=rows.getString(0);story=rows.getString(1)}finally{rows.close()}
      if(text!==source.text){throw new Error('聊天原文已变化，请重新选择')}
      if(!draft.attribute.trim()||!draft.value.trim()){throw new Error('请填写属性名称和资料内容')}
      if(!quote||!text.includes(quote)){throw new Error('引用请选择这条消息中的原文，资料内容可在上方自由填写')}
      if(!Number.isSafeInteger(draft.subject)||draft.subject<0||!['explicit','inferred','belief'].includes(draft.basis)||!['current','past','future','uncertain'].includes(draft.temporal)){
        throw new Error('请选择所属对象、资料性质和时间性质')}
      if(draft.basis==='belief'&&draft.knower===0){throw new Error('人物认知请选择对应人物')}
      const existing=await tx.querySql(`SELECT id FROM auto_memory_turns WHERE conversation_id=? AND message_id=? AND revision=? AND status='active'
        ORDER BY segment_start LIMIT 1`,[scope.owner,source.id,source.revision])
      let turn=0;try{if(existing.goToFirstRow()){turn=existing.getLong(0)}}finally{existing.close()}
      if(!turn){
        // A zero-width provenance holder is not a completed extraction. Later
        // automatic extraction adopts it while retaining the user's facts.
        const stale=await tx.querySql('SELECT id FROM auto_memory_turns WHERE conversation_id=? AND message_id=? AND revision=? AND segment_start=0',[scope.owner,source.id,source.revision])
        try{if(stale.goToFirstRow()){turn=stale.getLong(0)}}finally{stale.close()}
        if(turn){await tx.execute('DELETE FROM auto_memory_changes WHERE turn_id=?',[turn]);await tx.execute('DELETE FROM auto_memory_turns WHERE id=?',[turn])}
        turn=await tx.insert('auto_memory_turns',{conversation_id:scope.owner,story_id:story,message_id:source.id,revision:source.revision,
          mode:'question',time_quote:'',anchor_passage_id:0,status:'active',payload_json:'',segment_start:0,segment_end:0,is_complete:0,retry_requested:0})
      }
      const data=new EditorialData();data.turn_id=turn;data.subject_id=draft.subject;data.attribute=draft.attribute.trim();data.value=draft.value
      data.basis=draft.basis;data.temporal_mode=draft.temporal;data.node=draft.event;data.knower_id=draft.knower
      if(data.subject_id===0){const identity=await tx.querySql('SELECT persona_type,persona_character_id,persona_name FROM conversations WHERE id=?',[scope.owner])
        try{identity.goToFirstRow();data.player_signature=JSON.stringify([identity.getString(0),identity.getLong(1),identity.getString(2)])}finally{identity.close()}}
      await this.validateReferences(tx,scope,data)
      // Evidence is stored with tool-computed offsets, never offsets typed by the user.
      data.quote=quote;data.start_offset=text.indexOf(quote);data.end_offset=data.start_offset+quote.length
      const id=await this.write(tx,scope,0,JSON.stringify(data),true)
      const after=await this.snapshot(tx,scope,id)
      await tx.insert('memory_manual_edits',{scope:scope.kind,owner:scope.owner,source:scope.source,record_id:id,before_json:'',after_json:after,created_at:Date.now(),undone:0})
      await tx.commit();return id
    }catch(error){await tx.rollback();throw error as Error}
  }

  async summary(scope:EditorialScope):Promise<EditorialSummary>{
    const result=new EditorialSummary()
    const saved=await this.db.querySql(`SELECT COUNT(*) FROM ${this.from(scope)}`,this.args(scope))
    try{if(saved.goToFirstRow()){result.saved=saved.getLong(0)}}finally{saved.close()}
    if(scope.kind==='play'){
      const pending=await this.db.querySql(`SELECT COUNT(*) FROM auto_memory_pending_changes p JOIN auto_memory_turns t ON t.id=p.turn_id
        WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')}`,[scope.owner])
      try{if(pending.goToFirstRow()){result.pending=pending.getLong(0)}}finally{pending.close()}
      const missing=`m.conversation_id=? AND m.is_error=0 AND ${proseMemoryEligible('m')} AND NOT EXISTS
        (SELECT 1 FROM auto_memory_turns t WHERE t.conversation_id=m.conversation_id AND t.message_id=m.id
        AND t.revision=v.revision AND t.status='active' AND t.is_complete=1)`
      const unprocessed=await this.db.querySql(`SELECT COUNT(*) FROM messages m JOIN narrative_message_versions v
        ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1 WHERE ${missing}`,[scope.owner])
      try{if(unprocessed.goToFirstRow()){result.unprocessed=unprocessed.getLong(0)}}finally{unprocessed.close()}
      const configuration=await this.db.querySql(`SELECT COUNT(*) FROM conversations owner WHERE owner.id=? AND owner.deleted_at=0
        AND (TRIM(owner.setup)!='' OR TRIM(owner.opening)!='')
        AND NOT EXISTS(SELECT 1 FROM auto_memory_configuration cfg JOIN auto_memory_turns t
          ON t.conversation_id=cfg.conversation_id AND t.message_id=-cfg.id AND t.status='active' AND t.is_complete=1
          WHERE cfg.conversation_id=owner.id AND cfg.story_id=owner.story_id AND cfg.status='active'
            AND cfg.setup=owner.setup AND cfg.opening=owner.opening AND cfg.persona_type=owner.persona_type
            AND cfg.persona_character_id=owner.persona_character_id AND cfg.persona_name=owner.persona_name)`,[scope.owner])
      try{if(configuration.goToFirstRow()){result.unprocessed+=configuration.getLong(0)}}finally{configuration.close()}
      // Show only failures whose original message revisions still need work.
      // A deleted/edited message or another conversation cannot supply this status.
      const failure=await this.db.querySql(`SELECT a.diagnostic FROM auto_memory_attempts a WHERE a.conversation_id=?
        AND a.outcome IN('unavailable','invalid','partial') AND EXISTS(SELECT 1 FROM json_each(a.message_versions) pair
          JOIN messages m ON m.id=json_extract(pair.value,'$[0]')
          JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id
          AND v.is_current=1 AND v.revision=json_extract(pair.value,'$[1]') WHERE ${missing})
        ORDER BY a.id DESC LIMIT 1`,[scope.owner,scope.owner])
      try{if(failure.goToFirstRow()){result.lastFailure=failure.getString(0)}}finally{failure.close()}
    }
    return result
  }

  private async pendingIn(tx:relationalStore.Transaction,scope:EditorialScope,offset:number,id:number=0):Promise<EditorialPending[]>{
    if(scope.kind!=='play'){return []}
    const rows=await tx.querySql(`SELECT p.id,t.message_id,p.diagnostic,p.raw_json,t.id,COALESCE(tt.node_id,0),
      COALESCE(m.content,cfg.content,''),t.segment_start,t.segment_end,COALESCE(n.label,'') FROM auto_memory_pending_changes p
      JOIN auto_memory_turns t ON t.id=p.turn_id LEFT JOIN narrative_turn_time tt ON tt.turn_id=t.id LEFT JOIN narrative_time_nodes n ON n.id=tt.node_id
      LEFT JOIN messages m ON m.id=t.message_id AND m.conversation_id=t.conversation_id
      LEFT JOIN auto_memory_configuration cfg ON cfg.id=-t.message_id AND cfg.conversation_id=t.conversation_id
      WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')} AND(?=0 OR p.id=?) ORDER BY p.id LIMIT 40 OFFSET ?`,[scope.owner,id,id,offset])
    const result:EditorialPending[]=[]
    try{if(rows.goToFirstRow()){do{
      const record=new EditorialPending();record.id=rows.getLong(0);record.message=rows.getLong(1);record.reason=rows.getString(2);record.raw=rows.getString(3)
      let candidate=new AutoMemoryChange();try{const parsed=JSON.parse(record.raw) as AutoMemoryChange;if(parsed!==null&&typeof parsed.attribute==='string'){candidate=parsed}}catch(_){ }
      const text=rows.getString(6);const start=rows.getLong(7);const segment=text.substring(start,rows.getLong(8))
      const quote=typeof candidate.quote==='string'&&candidate.quote&&segment.includes(candidate.quote)?candidate.quote:segment
      record.attribute=typeof candidate.attribute==='string'?candidate.attribute:'';record.value=typeof candidate.value==='string'?candidate.value:''
      record.quote=quote;record.basis=candidate.basis??'explicit';record.event=rows.getString(9)
      record.snapshot=JSON.stringify({turn_id:rows.getLong(4),subject_id:candidate.subjectId??0,attribute:record.attribute,value:record.value,
        quote:quote,start_offset:start+segment.indexOf(quote),end_offset:start+segment.indexOf(quote)+quote.length,temporal_mode:candidate.mode??'uncertain',
        knower_id:candidate.knowerId??0,read_original:0,target_id:candidate.targetId??null,facet:candidate.facet??'',basis:record.basis,
        read_source_id:'',read_signature:'',player_signature:'',node:rows.getLong(5),links:[]})
      result.push(record)
    }while(rows.goToNextRow())}}finally{rows.close()}
    for(const record of result){const data=JSON.parse(record.snapshot) as EditorialData
      const name=await tx.querySql('SELECT canonical_name FROM story_objects WHERE id=?',[data.subject_id])
      try{record.subject=name.goToFirstRow()?name.getString(0):data.subject_id===0?'玩家':'请选择所属人物'}finally{name.close()}
    }
    return result
  }
  async pending(scope:EditorialScope,offset:number=0):Promise<EditorialPending[]>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{await this.check(tx,scope);const result=await this.pendingIn(tx,scope,offset);await tx.commit();return result}catch(error){await tx.rollback();throw error as Error}
  }
  async resolvePending(scope:EditorialScope,record:EditorialPending,draft:EditorialDraft):Promise<void>{
    if(scope.kind!=='play'){throw new Error('请选择本会话的待处理资料')}
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await this.check(tx,scope);const current=(await this.pendingIn(tx,scope,0,record.id))[0]
      if(current===undefined||current.raw!==record.raw||current.snapshot!==record.snapshot){throw new Error('这项资料或对应聊天已变化，请刷新')}
      if(!draft.attribute.trim()||!draft.value.trim()){throw new Error('请填写属性名称和资料内容')}
      if(!Number.isSafeInteger(draft.subject)||draft.subject<0||!['explicit','inferred','belief'].includes(draft.basis)||!['current','past','future','uncertain'].includes(draft.temporal)){
        throw new Error('请选择所属人物、资料性质和时间性质')}
      if(draft.basis==='belief'&&draft.knower===0){throw new Error('人物认知请选择对应人物')}
      const data=JSON.parse(current.snapshot) as EditorialData;data.subject_id=draft.subject;data.attribute=draft.attribute.trim();data.value=draft.value
      data.basis=draft.basis;data.temporal_mode=draft.temporal;data.node=draft.event;data.knower_id=draft.knower
      data.target_id=0;data.links=[]
      if(data.subject_id===0){const signature=await tx.querySql('SELECT persona_type,persona_character_id,persona_name FROM conversations WHERE id=?',[scope.owner])
        try{if(signature.goToFirstRow()){data.player_signature=JSON.stringify([signature.getString(0),signature.getLong(1),signature.getString(2)])}}finally{signature.close()}
      }
      await this.validateReferences(tx,scope,data)
      const id=await this.write(tx,scope,0,JSON.stringify(data),true);const after=await this.snapshot(tx,scope,id)
      await tx.insert('memory_manual_edits',{scope:scope.kind,owner:scope.owner,source:scope.source,record_id:id,before_json:'',after_json:after,created_at:Date.now(),undone:0})
      await tx.execute('INSERT INTO auto_memory_receptions(turn_id,raw_json,diagnostic) SELECT turn_id,raw_json,diagnostic FROM auto_memory_pending_changes WHERE id=?',[record.id])
      await tx.execute('DELETE FROM auto_memory_pending_changes WHERE id=?',[record.id]);await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }

  private async check(tx: relationalStore.Transaction, scope: EditorialScope): Promise<void> {
    if (scope.kind === 'play') { await new NarrativeMemoryStore(this.db).readToken(tx, scope.owner); return }
    if (scope.kind !== 'canon' || !scope.source) { throw new Error('缺少资料范围') }
    const rows = await tx.querySql('SELECT 1 FROM import_evidence_blocks WHERE story_id=? AND source_id=? AND is_complete=1 LIMIT 1', [scope.owner,scope.source])
    try { if (!rows.goToFirstRow()) { throw new Error('背景来源已失效') } } finally { rows.close() }
  }

  private from(scope: EditorialScope): string {
    return scope.kind === 'play' ? `auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id
      JOIN conversations owner ON owner.id=t.conversation_id LEFT JOIN story_objects s ON s.id=c.subject_id
      LEFT JOIN narrative_change_time ct ON ct.change_id=c.id LEFT JOIN narrative_time_nodes n ON n.id=ct.node_id
      WHERE t.conversation_id=? AND owner.deleted_at=0 AND owner.story_id=t.story_id AND t.status='active' AND ${validAutoEvidence('t')}` :
      `canon_facts c LEFT JOIN canon_entities s ON s.id=c.subject_id AND s.story_id=c.story_id AND s.source_id=c.source_id
      LEFT JOIN canon_events se ON se.id=c.subject_event_id AND se.story_id=c.story_id AND se.source_id=c.source_id
      LEFT JOIN canon_events n ON n.id=c.event_id AND n.story_id=c.story_id AND n.source_id=c.source_id
      WHERE c.story_id=? AND c.source_id=?`
  }
  private args(scope: EditorialScope): Array<string|number> { return scope.kind === 'play' ? [scope.owner] : [scope.owner,scope.source] }

  private async snapshot(tx: relationalStore.Transaction, scope: EditorialScope, id: number): Promise<string> {
    const fields = scope.kind === 'play' ? PLAY_FIELDS : CANON_FIELDS
    const extra = scope.kind === 'play' ? `,'node',COALESCE(ct.node_id,0),'links',json(COALESCE((SELECT json_group_array(object_id) FROM
      (SELECT DISTINCT object_id FROM narrative_change_links WHERE change_id=c.id ORDER BY object_id)),'[]'))` : `,'evidence',json(COALESCE((SELECT json_group_array(json_object('start',v.start_offset,'end',v.end_offset,'quote',v.quote))
      FROM canon_evidence v WHERE v.story_id=c.story_id AND v.source_id=c.source_id AND v.record_type='fact' AND v.record_id=c.id),'[]'))`
    const rows = await tx.querySql(`SELECT json_object(${fields.map((f: string) => `'${f}',c.${f}`).join(',')}${extra}) FROM ${this.from(scope)} AND c.id=?`, [...this.args(scope),id])
    try { return rows.goToFirstRow() ? rows.getString(0) : '' } finally { rows.close() }
  }

  async list(scope: EditorialScope, query: string = '', offset: number = 0): Promise<EditorialRecord[]> {
    const tx = await this.db.createTransaction({transactionType: relationalStore.TransactionType.IMMEDIATE})
    try {
      await this.check(tx, scope)
      const play = scope.kind === 'play'; const field = play ? 'c.attribute' : 'c.predicate'
      const name = play ? "COALESCE(s.canonical_name,'玩家')" : "COALESCE(s.name,se.title,NULLIF(c.subject_label,''),'未命名资料')"
      const quote = play ? 'c.quote' : `(SELECT group_concat(v.quote,char(10)) FROM canon_evidence v WHERE v.story_id=c.story_id AND v.source_id=c.source_id AND v.record_type='fact' AND v.record_id=c.id)`
      const rows = await tx.querySql(`SELECT c.id,${name},${field},c.value,c.basis,${play?"COALESCE(n.label,'')":"COALESCE(n.title,c.event_label,'')"},${quote}
        FROM ${this.from(scope)} AND (?='' OR instr(${name}||${field}||c.value,?)>0) ORDER BY c.id DESC LIMIT 40 OFFSET ?`,
        [...this.args(scope),query.trim(),query.trim(),Math.max(0,offset)])
      const result: EditorialRecord[] = []
      try { if (rows.goToFirstRow()) { do {
        const r = new EditorialRecord(); r.id=rows.getLong(0); r.subject=rows.getString(1); r.attribute=rows.getString(2); r.value=rows.getString(3)
        r.basis=rows.getString(4); r.event=rows.getString(5); r.quote=rows.isColumnNull(6)?'':rows.getString(6); result.push(r)
      } while (rows.goToNextRow()) } } finally { rows.close() }
      for (const r of result) { r.snapshot = await this.snapshot(tx,scope,r.id) }
      await tx.commit(); return result
    } catch (error) { await tx.rollback(); throw error as Error }
  }

  async choices(scope: EditorialScope, type: string, query: string = ''): Promise<EditorialChoice[]> {
    const args = this.args(scope)
    let sql = ''
    if (scope.kind === 'canon') {
      sql = type === 'event' ? 'SELECT id,title FROM canon_events WHERE story_id=? AND source_id=? AND instr(title,?)>0 ORDER BY id DESC LIMIT 40' :
        'SELECT id,name FROM canon_entities WHERE story_id=? AND source_id=? AND instr(name,?)>0 ORDER BY name,id LIMIT 40'
    } else if (type === 'event') {
      sql = `SELECT n.id,n.label FROM narrative_time_nodes n JOIN auto_memory_turns t ON t.id=n.source_turn_id
        WHERE n.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')} AND instr(n.label,?)>0 ORDER BY n.id DESC LIMIT 40`
    } else {
      sql = `SELECT o.id,o.canonical_name FROM story_objects o JOIN conversations owner ON owner.story_id=o.story_id
        WHERE owner.id=? AND owner.deleted_at=0 AND instr(o.canonical_name||o.aliases,?)>0
        AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities bound WHERE bound.object_id=o.id AND bound.conversation_id<>owner.id)
        AND (NOT EXISTS(SELECT 1 FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id WHERE c.subject_id=o.id)
          OR EXISTS(SELECT 1 FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id WHERE c.subject_id=o.id AND t.conversation_id=owner.id AND t.status='active')
          OR EXISTS(SELECT 1 FROM narrative_cast_identities bound WHERE bound.object_id=o.id AND bound.conversation_id=owner.id))
        ORDER BY o.canonical_name,o.id LIMIT 40`
    }
    const rows = await this.db.querySql(sql,[...args,query.trim()]); const result: EditorialChoice[]=[]
    try { if(rows.goToFirstRow()){do{const r=new EditorialChoice();r.id=rows.getLong(0);r.name=rows.getString(1);result.push(r)}while(rows.goToNextRow())} } finally { rows.close() }
    return result
  }

  private async validateReferences(tx: relationalStore.Transaction, scope: EditorialScope, data: EditorialData): Promise<void> {
    if(scope.kind==='canon'){
      const batch=await tx.querySql('SELECT id FROM canon_batches WHERE story_id=? AND source_id=? AND id=?',[scope.owner,scope.source,data.batch_id])
      try{if(!batch.goToFirstRow()){throw new Error('原整理批次已变化，请重新查看资料')}}finally{batch.close()}
      for(const id of [data.subject_id,data.object_id,data.knower_id]){if(id>0){
        const rows=await tx.querySql('SELECT id FROM canon_entities WHERE story_id=? AND source_id=? AND id=?',[scope.owner,scope.source,id])
        try{if(!rows.goToFirstRow()){throw new Error('所选对象不属于这个背景来源')}}finally{rows.close()}
      }}
      for(const id of [data.event_id,data.until_id,data.subject_event_id,data.object_event_id??0]){if(id>0){
        const rows=await tx.querySql('SELECT id FROM canon_events WHERE story_id=? AND source_id=? AND id=?',[scope.owner,scope.source,id])
        try{if(!rows.goToFirstRow()){throw new Error('所选事件不属于这个背景来源')}}finally{rows.close()}
      }}
      if(data.subject_id===0&&data.subject_event_id===0&&!data.subject_label?.trim()){throw new Error('请选择资料所属对象或事件，或保留原文中的主体描述')}
    }else{
      const turn=await tx.querySql(`SELECT t.id FROM auto_memory_turns t JOIN conversations owner ON owner.id=t.conversation_id
        WHERE t.conversation_id=? AND t.id=? AND t.status='active' AND owner.story_id=t.story_id AND owner.deleted_at=0 AND ${validAutoEvidence('t')}`,[scope.owner,data.turn_id])
      try{if(!turn.goToFirstRow()){throw new Error('对应聊天已编辑或删除，这次修改已不可恢复')}}finally{turn.close()}
      for(const id of [data.subject_id,data.target_id,data.knower_id]){if(id>0){
        const rows=await tx.querySql(`SELECT o.id FROM story_objects o JOIN conversations owner ON owner.story_id=o.story_id
          WHERE owner.id=? AND o.id=? AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities bound WHERE bound.object_id=o.id AND bound.conversation_id<>owner.id)`,[scope.owner,id])
        try{if(!rows.goToFirstRow()){throw new Error('所选人物不属于本会话的背景')}}finally{rows.close()}
      }}
      if(data.node>0){
        const rows=await tx.querySql(`SELECT n.id FROM narrative_time_nodes n JOIN auto_memory_turns t ON t.id=n.source_turn_id
          WHERE n.conversation_id=? AND n.id=? AND t.status='active' AND ${validAutoEvidence('t')}`,[scope.owner,data.node])
        try{if(!rows.goToFirstRow()){throw new Error('所选时点已失效或不属于本会话')}}finally{rows.close()}
      }
    }
  }

  private async write(tx: relationalStore.Transaction, scope: EditorialScope, id: number, raw: string, create: boolean = false): Promise<number> {
    const play=scope.kind==='play'; const table=play?'auto_memory_changes':'canon_facts'; const fields=play?PLAY_FIELDS:CANON_FIELDS
    if(!create){await tx.execute(`DELETE FROM ${table} WHERE id=?`,[id])}
    if(!play&&!create){
      await tx.execute("DELETE FROM canon_terms WHERE story_id=? AND source_id=? AND record_type='fact' AND record_id=?",[scope.owner,scope.source,id])
      await tx.execute("DELETE FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='fact' AND record_id=?",[scope.owner,scope.source,id])
    }
    if(!raw){
      if(!play){await tx.execute('UPDATE narrative_branches SET version=version+1 WHERE conversation_id IN(SELECT id FROM conversations WHERE story_id=?)',[scope.owner])}
      return id
    }
    const columns=create?fields.filter((f:string)=>f!=='id'):fields
    await tx.execute(`INSERT INTO ${table}(${columns.join(',')}) SELECT ${columns.map((f:string)=>['subject_label','object_label','knower_label','event_label','until_label'].includes(f)?`COALESCE(json_extract(data.v,'$.${f}'),'')`:f==='object_event_id'?`COALESCE(json_extract(data.v,'$.${f}'),0)`:`json_extract(data.v,'$.${f}')`).join(',')}
      FROM (SELECT json(?) AS v) data`,[raw])
    if(create){const row=await tx.querySql('SELECT last_insert_rowid()');try{row.goToFirstRow();id=row.getLong(0)}finally{row.close()}}
    const data=JSON.parse(raw) as EditorialData
    if(play){
      await tx.insert('narrative_change_time',{change_id:id,node_id:data.node})
      const links=new Set<number>([...(data.links??[]),data.subject_id,data.knower_id,data.target_id??0]);for(const link of links){if(link>0){
        await tx.insert('narrative_change_links',{change_id:id,object_id:link,relation:link===data.subject_id?'subject':'related'})}}
      const evidence=await tx.querySql('SELECT quote FROM auto_memory_changes WHERE id=?',[id]);let quote=''
      try{if(evidence.goToFirstRow()){quote=evidence.getString(0)}}finally{evidence.close()}
      for(const term of ragTerms(`${data.attribute} ${data.value} ${quote}`).keys()){await tx.insert('narrative_change_terms',{change_id:id,term:term})}
    }else{
      await tx.execute(`INSERT INTO canon_evidence(story_id,source_id,record_type,record_id,start_offset,end_offset,quote)
        SELECT ?,?,'fact',?,json_extract(e.value,'$.start'),json_extract(e.value,'$.end'),json_extract(e.value,'$.quote') FROM json_each(?,'$.evidence') e`,[scope.owner,scope.source,id,raw])
      for(const term of canonTerms(`${data.predicate} ${data.value} ${data.subject_label??''} ${data.object_label??''} ${data.knower_label??''}`)){
        await tx.insert('canon_terms',{story_id:scope.owner,source_id:scope.source,record_type:'fact',record_id:id,term:term})
      }
      await tx.execute('UPDATE narrative_branches SET version=version+1 WHERE conversation_id IN(SELECT id FROM conversations WHERE story_id=?)',[scope.owner])
    }
    return id
  }

  async save(scope: EditorialScope, template: EditorialRecord, draft: EditorialDraft, action: string = 'edit'): Promise<number> {
    if(!['edit','add','delete'].includes(action)){throw new Error('未知管理操作')}
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await this.check(tx,scope)
      const before=await this.snapshot(tx,scope,template.id)
      if(!before||before!==template.snapshot){throw new Error('这条资料已变化，请刷新后再修改')}
      const data=JSON.parse(before) as EditorialData
      if(action!=='delete'){
        if(!draft.attribute.trim()||!draft.value.trim()){throw new Error('请填写属性名称和资料内容')}
        if(!['explicit','inferred','belief'].includes(draft.basis)||!['current','past','future','uncertain'].includes(draft.temporal)){
          throw new Error('请选择资料性质与适用时间')
        }
        data.value=draft.value;data.basis=draft.basis;data.knower_id=draft.knower
        if(scope.kind==='play'){
          data.attribute=draft.attribute.trim();data.temporal_mode=draft.temporal;data.node=draft.event
          if(data.target_id>0&&data.attribute.startsWith('关系/')&&!/^关系\/\d+\//.test(data.attribute)){
            data.attribute=`关系/${data.target_id}/${data.attribute.substring(3)}`
          }
        }else{
          data.predicate=draft.attribute.trim();data.event_id=draft.event;data.until_id=draft.until
          if(data.event_id>0){data.event_label=''};if(data.until_id>0){data.until_label=''}
          if(data.knower_id>0){data.knower_label=''}
        }
        await this.validateReferences(tx,scope,data)
      }
      const raw=action==='delete'?'':JSON.stringify(data)
      const id=await this.write(tx,scope,template.id,raw,action==='add')
      const after=await this.snapshot(tx,scope,id)
      await tx.insert('memory_manual_edits',{scope:scope.kind,owner:scope.owner,source:scope.source,record_id:id,
        before_json:action==='add'?'':before,after_json:after,created_at:Date.now(),undone:0})
      await tx.commit();return id
    }catch(error){await tx.rollback();throw error as Error}
  }

  async history(scope: EditorialScope, offset: number = 0): Promise<EditorialHistory[]> {
    const rows=await this.db.querySql(`SELECT id,record_id,before_json,after_json,created_at FROM memory_manual_edits
      WHERE scope=? AND owner=? AND source=? AND undone=0 ORDER BY id DESC LIMIT 40 OFFSET ?`,[scope.kind,scope.owner,scope.source,Math.max(0,offset)])
    const result:EditorialHistory[]=[]
    try{if(rows.goToFirstRow()){do{const h=new EditorialHistory();h.id=rows.getLong(0);h.record=rows.getLong(1)
      const raw=rows.getString(3)||rows.getString(2),data=JSON.parse(raw) as EditorialData
      h.label=`${rows.getString(3)?rows.getString(2)?'修改':'补充':'删除'} · ${data.attribute||data.predicate} · ${data.value}`
      h.created=rows.getLong(4);result.push(h)}while(rows.goToNextRow())}}finally{rows.close()};return result
  }
  async undo(scope: EditorialScope, editId: number): Promise<void> {
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await this.check(tx,scope)
      const rows=await tx.querySql('SELECT record_id,before_json,after_json FROM memory_manual_edits WHERE scope=? AND owner=? AND source=? AND id=? AND undone=0',
        [scope.kind,scope.owner,scope.source,editId]);let id=0;let before='';let after=''
      try{if(!rows.goToFirstRow()){throw new Error('修改记录已不可用')};id=rows.getLong(0);before=rows.getString(1);after=rows.getString(2)}finally{rows.close()}
      if(await this.snapshot(tx,scope,id)!==after){throw new Error('资料已被再次修改，请先撤销较新的修改或刷新')}
      const restored=JSON.parse(before||after) as EditorialData;await this.validateReferences(tx,scope,restored)
      await this.write(tx,scope,id,before);await tx.execute('UPDATE memory_manual_edits SET undone=1 WHERE id=?',[editId])
      await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
}
