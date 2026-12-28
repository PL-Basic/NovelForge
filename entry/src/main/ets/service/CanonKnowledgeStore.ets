import { relationalStore } from '@kit.ArkData'
import { CanonInput, CanonStatus, CanonPending, CanonRecord, CanonEntity, CanonEvent, CanonLink, CanonKnownFact, CanonSavedResponse, CanonSubjectReview, CanonSubjectChoice, CanonPlan, CanonEntityType, CanonEventMode, CanonEvidenceScope, CanonFactError, CanonFact, CanonJob, CanonJobOptions, CanonArchiveEntry, CanonRecordScope, validateCanonJobOptions, canonSpans, parseCanonPlan,canonReferenceParts } from '../model/CanonKnowledge'
import { CanonCostEstimate, CanonOutputSample, estimateCanonCost } from '../model/CanonEstimate'
import { completeImportBlocks } from './ImportEvidenceSchema'
import { readCanonResponse, CanonResponseError, CanonFormatRule, validateCanonFormatRule } from '../model/CanonResponse'
import { ensureMemoryEditorialSchema } from './MemoryEditorialSchema'
import { receiveCanonPlan } from '../model/CanonKnowledge'
import { canonIdentityTerms,canonKnownMentions } from '../model/CanonLocalIdentity'
import { canonCompletionReviewRaw,canonRepairProblems } from '../model/CanonRecovery'
import { CanonEventMaintenance,ensureCanonEventMaintenanceSchema } from './CanonEventMaintenance'
import { CANON_EMPTY_ALIASES,CANON_CONTEXTUAL_ALIASES,canonDistinctAlias,canonContextWithoutNames,canonContextTerms,canonEventContextMatch,canonTopicMention } from '../model/CanonContext'
interface CanonReceipt { section:string;key:string;id:number;payload:string }
interface CanonStoredIssue { message:string;section:'root'|'entity'|'event'|'fact';index:number;field:string }
function canonErrorJson(error?:Error):string {
  if(!(error instanceof CanonFactError)&&!(error instanceof CanonResponseError)){return ''}
  const issue:CanonStoredIssue={message:error.message,section:error instanceof CanonFactError?'fact':error.section,index:error.recordIndex,field:error.field}
  return JSON.stringify(issue)
}

export async function ensureCanonSchema(db:relationalStore.RdbStore):Promise<void>{
  await ensureMemoryEditorialSchema(db)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_format_rules(id INTEGER PRIMARY KEY AUTOINCREMENT,
    story_id TEXT NOT NULL,source_id TEXT NOT NULL,match_key TEXT NOT NULL,rule_json TEXT NOT NULL,
    UNIQUE(story_id,source_id,match_key))`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_rule_source_remove AFTER DELETE ON import_evidence_blocks BEGIN
    DELETE FROM canon_format_rules WHERE story_id=OLD.story_id AND source_id=OLD.source_id; END`)

  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS memory_manual_source_remove AFTER DELETE ON import_evidence_blocks BEGIN
    DELETE FROM memory_manual_edits WHERE scope='canon' AND owner=OLD.story_id AND source=OLD.source_id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS memory_manual_source_change AFTER UPDATE ON import_evidence_blocks
    WHEN OLD.digest<>NEW.digest OR OLD.start_offset<>NEW.start_offset OR OLD.end_offset<>NEW.end_offset OR NEW.is_complete=0 BEGIN
    DELETE FROM memory_manual_edits WHERE scope='canon' AND owner=OLD.story_id AND source=OLD.source_id; END`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_pending(story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    start_offset INTEGER NOT NULL,end_offset INTEGER NOT NULL,attempt_id INTEGER NOT NULL,reason TEXT NOT NULL,
    PRIMARY KEY(story_id,source_id,start_offset))`)
  const pendingColumns=await db.querySql('PRAGMA table_info(canon_pending)');let hasDiagnostic=false
  try{if(pendingColumns.goToFirstRow()){do{if(pendingColumns.getString(1)==='diagnostic_json'){hasDiagnostic=true}}while(pendingColumns.goToNextRow())}}finally{pendingColumns.close()}
  if(!hasDiagnostic){await db.executeSql("ALTER TABLE canon_pending ADD COLUMN diagnostic_json TEXT NOT NULL DEFAULT ''")}
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_pending_source_remove AFTER DELETE ON import_evidence_blocks BEGIN
    DELETE FROM canon_pending WHERE story_id=OLD.story_id AND source_id=OLD.source_id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_pending_source_change AFTER UPDATE ON import_evidence_blocks
    WHEN OLD.digest<>NEW.digest OR OLD.start_offset<>NEW.start_offset OR OLD.end_offset<>NEW.end_offset OR NEW.is_complete=0 BEGIN
    DELETE FROM canon_pending WHERE story_id=OLD.story_id AND source_id=OLD.source_id; END`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_jobs(story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    run_id TEXT NOT NULL,source_signature TEXT NOT NULL,job_json TEXT NOT NULL,PRIMARY KEY(story_id,source_id))`)
  // Separate triggers also migrate databases which already have canon_source_* triggers.
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_job_source_remove AFTER DELETE ON import_evidence_blocks BEGIN
    DELETE FROM canon_jobs WHERE story_id=OLD.story_id AND source_id=OLD.source_id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_job_source_change AFTER UPDATE ON import_evidence_blocks
    WHEN OLD.digest<>NEW.digest OR OLD.start_offset<>NEW.start_offset OR OLD.end_offset<>NEW.end_offset OR NEW.is_complete=0 BEGIN
    DELETE FROM canon_jobs WHERE story_id=OLD.story_id AND source_id=OLD.source_id; END`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_batches(id INTEGER PRIMARY KEY AUTOINCREMENT,story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    start_offset INTEGER NOT NULL,end_offset INTEGER NOT NULL,model TEXT NOT NULL,created_at INTEGER NOT NULL,UNIQUE(story_id,source_id,start_offset))`)
  const batchColumns=await db.querySql('PRAGMA table_info(canon_batches)');let hasAdjustments=false,hasComplete=false
  try{if(batchColumns.goToFirstRow()){do{if(batchColumns.getString(1)==='adjustments_json'){hasAdjustments=true};if(batchColumns.getString(1)==='is_complete'){hasComplete=true}}while(batchColumns.goToNextRow())}}finally{batchColumns.close()}
  if(!hasAdjustments){await db.executeSql("ALTER TABLE canon_batches ADD COLUMN adjustments_json TEXT NOT NULL DEFAULT '[]'")}
  if(!hasComplete){await db.executeSql('ALTER TABLE canon_batches ADD COLUMN is_complete INTEGER NOT NULL DEFAULT 1')}
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_receipts(story_id TEXT NOT NULL,source_id TEXT NOT NULL,batch_id INTEGER NOT NULL,
    section TEXT NOT NULL,local_key TEXT NOT NULL,record_id INTEGER NOT NULL,payload TEXT NOT NULL,
    PRIMARY KEY(story_id,source_id,batch_id,section,local_key))`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_receipts_batch_remove AFTER DELETE ON canon_batches BEGIN
    DELETE FROM canon_receipts WHERE batch_id=OLD.id AND story_id=OLD.story_id AND source_id=OLD.source_id; END`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_entities(id INTEGER PRIMARY KEY AUTOINCREMENT,story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    entity_type TEXT NOT NULL,name TEXT NOT NULL,aliases TEXT NOT NULL)`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_events(id INTEGER PRIMARY KEY AUTOINCREMENT,story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    title TEXT NOT NULL,timeline TEXT NOT NULL,mode TEXT NOT NULL,participants TEXT NOT NULL,location_id INTEGER NOT NULL DEFAULT 0)`)
  // Relative tense belongs to a source mention. Reusing an event must neither
  // reject future -> current nor rewrite the tense of facts from earlier batches.
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_event_mentions(story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    event_id INTEGER NOT NULL,batch_id INTEGER NOT NULL,timeline TEXT NOT NULL,mode TEXT NOT NULL,
    PRIMARY KEY(story_id,source_id,event_id,batch_id))`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_mentions_batch_remove AFTER DELETE ON canon_batches BEGIN
    DELETE FROM canon_event_mentions WHERE story_id=OLD.story_id AND source_id=OLD.source_id AND batch_id=OLD.id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_mentions_event_remove AFTER DELETE ON canon_events BEGIN
    DELETE FROM canon_event_mentions WHERE story_id=OLD.story_id AND source_id=OLD.source_id AND event_id=OLD.id; END`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_edges(story_id TEXT NOT NULL,source_id TEXT NOT NULL,parent_id INTEGER NOT NULL,child_id INTEGER NOT NULL,
    PRIMARY KEY(story_id,source_id,parent_id,child_id))`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_facts(id INTEGER PRIMARY KEY AUTOINCREMENT,story_id TEXT NOT NULL,source_id TEXT NOT NULL,batch_id INTEGER NOT NULL,
    subject_id INTEGER NOT NULL,predicate TEXT NOT NULL,value TEXT NOT NULL,object_id INTEGER NOT NULL,event_id INTEGER NOT NULL,until_id INTEGER NOT NULL,
    kind TEXT NOT NULL,basis TEXT NOT NULL,knower_id INTEGER NOT NULL)`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_evidence(story_id TEXT NOT NULL,source_id TEXT NOT NULL,record_type TEXT NOT NULL,record_id INTEGER NOT NULL,
    start_offset INTEGER NOT NULL,end_offset INTEGER NOT NULL,quote TEXT NOT NULL,PRIMARY KEY(story_id,source_id,record_type,record_id,start_offset,end_offset))`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_terms(story_id TEXT NOT NULL,source_id TEXT NOT NULL,term TEXT NOT NULL,record_type TEXT NOT NULL,record_id INTEGER NOT NULL,
    PRIMARY KEY(story_id,source_id,term,record_type,record_id))`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_attempts(id INTEGER PRIMARY KEY AUTOINCREMENT,story_id TEXT NOT NULL,source_id TEXT NOT NULL,start_offset INTEGER NOT NULL,
    end_offset INTEGER NOT NULL,model TEXT NOT NULL,raw_json TEXT NOT NULL,created_at INTEGER NOT NULL,source_signature TEXT NOT NULL DEFAULT '')`)
  const columns=await db.querySql('PRAGMA table_info(canon_attempts)');let hasSignature=false;let hasInput=false;let hasParent=false;let hasReview=false;let hasResolved=false
  try{if(columns.goToFirstRow()){do{if(columns.getString(1)==='source_signature'){hasSignature=true}
    if(columns.getString(1)==='input_json'){hasInput=true};if(columns.getString(1)==='parent_attempt_id'){hasParent=true}
    if(columns.getString(1)==='review_json'){hasReview=true};if(columns.getString(1)==='resolved_json'){hasResolved=true}}while(columns.goToNextRow())}}finally{columns.close()}
  if(!hasSignature){await db.executeSql("ALTER TABLE canon_attempts ADD COLUMN source_signature TEXT NOT NULL DEFAULT ''")}
  if(!hasInput){await db.executeSql("ALTER TABLE canon_attempts ADD COLUMN input_json TEXT NOT NULL DEFAULT ''")}
  if(!hasParent){await db.executeSql('ALTER TABLE canon_attempts ADD COLUMN parent_attempt_id INTEGER NOT NULL DEFAULT 0')}
  if(!hasReview){await db.executeSql("ALTER TABLE canon_attempts ADD COLUMN review_json TEXT NOT NULL DEFAULT ''")}
  if(!hasResolved){await db.executeSql("ALTER TABLE canon_attempts ADD COLUMN resolved_json TEXT NOT NULL DEFAULT ''")}
  const factColumns=await db.querySql('PRAGMA table_info(canon_facts)');let hasEventSubject=false;let hasEvidenceScope=false
  try{if(factColumns.goToFirstRow()){do{if(factColumns.getString(1)==='subject_event_id'){hasEventSubject=true}
    if(factColumns.getString(1)==='evidence_scope'){hasEvidenceScope=true}}while(factColumns.goToNextRow())}}finally{factColumns.close()}
  if(!hasEventSubject){await db.executeSql('ALTER TABLE canon_facts ADD COLUMN subject_event_id INTEGER NOT NULL DEFAULT 0')}
  if(!hasEvidenceScope){await db.executeSql("ALTER TABLE canon_facts ADD COLUMN evidence_scope TEXT NOT NULL DEFAULT 'direct'")}
  // Preserve natural-language references without manufacturing identities or losing a whole paid batch.
  for(const table of ['canon_facts','canon_events']){
    const columns=await db.querySql(`PRAGMA table_info(${table})`),names=new Set<string>()
    try{if(columns.goToFirstRow()){do{names.add(columns.getString(1))}while(columns.goToNextRow())}}finally{columns.close()}
    const fields=table==='canon_facts'?['subject_label','object_label','knower_label','object_event_id','event_label','until_label']:['participant_labels','location_label','location_refs','after_labels']
    for(const field of fields){if(!names.has(field)){
      const fallback=['participant_labels','location_refs','after_labels'].includes(field)?'[]':''
      await db.executeSql(`ALTER TABLE ${table} ADD COLUMN ${field} ${field==='object_event_id'?'INTEGER NOT NULL DEFAULT 0':`TEXT NOT NULL DEFAULT '${fallback}'`}`)
    }}
  }
  for(const table of ['canon_batches','canon_entities','canon_events','canon_facts','canon_attempts']){
    await db.executeSql(`CREATE INDEX IF NOT EXISTS idx_${table}_source ON ${table}(story_id,source_id,id)`)
  }
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_subject ON canon_facts(story_id,source_id,subject_id,event_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_event ON canon_facts(story_id,source_id,event_id,id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_event_subject ON canon_facts(story_id,source_id,subject_event_id,id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_attempt_range ON canon_attempts(story_id,source_id,start_offset,end_offset,id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_object ON canon_facts(story_id,source_id,object_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_object_event ON canon_facts(story_id,source_id,object_event_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_knower ON canon_facts(story_id,source_id,knower_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_fact_version ON canon_facts(story_id,source_id,subject_id,predicate,kind,basis,knower_id,event_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_edges_child ON canon_edges(story_id,source_id,child_id,parent_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_evidence_record ON canon_evidence(story_id,source_id,record_type,record_id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_terms_record ON canon_terms(story_id,source_id,record_type,record_id,term)')
  await db.executeSql(`CREATE TABLE IF NOT EXISTS canon_event_entities(story_id TEXT NOT NULL,source_id TEXT NOT NULL,
    entity_id INTEGER NOT NULL,event_id INTEGER NOT NULL,PRIMARY KEY(story_id,source_id,entity_id,event_id))`)
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_event_entities_event ON canon_event_entities(story_id,source_id,event_id,entity_id)')
  const eventLinks=`INSERT OR IGNORE INTO canon_event_entities SELECT NEW.story_id,NEW.source_id,CAST(value AS INTEGER),NEW.id
    FROM json_each(NEW.participants) WHERE CAST(value AS INTEGER)>0;
    INSERT OR IGNORE INTO canon_event_entities SELECT NEW.story_id,NEW.source_id,CAST(value AS INTEGER),NEW.id
    FROM json_each(NEW.location_refs) WHERE CAST(value AS INTEGER)>0;
    INSERT OR IGNORE INTO canon_event_entities SELECT NEW.story_id,NEW.source_id,NEW.location_id,NEW.id WHERE NEW.location_id>0;`
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_event_entities_insert AFTER INSERT ON canon_events BEGIN ${eventLinks} END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_event_entities_update AFTER UPDATE OF participants,location_id,location_refs ON canon_events BEGIN
    DELETE FROM canon_event_entities WHERE story_id=OLD.story_id AND source_id=OLD.source_id AND event_id=OLD.id; ${eventLinks} END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_event_entities_delete AFTER DELETE ON canon_events BEGIN
    DELETE FROM canon_event_entities WHERE story_id=OLD.story_id AND source_id=OLD.source_id AND event_id=OLD.id; END`)
  await db.executeSql('CREATE TABLE IF NOT EXISTS canon_index_migrations(name TEXT PRIMARY KEY)')
  const migration=await db.querySql("SELECT name FROM canon_index_migrations WHERE name='event_entities_v2'")
  let indexed=false;try{indexed=migration.goToFirstRow()}finally{migration.close()}
  if(!indexed){
    const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      await tx.execute('DROP TRIGGER IF EXISTS canon_event_entities_insert')
      await tx.execute('DROP TRIGGER IF EXISTS canon_event_entities_update')
      await tx.execute(`CREATE TRIGGER canon_event_entities_insert AFTER INSERT ON canon_events BEGIN ${eventLinks} END`)
      await tx.execute(`CREATE TRIGGER canon_event_entities_update AFTER UPDATE OF participants,location_id,location_refs ON canon_events BEGIN
        DELETE FROM canon_event_entities WHERE story_id=OLD.story_id AND source_id=OLD.source_id AND event_id=OLD.id; ${eventLinks} END`)
      await tx.execute(`INSERT OR IGNORE INTO canon_event_entities SELECT e.story_id,e.source_id,CAST(q.value AS INTEGER),e.id
        FROM canon_events e,json_each(e.participants) q WHERE CAST(q.value AS INTEGER)>0`)
      await tx.execute(`INSERT OR IGNORE INTO canon_event_entities SELECT story_id,source_id,location_id,id FROM canon_events WHERE location_id>0`)
      await tx.execute(`INSERT OR IGNORE INTO canon_event_entities SELECT e.story_id,e.source_id,CAST(q.value AS INTEGER),e.id
        FROM canon_events e,json_each(e.location_refs) q WHERE CAST(q.value AS INTEGER)>0`)
      await tx.execute("INSERT OR IGNORE INTO canon_index_migrations VALUES ('event_entities_v2')");await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
  const chunks=await db.querySql("SELECT name FROM sqlite_master WHERE type='table' AND name='story_chunks'")
  let hasChunks=false;try{hasChunks=chunks.goToFirstRow()}finally{chunks.close()}
  if(hasChunks){await db.executeSql('CREATE INDEX IF NOT EXISTS idx_story_chunks_source_offset ON story_chunks(story_id,source_id,start_offset,end_offset)')}
  await ensureCanonEventMaintenanceSchema(db)
  // A changed/deleted original invalidates derived canon atomically, including late model results.
  const cleanup=['canon_terms','canon_evidence','canon_facts','canon_edges','canon_events','canon_entities','canon_batches','canon_attempts']
    .map((table)=>`DELETE FROM ${table} WHERE story_id=OLD.story_id AND source_id=OLD.source_id;`).join(' ')
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_source_remove AFTER DELETE ON import_evidence_blocks BEGIN ${cleanup} END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_source_change AFTER UPDATE ON import_evidence_blocks
    WHEN OLD.digest<>NEW.digest OR OLD.start_offset<>NEW.start_offset OR OLD.end_offset<>NEW.end_offset OR NEW.is_complete=0 BEGIN ${cleanup} END`)
}

// Kept independent of RagStore to avoid a repository import cycle.
export function canonTerms(text:string):string[]{
  const result:Set<string>=new Set()
  for(const word of text.toLowerCase().match(/[a-z0-9_]{2,}|[\u4e00-\u9fff]+/g)??[]){
    if(/^[a-z0-9_]+$/.test(word)){result.add(word);continue}
    for(let n=0;n+1<word.length;n++){result.add(word.substring(n,n+2))}
  }
  return Array.from(result)
}

export class CanonKnowledgeStore {
  private readonly context:Context; private readonly name:string; private database:relationalStore.RdbStore|undefined
  constructor(context:Context,name:string='novelforge.db'){
    if(!/^[a-zA-Z0-9_-]+\.db$/.test(name)){throw new Error('数据库名称无效')};this.context=context;this.name=name
  }
  scopeKey(story:string,source:string):string{return `${this.context.filesDir}/${this.name}:${story}:${source}`}
  async init():Promise<void>{
    if(this.database!==undefined){return}
    const db=await relationalStore.getRdbStore(this.context,{name:this.name,securityLevel:relationalStore.SecurityLevel.S1})
    try{await ensureCanonSchema(db);this.database=db}catch(error){await db.close();throw error as Error}
  }
  async close():Promise<void>{const db=this.database;this.database=undefined;if(db!==undefined){await db.close()}}
  private async db():Promise<relationalStore.RdbStore>{await this.init();return this.database!}
  async eventMaintenance():Promise<CanonEventMaintenance>{return new CanonEventMaintenance(await this.db())}
  private async signature(db:relationalStore.RdbStore|relationalStore.Transaction,story:string,source:string):Promise<string>{
    const rs=await db.querySql('SELECT block_index,start_offset,end_offset,digest,is_complete FROM import_evidence_blocks WHERE story_id=? AND source_id=? ORDER BY block_index',[story,source])
    const values:string[]=[]
    try{if(rs.goToFirstRow()){do{values.push(JSON.stringify([rs.getLong(0),rs.getLong(1),rs.getLong(2),rs.getString(3),rs.getLong(4)]))}while(rs.goToNextRow())}}finally{rs.close()}
    return values.join('|')
  }
  async status(story:string,source:string):Promise<CanonStatus>{
    const db=await this.db();const result=new CanonStatus()
    const rows=await db.querySql(`SELECT COALESCE((SELECT MAX(end_offset) FROM import_evidence_blocks WHERE story_id=? AND source_id=?),0),
      COALESCE(MAX(end_offset),0),COUNT(*) FROM canon_batches WHERE story_id=? AND source_id=? AND is_complete=1`,[story,source,story,source])
    try{if(rows.goToFirstRow()){result.sourceLength=rows.getLong(0);result.coveredEnd=rows.getLong(1);result.batches=rows.getLong(2)}}finally{rows.close()}
    result.coveredEnd=await this.position(db,story,source,false)
    result.scannedEnd=await this.position(db,story,source,true)
    const counts=await db.querySql(`SELECT COALESCE((SELECT SUM(end_offset-start_offset) FROM canon_batches WHERE story_id=? AND source_id=? AND is_complete=1),0),
      (SELECT COUNT(*) FROM canon_pending WHERE story_id=? AND source_id=?)`,[story,source,story,source])
    try{if(counts.goToFirstRow()){result.savedCharacters=counts.getLong(0);result.pending=counts.getLong(1)}}finally{counts.close()}
    for(const table of ['canon_entities','canon_events','canon_facts']){
      const r=await db.querySql(`SELECT COUNT(*) FROM ${table} WHERE story_id=? AND source_id=?`,[story,source])
      try{if(r.goToFirstRow()){if(table==='canon_entities'){result.entities=r.getLong(0)}else if(table==='canon_events'){result.events=r.getLong(0)}else{result.facts=r.getLong(0)}}}finally{r.close()}
    }
    return result
  }
  /** Contiguous prefix, not MAX(end): a deferred interval never counts as verified coverage. */
  private async position(db:relationalStore.RdbStore|relationalStore.Transaction,story:string,source:string,includePending:boolean):Promise<number>{
    const rows=await db.querySql(`SELECT start_offset,end_offset FROM canon_batches WHERE story_id=? AND source_id=? AND is_complete=1
      ${includePending?'UNION ALL SELECT start_offset,end_offset FROM canon_pending WHERE story_id=? AND source_id=?':''}
      ORDER BY start_offset,end_offset`,includePending?[story,source,story,source]:[story,source])
    let cursor=0
    try{if(rows.goToFirstRow()){do{if(rows.getLong(0)>cursor){break};cursor=Math.max(cursor,rows.getLong(1))}while(rows.goToNextRow())}}finally{rows.close()}
    return cursor
  }
  async pending(story:string,source:string,offset:number=0):Promise<CanonPending[]>{
    const db=await this.db();const rows=await db.querySql(`SELECT start_offset,end_offset,attempt_id,reason FROM canon_pending
      WHERE story_id=? AND source_id=? ORDER BY start_offset LIMIT 20 OFFSET ?`,[story,source,offset])
    const result:CanonPending[]=[]
    try{if(rows.goToFirstRow()){do{const item=new CanonPending();item.start=rows.getLong(0);item.end=rows.getLong(1)
      item.attemptId=rows.getLong(2);item.reason=rows.getString(3);result.push(item)}while(rows.goToNextRow())}}finally{rows.close()}
    return result
  }
  async pendingAfter(story:string,source:string,start:number):Promise<CanonPending[]>{
    const db=await this.db();const rows=await db.querySql(`SELECT start_offset,end_offset,attempt_id,reason FROM canon_pending
      WHERE story_id=? AND source_id=? AND start_offset>? ORDER BY start_offset LIMIT 20`,[story,source,start])
    const result:CanonPending[]=[]
    try{if(rows.goToFirstRow()){do{const item=new CanonPending();item.start=rows.getLong(0);item.end=rows.getLong(1);item.attemptId=rows.getLong(2);item.reason=rows.getString(3)
      result.push(item)}while(rows.goToNextRow())}}finally{rows.close()};return result
  }
  async completedRange(story:string,source:string,start:number,end:number):Promise<boolean>{
    const db=await this.db(),rows=await db.querySql('SELECT 1 FROM canon_batches WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=? AND is_complete=1 LIMIT 1',[story,source,start,end])
    try{return rows.goToFirstRow()}finally{rows.close()}
  }
  async job(story:string,source:string):Promise<CanonJob|undefined>{
    const db=await this.db();const rows=await db.querySql('SELECT job_json FROM canon_jobs WHERE story_id=? AND source_id=?',[story,source])
    try{return rows.goToFirstRow()?JSON.parse(rows.getString(0)) as CanonJob:undefined}finally{rows.close()}
  }
  /** Bounded local samples only. Never starts extraction or loads the whole book into JS memory. */
  async estimate(story:string,source:string,options:CanonJobOptions):Promise<CanonCostEstimate>{
    validateCanonJobOptions(options);const db=await this.db();const before=await this.status(story,source)
    const signature=await this.signature(db,story,source)
    const cached=await this.archived(story,source,false);const pending=await this.archived(story,source)
    const next=cached?.input??await this.next(story,source,options.characters)
    let sample=''
    const remaining=before.sourceLength-before.scannedEnd
    for(let n=0;n<3&&remaining>0;n++){
      const start=before.scannedEnd+Math.floor(Math.max(0,remaining-4096)*n/2)
      sample+=await this.sourceText(db,story,source,start,Math.min(before.sourceLength,start+4096))
    }
    const rows=await db.querySql(`SELECT b.end_offset-b.start_offset,substr(a.raw_json,1,12000),length(a.raw_json)
      FROM canon_batches b JOIN canon_attempts a ON a.story_id=b.story_id AND a.source_id=b.source_id
        AND a.start_offset=b.start_offset AND a.end_offset=b.end_offset AND a.model=b.model
      WHERE b.story_id=? AND b.source_id=? AND a.id=(SELECT MAX(v.id) FROM canon_attempts v
        WHERE v.story_id=b.story_id AND v.source_id=b.source_id AND v.start_offset=b.start_offset AND v.end_offset=b.end_offset AND v.model=b.model)
        AND CASE WHEN json_valid(a.raw_json) THEN json_extract(a.raw_json,'$.complete') ELSE 0 END=1
      ORDER BY b.id DESC LIMIT 4`,[story,source])
    const samples:CanonOutputSample[]=[]
    try{if(rows.goToFirstRow()){do{const s=new CanonOutputSample();s.characters=rows.getLong(0);s.text=rows.getString(1);s.outputCharacters=rows.getLong(2);samples.push(s)}while(rows.goToNextRow())}}finally{rows.close()}
    const after=await this.status(story,source)
    if(signature!==await this.signature(db,story,source)||before.scannedEnd!==after.scannedEnd||before.coveredEnd!==after.coveredEnd){throw new Error('原作进度已变化，请重新预估')}
    const estimate=estimateCanonCost(before.sourceLength,before.scannedEnd,options,next,sample,samples,cached?.ready?cached.input.end-cached.input.start:0)
    if(pending!==undefined){estimate.savedAttemptId=pending.id;estimate.savedReady=pending.ready;estimate.savedIssue=pending.issue;estimate.savedAdjustments=pending.adjustments;estimate.subjectReview=pending.subjectReview
      estimate.savedStart=pending.input.start;estimate.savedEnd=pending.input.end}
    return estimate
  }
  async archive(story:string,source:string,type:string='character',query:string='',offset:number=0):Promise<CanonArchiveEntry[]>{
    const db=await this.db();const event=type==='event'
    const rows=await db.querySql(event?`SELECT e.id,'event',e.title,e.timeline||' · '||CASE e.mode WHEN 'past' THEN '回忆' WHEN 'future' THEN '预告' WHEN 'current' THEN '当前时间线' ELSE '时点待定' END,
      (SELECT COUNT(*) FROM canon_facts f WHERE f.story_id=e.story_id AND f.source_id=e.source_id AND (f.event_id=e.id OR f.subject_event_id=e.id))
      FROM canon_events e WHERE e.story_id=? AND e.source_id=? AND instr(e.title||e.timeline,?)>0 ORDER BY e.id LIMIT 50 OFFSET ?`:
      `SELECT e.id,e.entity_type,e.name,e.aliases,(SELECT COUNT(*) FROM canon_facts f WHERE f.story_id=e.story_id AND f.source_id=e.source_id AND f.subject_id=e.id)
      FROM canon_entities e WHERE e.story_id=? AND e.source_id=? AND e.entity_type=? AND instr(e.name||e.aliases,?)>0 ORDER BY e.id LIMIT 50 OFFSET ?`,
      event?[story,source,query.trim(),Math.max(0,offset)]:[story,source,type,query.trim(),Math.max(0,offset)])
    const result:CanonArchiveEntry[]=[]
    try{if(rows.goToFirstRow()){do{const e=new CanonArchiveEntry();e.id=rows.getLong(0);e.type=rows.getString(1);e.name=rows.getString(2)
      e.detail=event?rows.getString(3):(JSON.parse(rows.getString(3)) as string[]).filter((v:string)=>v!==e.name).join('、');e.facts=rows.getLong(4);result.push(e)}while(rows.goToNextRow())}}finally{rows.close()}
    return result
  }
  async beginJob(story:string,source:string,model:string,options:CanonJobOptions):Promise<CanonJob>{
    validateCanonJobOptions(options)
    const db=await this.db();const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(!await completeImportBlocks(tx,story,source)){throw new Error('请先完成小说原文导入')}
      const signature=await this.signature(tx,story,source);if(!signature){throw new Error('小说来源不存在')}
      const start=await this.position(tx,story,source,true)
      const job=new CanonJob();job.id=`${Date.now()}-${Math.floor(Math.random()*1000000000)}`
      job.storyId=story;job.sourceId=source;job.signature=signature;job.model=model;job.options=JSON.parse(JSON.stringify(options)) as CanonJobOptions
      job.start=start;job.end=start;job.updatedAt=Date.now()
      await tx.execute('INSERT OR REPLACE INTO canon_jobs(story_id,source_id,run_id,source_signature,job_json) VALUES (?,?,?,?,?)',
        [story,source,job.id,signature,JSON.stringify(job)])
      await tx.commit();return job
    }catch(error){await tx.rollback();throw error as Error}
  }
  async saveJob(job:CanonJob):Promise<void>{
    const db=await this.db();const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(!job.signature||job.signature!==await this.signature(tx,job.storyId,job.sourceId)){throw new Error('小说来源已变化，未保存过期任务')}
      const rows=await tx.querySql('SELECT run_id FROM canon_jobs WHERE story_id=? AND source_id=?',[job.storyId,job.sourceId])
      let current='';try{if(rows.goToFirstRow()){current=rows.getString(0)}}finally{rows.close()}
      if(current!==job.id){throw new Error('原作整理任务已变化，请刷新')}
      job.updatedAt=Date.now()
      await tx.execute('UPDATE canon_jobs SET job_json=? WHERE story_id=? AND source_id=? AND run_id=?',
        [JSON.stringify(job),job.storyId,job.sourceId,job.id]);await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
  async resumeJob(story:string,source:string,model:string):Promise<CanonJob>{
    const job=await this.job(story,source)
    if(job===undefined||job.state==='completed'){throw new Error('没有可继续的整理任务')}
    if(job.model!==model){throw new Error('续跑需使用上次整理模型；切换模型请按新计划开始')}
    job.deferred=job.deferred??0;job.state='running';job.failure='';job.stopReason='';job.phase='preparing'
    await this.saveJob(job);return job
  }
  private async sourceText(db:relationalStore.RdbStore|relationalStore.Transaction,story:string,source:string,start:number,end:number):Promise<string>{
    const rows=await db.querySql(`SELECT start_offset,end_offset,text FROM story_chunks WHERE story_id=? AND source_id=? AND start_offset<? AND end_offset>?
      ORDER BY start_offset,end_offset`,[story,source,end,start])
    let text='';let cursor=start
    try{if(rows.goToFirstRow()){do{
      const s=rows.getLong(0),e=rows.getLong(1),raw=rows.getString(2)
      if(s>cursor){break};if(e<=cursor){continue}
      if(raw.length!==e-s){throw new Error('原文长度与来源记录不一致')}
      text+=raw.substring(cursor-s,Math.min(e,end)-s);cursor=Math.min(e,end)
      if(cursor===end){break}
    }while(rows.goToNextRow())}}finally{rows.close()}
    if(cursor!==end){throw new Error('原文存在缺口，请先恢复导入')};return text
  }
  async next(story:string,source:string,characters:number=10000):Promise<CanonInput|undefined>{
    return await this.captureNext(story,source,characters)
  }
  /** Rebuild one exact source interval with the current directory selector without committing it. */
  async captureRange(story:string,source:string,start:number,end:number):Promise<CanonInput|undefined>{
    if(!Number.isSafeInteger(start)||!Number.isSafeInteger(end)||start<0||end<=start){throw new Error('原作重新取用范围无效')}
    return await this.captureNext(story,source,Math.max(256,end-start),end,start)
  }
  private async captureNext(story:string,source:string,characters:number,savedEnd:number=0,savedStart:number=-1):Promise<CanonInput|undefined>{
    if(!Number.isSafeInteger(characters)||characters<256||characters>48000){throw new Error('单次原文长度请输入256～48000')}
    const db=await this.db();if(!await completeImportBlocks(db,story,source)){throw new Error('请先完成小说原文导入')}
    const signature=await this.signature(db,story,source);const status=await this.status(story,source)
    const start=savedStart>=0?savedStart:status.scannedEnd
    if(start>=status.sourceLength){return undefined}
    const input=new CanonInput();input.storyId=story;input.sourceId=source;input.start=start
    if(savedEnd!==0&&(!Number.isSafeInteger(savedEnd)||savedEnd<=input.start||savedEnd>status.sourceLength||savedEnd-input.start>48000)){throw new Error('原作保留结果的范围无效')}
    input.end=savedEnd||Math.min(status.sourceLength,input.start+characters);input.text=await this.sourceText(db,story,source,input.start,input.end)
    if(savedEnd===0&&input.end<status.sourceLength){
      let boundary=input.text.lastIndexOf('\n')
      if(boundary<input.text.length/2){boundary=input.text.search(/[。！？][^。！？]*$/)}
      if(boundary>=input.text.length/2){input.text=input.text.substring(0,boundary+1)}
      if(/[\uD800-\uDBFF]/.test(input.text.slice(-1))){input.text=input.text.slice(0,-1)}
      input.end=input.start+input.text.length
    }
    input.signature=signature;input.spans=canonSpans(input.text,input.start)
    input.previous.start=Math.max(0,input.start-1800);input.previous.end=input.start
    if(input.start>0){
      let previous=await this.sourceText(db,story,source,input.previous.start,input.start)
      if(/^[\uDC00-\uDFFF]/.test(previous)){previous=previous.substring(1);input.previous.start++}
      const line=previous.indexOf('\n');if(input.previous.start>0&&line>=0&&line<previous.length/2){previous=previous.substring(line+1);input.previous.start+=line+1}
      input.previous.text=previous
    }
    // A previous paragraph can introduce the antecedent of this segment's pronoun.
    // Matching a bigram, or merely being recently stored, does not make an identity relevant.
    // Keep all exact name/alias alternatives (including namesakes); never guess a merge.
    const contextText=(input.previous.text+'\n'+input.text).toLowerCase()
    const currentText=input.text.toLowerCase(),queryTerms=JSON.stringify(canonTerms(contextText))
    const entities=await db.querySql(`SELECT id,entity_type,name,aliases FROM canon_entities e
      WHERE story_id=? AND source_id=? AND ((length(name)>0 AND instr(?,lower(name))>0)
        OR EXISTS(SELECT 1 FROM json_each(aliases) a WHERE length(trim(a.value))>0 AND instr(?,lower(trim(a.value)))>0
          AND lower(trim(a.value)) NOT IN (SELECT value FROM json_each(?))
          AND ((length(trim(a.value))>1 AND lower(trim(a.value)) NOT IN (SELECT value FROM json_each(?)))
            OR EXISTS(SELECT 1 FROM canon_evidence v WHERE v.story_id=e.story_id AND v.source_id=e.source_id
              AND v.record_type='entity' AND v.record_id=e.id AND v.start_offset<? AND v.end_offset>?))))
      ORDER BY CASE WHEN instr(?,lower(name))>0 THEN 0 ELSE 1 END,id DESC`,
      [story,source,contextText,contextText,JSON.stringify(CANON_EMPTY_ALIASES),JSON.stringify(CANON_CONTEXTUAL_ALIASES),input.start,input.previous.start,currentText])
    const focused:number[]=[]
    try{if(entities.goToFirstRow()){do{
      const e=new CanonEntity();e.ref=`E${entities.getLong(0)}`;e.type=entities.getString(1) as CanonEntityType;e.name=entities.getString(2)
      e.aliases=JSON.parse(entities.getString(3)) as string[];input.known.entities.push(e)
      focused.push(entities.getLong(0))
    }while(entities.goToNextRow())}}finally{entities.close()}
    const focus=JSON.stringify(focused)
    // Ambiguous names preserve all identity candidates; they do not authorize
    // loading every candidate's life history. Compare only non-name event language.
    const names=input.known.entities.flatMap((e)=>[e.name,...e.aliases.filter((a)=>canonDistinctAlias(a))])
    const eventHeaders=await db.querySql(`SELECT id,title FROM canon_events WHERE story_id=? AND source_id=?`,[story,source])
    const frequency=new Map<string,number>();let totalEvents=0
    try{if(eventHeaders.goToFirstRow()){do{totalEvents++
      for(const term of canonContextTerms(canonContextWithoutNames(eventHeaders.getString(1),names))){frequency.set(term,(frequency.get(term)??0)+1)}
    }while(eventHeaders.goToNextRow())}}finally{eventHeaders.close()}
    const events=await db.querySql(`SELECT e.id,e.title,e.timeline,e.mode,e.participants,e.location_id,e.participant_labels,e.location_refs,e.location_label,e.after_labels,
      EXISTS(SELECT 1 FROM canon_evidence v WHERE v.story_id=e.story_id AND v.source_id=e.source_id AND v.record_type='event' AND v.record_id=e.id
        AND v.start_offset<? AND v.end_offset>?) AS local_evidence
      FROM canon_events e WHERE e.story_id=? AND e.source_id=? AND (
        EXISTS(SELECT 1 FROM canon_event_entities l WHERE l.story_id=e.story_id AND l.source_id=e.source_id AND l.event_id=e.id AND l.entity_id IN (SELECT value FROM json_each(?)))
        OR (length(e.title)>0 AND instr(?,lower(e.title))>0))
      ORDER BY e.id DESC`,[input.end,input.previous.start,story,source,focus,contextText])
    const relationAnchors=new Set<number>(focused)
    try{if(events.goToFirstRow()){do{
      if(events.getLong(10)===0&&!canonEventContextMatch(events.getString(1),contextText,names,frequency,totalEvents)){continue}
      const e=new CanonEvent();e.ref=`T${events.getLong(0)}`;e.title=events.getString(1);e.timeline=events.getString(2)
      e.mode=events.getString(3) as CanonEventMode;e.participants=(JSON.parse(events.getString(4)) as number[]).map((id)=>`E${id}`)
      e.participants.push(...JSON.parse(events.getString(6)) as string[])
      const locations=JSON.parse(events.getString(7)) as number[]
      e.locations=locations.map((id)=>`E${id}`)
      if(events.getLong(10)!==0){
        for(const ref of [...e.participants,...e.locations]){if(/^E\d+$/.test(ref)){relationAnchors.add(Number(ref.substring(1)))}}
      }
      e.after=JSON.parse(events.getString(9)) as string[]
      e.location=events.getString(8)||locations.map((id)=>`E${id}`).join('、')||(events.getLong(5)>0?`E${events.getLong(5)}`:'');input.known.events.push(e)
    }while(events.goToNextRow())}}finally{events.close()}
    // Keep the compact directory internally closed. An old event may reference
    // identities outside the recent entity list, and remote ancestors are not
    // needed just to reuse this event's stable ID.
    const knownEntityIds=new Set<number>(input.known.entities.map((e)=>Number(e.ref.substring(1))))
    const required=new Set<number>()
    for(const event of input.known.events){for(const ref of [...event.participants,...(event.locations??[]),...canonReferenceParts(event.location,input.known.entities)]){if(/^E\d+$/.test(ref)&&!knownEntityIds.has(Number(ref.substring(1)))){required.add(Number(ref.substring(1)))}}}
    await this.addKnownEntities(db,input,Array.from(required))
    // Extraction reads the current source, not the character's whole life history.
    // Keep mentioned attribute versions and facts tied to selected events.
    // A generic role needs support for both people or for this particular relationship.
    // Other historical attributes remain searchable in the archive, unchanged.
    const initialEvents=input.known.events.map((e)=>Number(e.ref.substring(1)))
    const mentioned:string[]=[]
    const topics=await db.querySql(`SELECT DISTINCT predicate FROM canon_facts WHERE story_id=? AND source_id=? AND subject_id IN (SELECT value FROM json_each(?))`,[story,source,focus])
    try{if(topics.goToFirstRow()){do{const predicate=topics.getString(0).trim().toLowerCase()
      if(canonTopicMention(predicate,contextText,names)){mentioned.push(topics.getString(0))}
    }while(topics.goToNextRow())}}finally{topics.close()}
    if(focused.length>0||input.known.events.length>0){
      // Materialize the distinct query terms once, rather than scanning their JSON
      // for every stored term. Unary + keeps SQLite from expanding this into
      // candidates x query-terms index probes; stored terms remain unchanged.
      const facts=await db.querySql(`WITH scope(story,source) AS (VALUES(?,?)), identities(id) AS (SELECT value FROM json_each(?)), anchors(id) AS (SELECT value FROM json_each(?)), selected_events(id) AS (SELECT value FROM json_each(?)), topics(predicate) AS (SELECT value FROM json_each(?)),
        candidates(id) AS (SELECT f.id FROM identities i CROSS JOIN scope s CROSS JOIN canon_facts f ON f.subject_id=i.id AND f.story_id=s.story AND f.source_id=s.source
            WHERE f.predicate IN (SELECT predicate FROM topics)
          UNION SELECT f.id FROM identities i CROSS JOIN scope s CROSS JOIN canon_facts f ON f.object_id=i.id AND f.story_id=s.story AND f.source_id=s.source
            WHERE f.kind='relation' AND f.predicate IN (SELECT predicate FROM topics)
          UNION SELECT f.id FROM selected_events e CROSS JOIN scope s CROSS JOIN canon_facts f ON f.subject_event_id=e.id AND f.story_id=s.story AND f.source_id=s.source
          UNION SELECT f.id FROM selected_events e CROSS JOIN scope s CROSS JOIN canon_facts f ON f.object_event_id=e.id AND f.story_id=s.story AND f.source_id=s.source
          UNION SELECT f.id FROM selected_events e CROSS JOIN scope s CROSS JOIN canon_facts f ON f.event_id=e.id AND f.story_id=s.story AND f.source_id=s.source),
        matched(id) AS (SELECT f.id FROM candidates c JOIN canon_facts f ON f.id=c.id
          WHERE f.kind<>'relation' OR f.subject_id=0 OR f.object_id=0
            OR lower(trim(f.predicate)) NOT IN (SELECT value FROM json_each(?))
            OR (f.subject_id IN (SELECT id FROM anchors) AND f.object_id IN (SELECT id FROM anchors))
            OR f.event_id IN (SELECT id FROM selected_events)
            OR EXISTS(SELECT 1 FROM canon_evidence v WHERE v.story_id=f.story_id AND v.source_id=f.source_id
              AND v.record_type='fact' AND v.record_id=f.id AND v.start_offset<? AND v.end_offset>?)),
        scores AS (SELECT t.record_id,COUNT(*) AS score FROM matched c CROSS JOIN scope s
          CROSS JOIN canon_terms t INDEXED BY idx_canon_terms_record ON t.story_id=s.story AND t.source_id=s.source AND t.record_type='fact' AND t.record_id=c.id
          WHERE +t.term IN (SELECT value FROM json_each(?)) GROUP BY t.record_id),
        versions AS (SELECT f.*,ROW_NUMBER() OVER(PARTITION BY subject_id,subject_event_id,subject_label,predicate,kind,basis,knower_id,knower_label ORDER BY id DESC) AS version_rank
          FROM canon_facts f WHERE id IN (SELECT id FROM matched))
        SELECT subject_id,predicate,value,object_id,event_id,until_id,kind,basis,knower_id,subject_event_id,evidence_scope,subject_label,object_label,knower_label,object_event_id,event_label,until_label FROM versions
        ORDER BY CASE WHEN subject_id IN (SELECT id FROM identities) THEN 0 WHEN object_id IN (SELECT id FROM identities) OR knower_id IN (SELECT id FROM identities) THEN 1 ELSE 2 END,
          COALESCE((SELECT score FROM scores WHERE record_id=versions.id),0) DESC,version_rank,id DESC`,
        [story,source,focus,JSON.stringify(Array.from(relationAnchors)),JSON.stringify(initialEvents),
          JSON.stringify(mentioned),JSON.stringify(CANON_CONTEXTUAL_ALIASES),input.end,input.previous.start,queryTerms])
      const related=new Set<number>()
      const factEvents=new Set<number>()
      const seenFacts=new Set<string>()
      try{if(facts.goToFirstRow()){do{
        const f=new CanonKnownFact();f.subject=facts.getLong(9)>0?`T${facts.getLong(9)}`:facts.getLong(0)>0?`E${facts.getLong(0)}`:facts.getString(11);f.predicate=facts.getString(1);f.value=facts.getString(2)
        f.object=facts.getLong(14)>0?`T${facts.getLong(14)}`:facts.getLong(3)>0?`E${facts.getLong(3)}`:facts.getString(12);f.event=facts.getLong(4)>0?`T${facts.getLong(4)}`:facts.getString(15);f.until=facts.getLong(5)>0?`T${facts.getLong(5)}`:facts.getString(16)
        f.kind=facts.getString(6);f.basis=facts.getString(7);f.knower=facts.getLong(8)>0?`E${facts.getLong(8)}`:facts.getString(13)
        f.evidenceScope=facts.getString(10) as CanonEvidenceScope
        const identity=JSON.stringify(f)
        if(seenFacts.has(identity)){continue}
        seenFacts.add(identity)
        if(f.kind==='relation'&&f.basis==='explicit'&&f.evidenceScope==='direct'&&facts.getLong(0)>0&&facts.getLong(3)>0&&
            f.value===''&&f.event===''&&f.until===''&&f.knower===''){
          const link=new CanonLink();link.subject=f.subject;link.predicate=f.predicate;link.object=f.object;input.known.links.push(link)
        }
        for(const id of [facts.getLong(0),facts.getLong(3),facts.getLong(8)]){if(id>0){related.add(id)}}
        for(const id of [facts.getLong(4),facts.getLong(5),facts.getLong(9),facts.getLong(14)]){if(id>0){factEvents.add(id)}}
        input.known.facts.push(f)
      }while(facts.goToNextRow())}}finally{facts.close()}
      await this.addKnownEntities(db,input,Array.from(related))
      await this.addKnownEvents(db,input,Array.from(factEvents))
    }
    // Every supplied fact/event resolves inside this compact directory, including old start/end events.
    await this.addKnownEntities(db,input,input.known.events.flatMap((event)=>[...event.participants,...(event.locations??[]),...canonReferenceParts(event.location,input.known.entities)]).filter((ref)=>/^E\d+$/.test(ref)).map((ref)=>Number(ref.substring(1))))
    const initialEventIds=new Set<number>(initialEvents)
    const boundaryEvents=input.known.events.map((e)=>Number(e.ref.substring(1))).filter((id)=>!initialEventIds.has(id))
    if(boundaryEvents.length>0){
      // A retained version can supply a new time boundary. Keep its explicit
      // relationships among known participants without a second scan by generic role.
      const identityIds=JSON.stringify(input.known.entities.map((e)=>Number(e.ref.substring(1))))
      const links=await db.querySql(`SELECT subject_id,predicate,value,object_id,event_id,until_id,kind,basis,knower_id,evidence_scope,knower_label,until_label
        FROM canon_facts WHERE story_id=? AND source_id=? AND kind='relation' AND basis='explicit' AND evidence_scope='direct'
        AND subject_id IN (SELECT value FROM json_each(?)) AND object_id IN (SELECT value FROM json_each(?))
        AND (subject_id IN (SELECT value FROM json_each(?)) OR object_id IN (SELECT value FROM json_each(?)))
        AND event_id IN (SELECT value FROM json_each(?)) ORDER BY id DESC`,[story,source,identityIds,identityIds,focus,focus,JSON.stringify(boundaryEvents)])
      const seenFacts=new Set<string>(input.known.facts.map((fact)=>JSON.stringify(fact)))
      const endEvents=new Set<number>(),knowers=new Set<number>()
      try{if(links.goToFirstRow()){do{
        const f=new CanonKnownFact();f.subject=`E${links.getLong(0)}`;f.predicate=links.getString(1);f.value=links.getString(2)
        f.object=`E${links.getLong(3)}`;f.event=`T${links.getLong(4)}`;f.until=links.getLong(5)>0?`T${links.getLong(5)}`:links.getString(11)
        f.kind=links.getString(6);f.basis=links.getString(7);f.knower=links.getLong(8)>0?`E${links.getLong(8)}`:links.getString(10)
        f.evidenceScope=links.getString(9) as CanonEvidenceScope
        const key=JSON.stringify(f)
        if(seenFacts.has(key)){continue}
        input.known.facts.push(f);seenFacts.add(key)
        if(links.getLong(5)>0){endEvents.add(links.getLong(5))}
        if(links.getLong(8)>0){knowers.add(links.getLong(8))}
      }while(links.goToNextRow())}}finally{links.close()}
      await this.addKnownEvents(db,input,Array.from(endEvents))
      await this.addKnownEntities(db,input,Array.from(knowers))
      await this.addKnownEntities(db,input,input.known.events.flatMap((event)=>[...event.participants,...(event.locations??[]),...canonReferenceParts(event.location,input.known.entities)]).filter((ref)=>/^E\d+$/.test(ref)).map((ref)=>Number(ref.substring(1))))
    }
    const edges=await db.querySql(`SELECT parent_id,child_id FROM canon_edges WHERE story_id=? AND source_id=? AND child_id IN (SELECT value FROM json_each(?))`,[story,source,JSON.stringify(input.known.events.map((e)=>Number(e.ref.substring(1))))])
    try{if(edges.goToFirstRow()){do{const child=input.known.events.find((e)=>e.ref===`T${edges.getLong(1)}`);if(child!==undefined&&input.known.events.some((e)=>e.ref===`T${edges.getLong(0)}`)){child.after.push(`T${edges.getLong(0)}`)}}while(edges.goToNextRow())}}finally{edges.close()}
    if(signature!==await this.signature(db,story,source)){throw new Error('小说来源已变化，请重新开始本段')}
    return input
  }
  private async addKnownEntities(db:relationalStore.RdbStore,input:CanonInput,ids:number[]):Promise<void>{
    const missing=Array.from(new Set<number>(ids)).filter((id)=>Number.isSafeInteger(id)&&id>0&&!input.known.entities.some((e)=>e.ref===`E${id}`));if(missing.length===0){return}
    const rows=await db.querySql(`SELECT id,entity_type,name,aliases FROM canon_entities WHERE story_id=? AND source_id=? AND id IN (SELECT value FROM json_each(?))`,[input.storyId,input.sourceId,JSON.stringify(missing)])
    try{if(rows.goToFirstRow()){do{const e=new CanonEntity();e.ref=`E${rows.getLong(0)}`;e.type=rows.getString(1) as CanonEntityType;e.name=rows.getString(2);e.aliases=JSON.parse(rows.getString(3)) as string[];input.known.entities.push(e)}while(rows.goToNextRow())}}finally{rows.close()}
  }
  private async addKnownEvents(db:relationalStore.RdbStore,input:CanonInput,ids:number[]):Promise<void>{
    const missing=ids.filter((id)=>!input.known.events.some((e)=>e.ref===`T${id}`));if(missing.length===0){return}
    const rows=await db.querySql(`SELECT id,title,timeline,mode,participants,location_id,participant_labels,location_refs,location_label,after_labels FROM canon_events
      WHERE story_id=? AND source_id=? AND id IN (SELECT value FROM json_each(?))`,[input.storyId,input.sourceId,JSON.stringify(missing)])
    try{if(rows.goToFirstRow()){do{const e=new CanonEvent();e.ref=`T${rows.getLong(0)}`;e.title=rows.getString(1);e.timeline=rows.getString(2);e.mode=rows.getString(3) as CanonEventMode
      e.participants=[...(JSON.parse(rows.getString(4)) as number[]).map((id)=>`E${id}`),...JSON.parse(rows.getString(6)) as string[]]
      const locations=JSON.parse(rows.getString(7)) as number[]
      e.locations=locations.map((id)=>`E${id}`)
      e.after=JSON.parse(rows.getString(9)) as string[]
      e.location=rows.getString(8)||locations.map((id)=>`E${id}`).join('、')||(rows.getLong(5)>0?`E${rows.getLong(5)}`:'');input.known.events.push(e)}while(rows.goToNextRow())}}finally{rows.close()}
  }
  /** An existing paid response is never treated as absent merely because parsing fails. */
  async formatRules(story:string,source:string):Promise<CanonFormatRule[]>{
    const db=await this.db(),result:CanonFormatRule[]=[]
    const rows=await db.querySql('SELECT id,rule_json FROM canon_format_rules WHERE story_id=? AND source_id=? ORDER BY id',[story,source])
    try{if(rows.goToFirstRow()){do{const rule=JSON.parse(rows.getString(1)) as CanonFormatRule;rule.id=rows.getLong(0);result.push(rule)}while(rows.goToNextRow())}}finally{rows.close()}
    return result
  }
  async saveFormatRule(story:string,source:string,rule:CanonFormatRule):Promise<void>{
    rule.fromValue=rule.fromValue.trim();rule.toValue=rule.toValue.trim();if(rule.kind==='field'){rule.field=''}
    validateCanonFormatRule(rule)
    const db=await this.db(),tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(!await this.signature(tx,story,source)){throw new Error('小说来源不存在，请刷新')}
      const key=JSON.stringify([rule.kind,rule.section,rule.field,rule.fromValue])
      await tx.execute('INSERT OR REPLACE INTO canon_format_rules(story_id,source_id,match_key,rule_json) VALUES (?,?,?,?)',[story,source,key,JSON.stringify(rule)])
      await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
  async deleteFormatRule(story:string,source:string,id:number):Promise<void>{
    const db=await this.db();await db.executeSql('DELETE FROM canon_format_rules WHERE story_id=? AND source_id=? AND id=?',[story,source,id])
  }
  async archived(story:string,source:string,includePending:boolean=true,attemptId:number=0):Promise<CanonSavedResponse|undefined>{
    const db=await this.db();const status=await this.status(story,source)
    let start=status.scannedEnd;let exactEnd=0
    if(includePending){
      const queue=await this.pending(story,source)
      if(queue.length>0){start=queue[0].start}
      if(attemptId>0){
        const item=await db.querySql(`SELECT a.start_offset,a.end_offset FROM canon_attempts a WHERE a.story_id=? AND a.source_id=? AND a.id=?
          AND (a.start_offset=? OR EXISTS(SELECT 1 FROM canon_pending p WHERE p.story_id=a.story_id AND p.source_id=a.source_id
            AND p.start_offset=a.start_offset AND p.end_offset=a.end_offset))`,[story,source,attemptId,status.scannedEnd])
        let found=false;try{if(item.goToFirstRow()){start=item.getLong(0);exactEnd=item.getLong(1);found=true}}finally{item.close()}
        if(!found){return undefined}
      }
    }
    if(start>=status.sourceLength){return undefined}
    const signature=await this.signature(db,story,source)
    const rows=await db.querySql(`SELECT end_offset,raw_json,model,id,input_json,resolved_json,review_json FROM canon_attempts WHERE story_id=? AND source_id=?
      AND start_offset=? AND source_signature=? AND source_signature!='' AND (?=0 OR end_offset=?) ORDER BY id DESC LIMIT 1`,[story,source,start,signature,exactEnd,exactEnd])
    let end=0;let raw='';let model='';let id=0;let snapshot='';let modelRaw='';let review=''
    try{if(rows.goToFirstRow()){end=rows.getLong(0);modelRaw=rows.getString(1);raw=rows.getString(5)||modelRaw;model=rows.getString(2);id=rows.getLong(3);snapshot=rows.getString(4);review=rows.getString(6)}}finally{rows.close()}
    if(id===0){return undefined}
    const input=snapshot?JSON.parse(snapshot) as CanonInput:await this.captureNext(story,source,Math.max(256,end-start),end,start)
    if(input===undefined||input.storyId!==story||input.sourceId!==source||input.signature!==signature||input.start!==start||input.end!==end||
      input.text!==await this.sourceText(db,story,source,start,end)){throw new Error('归档原文范围已变化，请刷新')}
    const result=new CanonSavedResponse();result.id=id;result.input=input;result.raw=raw;result.model=model
    const rules=await this.formatRules(story,source)
    result.modelRaw=modelRaw;result.formatRules=rules
    if(review){try{const info=JSON.parse(review) as Record<string,Object>;if(Array.isArray(info['patchNotes'])){result.repairNotes=(info['patchNotes'] as Object[]).filter((v)=>typeof v==='string') as string[]}}catch(_){ }}
    const accepted=await db.querySql(`SELECT (SELECT COUNT(*) FROM canon_facts f WHERE f.batch_id=b.id AND f.story_id=b.story_id AND f.source_id=b.source_id),
      (SELECT COUNT(*) FROM canon_event_mentions m WHERE m.batch_id=b.id AND m.story_id=b.story_id AND m.source_id=b.source_id)
      FROM canon_batches b WHERE b.story_id=? AND b.source_id=? AND b.start_offset=? AND b.end_offset=?`,[story,source,start,end])
    try{if(accepted.goToFirstRow()){result.savedFacts=accepted.getLong(0);result.savedEvents=accepted.getLong(1)}}finally{accepted.close()}
    try{
      const received=receiveCanonPlan(raw,input,rules)
      result.adjustments=received.plan.adjustments;result.remainingIssues=received.issues.length
      result.problems=canonRepairProblems(raw,input,received.issues,rules)
      result.completionReview=!received.complete&&received.issues.length===1&&received.issues[0].section==='root'&&received.issues[0].field==='complete'&&
        received.plan.entities.length+received.plan.events.length+received.plan.facts.length>0
      if(!received.complete){
        const issue=received.issues[0]
        if(issue.section==='fact'&&issue.field==='subject'){throw new CanonFactError(issue.recordIndex,'subject')}
        throw issue
      }
      const diagnostics=await db.querySql('SELECT diagnostic_json FROM canon_pending WHERE story_id=? AND source_id=? AND attempt_id=?',[story,source,id])
      let encoded='';try{if(diagnostics.goToFirstRow()){encoded=diagnostics.getString(0)}}finally{diagnostics.close()}
      if(encoded){const issue=JSON.parse(encoded) as CanonStoredIssue
        // Parser diagnostics from an older gateway are not a new failure after parsing succeeds.
        // Only graph checks requiring the stored history still need to be displayed here.
        if((issue.section==='event'&&issue.field==='after')||(issue.section==='fact'&&issue.field==='until')){
          const error=new CanonResponseError(issue.message,issue.section,issue.index,issue.field)
          result.problems=canonRepairProblems(raw,input,[error],rules);throw error
        }
      }
      result.ready=true
    }catch(error){
      result.remainingIssues=Math.max(1,result.remainingIssues)
      result.issue=error instanceof Error?error.message:'已保存的回复尚未符合档案结构'
      if(result.problems.length===0&&error instanceof CanonResponseError){result.problems=canonRepairProblems(raw,input,[error],rules)}
      if(error instanceof CanonFactError||error instanceof CanonResponseError){
        result.issueSection=error instanceof CanonFactError?'fact':error.section;result.issueIndex=error.recordIndex;result.issueField=error.field
        try{
          const root=readCanonResponse(raw,rules,input.known,input),key=result.issueSection==='entity'?'entities':result.issueSection==='event'?'events':'facts'
          const row=result.issueIndex<0?root:(root[key] as Record<string,Object>[])[result.issueIndex]
          const value=row?.[result.issueField];result.issueValue=value===undefined?'（缺少字段）':JSON.stringify(value)
          result.fieldEditable=row!==undefined&&row!==null&&typeof row==='object'&&!Array.isArray(row)&&result.issueField!=='record'
        }catch(_){/* Full raw response remains available when structural normalization itself fails. */}
      }
      if(error instanceof CanonFactError&&error.field==='subject'){
        const p=JSON.parse(JSON.stringify(readCanonResponse(raw,rules,input.known,input))) as CanonPlan
        const fact=p.facts[error.recordIndex],review=new CanonSubjectReview();review.index=error.recordIndex
        review.predicate=typeof fact.predicate==='string'?fact.predicate:'';review.value=typeof fact.value==='string'?fact.value:''
        review.excerpt=input.spans.filter((s)=>Array.isArray(fact.evidence)&&fact.evidence.includes(s.id)).map((s)=>s.text).join('')
        const types=['character','location','organization','item','ability','world'],labels=['人物','地点','组织','物品','能力','世界设定']
        for(const e of input.known.entities){const choice=new CanonSubjectChoice();choice.ref=e.ref;choice.label=`${e.name}（${labels[types.indexOf(e.type)]??'对象'}）`;review.choices.push(choice)}
        for(const e of p.entities){if(!e||typeof e.ref!=='string'||review.choices.some((c)=>c.ref===e.ref)){continue};const choice=new CanonSubjectChoice();choice.ref=e.ref;choice.label=`${e.name}（本段对象）`;review.choices.push(choice)}
        for(const e of input.known.events){const choice=new CanonSubjectChoice();choice.ref=e.ref;choice.label=`${e.title}（事件）`;review.choices.push(choice)}
        for(const e of p.events){if(!e||typeof e.ref!=='string'||review.choices.some((c)=>c.ref===e.ref)){continue};const choice=new CanonSubjectChoice();choice.ref=e.ref;choice.label=`${e.title}（本段事件）`;review.choices.push(choice)}
        result.subjectReview=review
      }
    }
    return result
  }
  /** Compatibility for callers which only need a locally parseable response. */
  async recoverable(story:string,source:string):Promise<CanonSavedResponse|undefined>{
    const saved=await this.archived(story,source);return saved?.ready?saved:undefined
  }
  async recordAttempt(input:CanonInput,model:string,raw:string,parentAttemptId:number=0,review:string='',resolved:string=''):Promise<number>{
    const db=await this.db()
    const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(!input.signature||input.signature!==await this.signature(tx,input.storyId,input.sourceId)){throw new Error('小说来源已变化，未保存过期资料')}
      if(parentAttemptId>0){
        const parent=await tx.querySql('SELECT id FROM canon_attempts WHERE id=? AND story_id=? AND source_id=? AND start_offset=? AND end_offset=? AND source_signature=?',
          [parentAttemptId,input.storyId,input.sourceId,input.start,input.end,input.signature])
        try{if(!parent.goToFirstRow()){throw new Error('待重发的归档已变化，请重新查看')}}finally{parent.close()}
        const latest=await tx.querySql('SELECT id FROM canon_attempts WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=? AND source_signature=? ORDER BY id DESC LIMIT 1',
          [input.storyId,input.sourceId,input.start,input.end,input.signature])
        try{if(!latest.goToFirstRow()||latest.getLong(0)!==parentAttemptId){throw new Error('待重发的归档已变化，请重新查看')}}finally{latest.close()}
      }
      const id=await tx.insert('canon_attempts',{story_id:input.storyId,source_id:input.sourceId,start_offset:input.start,end_offset:input.end,model:model,raw_json:raw,resolved_json:resolved,created_at:Date.now(),source_signature:input.signature,input_json:JSON.stringify(input),parent_attempt_id:parentAttemptId,review_json:review})
      if(parentAttemptId>0){await tx.execute("UPDATE canon_pending SET attempt_id=?,diagnostic_json='' WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=?",
        [id,input.storyId,input.sourceId,input.start,input.end])}
      await tx.commit();return id
    }catch(error){await tx.rollback();throw error as Error}
  }
  async reviewSubject(story:string,source:string,attemptId:number,index:number,subject:string):Promise<number>{
    const saved=await this.archived(story,source,true,attemptId)
    if(saved===undefined||saved.id!==attemptId||saved.subjectReview===undefined||saved.subjectReview.index!==index||
      !saved.subjectReview.choices.some((c)=>c.ref===subject)){throw new Error('待核对的主体或归档已变化，请重新查看')}
    const p=JSON.parse(JSON.stringify(readCanonResponse(saved.raw,await this.formatRules(story,source),saved.input.known,saved.input))) as CanonPlan
    const before=p.facts[index].subject;p.facts[index].subject=subject
    const raw=JSON.stringify(p)
    return await this.recordAttempt(saved.input,saved.model,raw,saved.id,JSON.stringify({kind:'subject-review',recordIndex:index,from:before,to:subject}))
  }
  /** In-app correction retains the paid response and pins the new pending revision atomically. */
  async reviewField(story:string,source:string,attemptId:number,value:string):Promise<number>{
    const saved=await this.archived(story,source,true,attemptId)
    if(saved===undefined||saved.id!==attemptId||!saved.fieldEditable){throw new Error('本项已变化或需要修改完整回复，请重新选择待补片段')}
    const root=readCanonResponse(saved.raw,await this.formatRules(story,source),saved.input.known,saved.input)
    const key=saved.issueSection==='entity'?'entities':saved.issueSection==='event'?'events':'facts'
    const row=saved.issueIndex<0?root:(root[key] as Record<string,Object>[])[saved.issueIndex]
    const field=saved.issueField
    if(['evidence','after','participants','aliases','entities','events','facts','complete','versions'].includes(field)){
      try{row[field]=JSON.parse(value) as Object}catch(_){throw new Error('列表请填写方括号格式，例如 [2,3] 或 ["e1"]；完成状态请填写 true 或 false')}
    }else{row[field]=value}
    return await this.recordAttempt(saved.input,saved.model,JSON.stringify(root),saved.id,JSON.stringify({kind:'field-review',section:saved.issueSection,index:saved.issueIndex,field:field}))
  }
  /** A missing response can still be repaired in-app; recreating its editor never calls a model. */
  async openMissingPending(story:string,source:string,attemptId:number):Promise<CanonSavedResponse|undefined>{
    const db=await this.db(),queue=await db.querySql('SELECT start_offset,end_offset FROM canon_pending WHERE story_id=? AND source_id=? AND attempt_id=?',[story,source,attemptId])
    let start=-1,end=0;try{if(queue.goToFirstRow()){start=queue.getLong(0);end=queue.getLong(1)}}finally{queue.close()}
    if(start<0){return undefined}
    const input=await this.captureNext(story,source,Math.max(256,end-start),end,start)
    if(input===undefined||input.start!==start||input.end!==end){throw new Error('该段原文已变化，请刷新')}
    const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(input.signature!==await this.signature(tx,story,source)){throw new Error('该段原文已变化，请刷新')}
      await this.checkInterval(tx,input)
      const existing=await tx.querySql('SELECT id FROM canon_attempts WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=? AND source_signature=? ORDER BY id DESC LIMIT 1',[story,source,start,end,input.signature])
      let id=0;try{if(existing.goToFirstRow()){id=existing.getLong(0)}}finally{existing.close()}
      if(id===0){id=await tx.insert('canon_attempts',{story_id:story,source_id:source,start_offset:start,end_offset:end,model:'',raw_json:'',created_at:Date.now(),source_signature:input.signature,input_json:JSON.stringify(input),parent_attempt_id:0,review_json:''})}
      await tx.execute('UPDATE canon_pending SET attempt_id=? WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=?',[id,story,source,start,end])
      await tx.commit();return await this.archived(story,source,true,id)
    }catch(error){await tx.rollback();throw error as Error}
  }
  async reviewResponse(story:string,source:string,attemptId:number,raw:string):Promise<number>{
    const saved=await this.archived(story,source,true,attemptId)
    if(saved===undefined||saved.id!==attemptId){throw new Error('待重发的归档已变化，请重新查看')}
    // A partial manual correction can be saved; the next local pass reports the next issue.
    return await this.recordAttempt(saved.input,saved.model,raw,saved.id,JSON.stringify({kind:'response-review'}))
  }
  /** The public pending-page action, scoped and archived like every other local correction. */
  async confirmCompletion(story:string,source:string,attemptId:number):Promise<number>{
    const saved=await this.archived(story,source,true,attemptId)
    if(saved===undefined||saved.id!==attemptId||!saved.completionReview){throw new Error('本段状态已变化，请刷新后检查具体资料')}
    const raw=canonCompletionReviewRaw(saved.raw,saved.input,await this.formatRules(story,source))
    return await this.recordAttempt(saved.input,saved.model,raw,saved.id,JSON.stringify({kind:'completion-confirmation',from:false,to:true}))
  }
  /** Keep the purchased reply available beside later form drafts, within the same source scope. */
  async originalResponse(story:string,source:string,attemptId:number):Promise<string>{
    const db=await this.db(),rows=await db.querySql(`WITH RECURSIVE history(id,parent_attempt_id,raw_json) AS (
      SELECT id,parent_attempt_id,raw_json FROM canon_attempts WHERE id=? AND story_id=? AND source_id=?
      UNION ALL SELECT a.id,a.parent_attempt_id,a.raw_json FROM canon_attempts a JOIN history h ON a.id=h.parent_attempt_id
      WHERE a.story_id=? AND a.source_id=? AND a.id<h.id)
      SELECT raw_json FROM history ORDER BY id LIMIT 1`,[attemptId,story,source,story,source])
    try{return rows.goToFirstRow()?rows.getString(0):''}finally{rows.close()}
  }
  async notePendingFailure(story:string,source:string,attemptId:number,reason:string,error?:Error):Promise<void>{
    const db=await this.db();await db.executeSql('UPDATE canon_pending SET reason=?,diagnostic_json=? WHERE story_id=? AND source_id=? AND attempt_id=?',[reason,canonErrorJson(error),story,source,attemptId])
  }
  /** Persist the hole and its paid response atomically. Only returned-content failures use this path. */
  async defer(input:CanonInput,attemptId:number,reason:string,error?:Error):Promise<void>{
    const db=await this.db();const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(!input.signature||input.signature!==await this.signature(tx,input.storyId,input.sourceId)){throw new Error('小说来源已变化，未保存过期资料')}
      const rows=await tx.querySql(`SELECT id FROM canon_attempts WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=?
        AND source_signature=? ORDER BY id DESC LIMIT 1`,[input.storyId,input.sourceId,input.start,input.end,input.signature])
      let latest=0;try{if(rows.goToFirstRow()){latest=rows.getLong(0)}}finally{rows.close()}
      if(latest!==attemptId||attemptId<1){throw new Error('待重发的归档已变化，请重新查看')}
      await this.checkInterval(tx,input)
      await tx.execute('INSERT OR REPLACE INTO canon_pending(story_id,source_id,start_offset,end_offset,attempt_id,reason,diagnostic_json) VALUES (?,?,?,?,?,?,?)',
        [input.storyId,input.sourceId,input.start,input.end,attemptId,reason,canonErrorJson(error)])
      await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
  private async checkInterval(tx:relationalStore.Transaction,input:CanonInput):Promise<void>{
    const cursor=await this.position(tx,input.storyId,input.sourceId,true)
    const rows=await tx.querySql(`SELECT
      (SELECT COUNT(*) FROM canon_batches WHERE story_id=? AND source_id=? AND is_complete=1 AND start_offset<? AND end_offset>?),
      (SELECT COUNT(*) FROM canon_pending WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=?)`,
      [input.storyId,input.sourceId,input.end,input.start,input.storyId,input.sourceId,input.start,input.end])
    let overlaps=0,pending=0;try{if(rows.goToFirstRow()){overlaps=rows.getLong(0);pending=rows.getLong(1)}}finally{rows.close()}
    if(overlaps>0||(input.start!==cursor&&pending!==1)){throw new Error('本段已处理或整理进度已变化，请刷新')}
  }
  async commit(input:CanonInput,raw:string,model:string):Promise<void>{
    const received=receiveCanonPlan(raw,input,await this.formatRules(input.storyId,input.sourceId)),plan=received.plan;const db=await this.db()
    const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      if(input.signature!==await this.signature(tx,input.storyId,input.sourceId)||!input.signature){throw new Error('小说来源已变化，未保存过期资料')}
      await this.checkInterval(tx,input)
      if(await this.sourceText(tx,input.storyId,input.sourceId,input.start,input.end)!==input.text){throw new Error('本段原文已变化')}
      // Resolve only IDs inside this source. Older IDs may have been deleted since capture.
      const entities=new Map<string,number>(),events=new Map<string,number>()
      for(const e of input.known.entities){entities.set(e.ref,Number(e.ref.substring(1)))}
      for(const e of input.known.events){events.set(e.ref,Number(e.ref.substring(1)))}
      const previous=await tx.querySql('SELECT id FROM canon_batches WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=? AND is_complete=0',
        [input.storyId,input.sourceId,input.start,input.end])
      let batch=0;try{if(previous.goToFirstRow()){batch=previous.getLong(0)}}finally{previous.close()}
      if(batch===0){batch=await tx.insert('canon_batches',{story_id:input.storyId,source_id:input.sourceId,start_offset:input.start,end_offset:input.end,model:model,created_at:Date.now(),adjustments_json:JSON.stringify(plan.adjustments),is_complete:received.complete?1:0})}
      const receipts:CanonReceipt[]=[]
      const stored=await tx.querySql('SELECT section,local_key,record_id,payload FROM canon_receipts WHERE story_id=? AND source_id=? AND batch_id=?',[input.storyId,input.sourceId,batch])
      try{if(stored.goToFirstRow()){do{const receipt:CanonReceipt={section:stored.getString(0),key:stored.getString(1),id:stored.getLong(2),payload:stored.getString(3)};receipts.push(receipt)}while(stored.goToNextRow())}}finally{stored.close()}
      // 旧归档仍保留旧事件编号；合并后重放时解析到同一来源的保留事件。
      const aliasRows=await tx.querySql('SELECT alias_id,target_id FROM canon_event_aliases WHERE story_id=? AND source_id=? AND alias_id IN (SELECT value FROM json_each(?))',
        [input.storyId,input.sourceId,JSON.stringify([...input.known.events.map((e)=>Number(e.ref.substring(1))),...receipts.filter((r)=>r.section==='event').map((r)=>r.id)])])
      const aliases=new Map<number,number>()
      try{if(aliasRows.goToFirstRow()){do{aliases.set(aliasRows.getLong(0),aliasRows.getLong(1))}while(aliasRows.goToNextRow())}}finally{aliasRows.close()}
      for(const entry of events.entries()){events.set(entry[0],aliases.get(entry[1])??entry[1])}
      for(const receipt of receipts){
        if(receipt.section==='entity'){
          const old=JSON.parse(receipt.payload) as CanonEntity,current=plan.entities.find((e)=>e.ref===receipt.key)
          if(current?.name===old.name&&current?.type===old.type){entities.set(receipt.key,receipt.id)}
        }else if(receipt.section==='event'){
          const old=JSON.parse(receipt.payload) as CanonEvent,current=plan.events.find((e)=>e.ref===receipt.key)
          if(current?.title===old.title&&current?.timeline===old.timeline){events.set(receipt.key,aliases.get(receipt.id)??receipt.id)}
        }
      }
      for(const e of plan.entities){
        const payload=JSON.stringify(e),receipt=receipts.find((r)=>r.section==='entity'&&r.key===e.ref)
        if(receipt?.payload===payload){continue}
        let id=entities.get(e.ref)
        // Archived requests were captured before the other pending ranges recovered.
        // Apply the same unique exact-name lookup used during capture, within this source.
        // An explicit new identity in a directory already containing that name stays separate.
        if(id===undefined&&!input.known.entities.some((known)=>known.name===e.name&&known.type===e.type)){
          const newer=await tx.querySql('SELECT id FROM canon_entities WHERE story_id=? AND source_id=? AND name=? AND entity_type=? ORDER BY id LIMIT 2',
            [input.storyId,input.sourceId,e.name,e.type])
          try{if(newer.goToFirstRow()){const candidate=newer.getLong(0);if(!newer.goToNextRow()){id=candidate;entities.set(e.ref,id)}}}finally{newer.close()}
        }
        if(id===undefined){id=await tx.insert('canon_entities',{story_id:input.storyId,source_id:input.sourceId,entity_type:e.type,name:e.name,aliases:JSON.stringify(e.aliases)});entities.set(e.ref,id)}
        else{
          const known=input.known.entities.find((v)=>v.ref===e.ref)??e
          const row=await tx.querySql('SELECT aliases FROM canon_entities WHERE id=? AND story_id=? AND source_id=?',[id,input.storyId,input.sourceId])
          let current:string[]=[];try{if(!row.goToFirstRow()){throw new Error('本段已处理或整理进度已变化，请刷新')};current=JSON.parse(row.getString(0)) as string[]}finally{row.close()}
          const aliases=Array.from(new Set<string>([...current,...known.aliases,...e.aliases,...(e.name!==known.name?[e.name]:[])]))
          await tx.execute('UPDATE canon_entities SET aliases=? WHERE id=? AND story_id=? AND source_id=?',[JSON.stringify(aliases),id,input.storyId,input.sourceId])
        }
        await this.evidence(tx,input,'entity',id,e.evidence);await this.terms(tx,input,'entity',id,`${e.name} ${e.aliases.join(' ')}`)
        await this.receipt(tx,input,batch,'entity',e.ref,id,payload)
      }
      await this.knownIdentityEvidence(tx,input,plan)
      for(const e of plan.events){
        const payload=JSON.stringify(e),receipt=receipts.find((r)=>r.section==='event'&&r.key===e.ref)
        if(receipt?.payload===payload){continue}
        let id=events.get(e.ref)
        const participants=e.participants.filter((ref)=>entities.has(ref)).map((ref)=>entities.get(ref)!)
        const participantLabels=e.participants.filter((ref)=>!entities.has(ref))
        const locationParts=canonReferenceParts(e.location,[...input.known.entities,...plan.entities])
        const afterLabels=e.after.filter((ref)=>!events.has(ref)&&!plan.events.some((event)=>event.ref===ref))
        const locations=Array.from(new Set<number>(locationParts.filter((ref)=>entities.has(ref)).map((ref)=>entities.get(ref)!)))
        const locationLabel=locationParts.length>1||locationParts.some((ref)=>!entities.has(ref))?locationParts.map((ref)=>
          [...input.known.entities,...plan.entities].find((entity)=>entity.ref===ref)?.name??ref).join('、'):''
        if(id===undefined){id=await tx.insert('canon_events',{story_id:input.storyId,source_id:input.sourceId,title:e.title,timeline:e.timeline,mode:e.mode,
          participants:JSON.stringify(participants),participant_labels:JSON.stringify(participantLabels),location_id:locations[0]??0,
          location_refs:JSON.stringify(locations),location_label:locationLabel,after_labels:JSON.stringify(afterLabels)});events.set(e.ref,id)}
        else{
          const row=await tx.querySql('SELECT participants,location_id,participant_labels,location_refs,location_label,after_labels FROM canon_events WHERE id=? AND story_id=? AND source_id=?',[id,input.storyId,input.sourceId])
          let current:number[]=[],labels:string[]=[],priorLocations:number[]=[],priorLabel='',priorAfter:string[]=[],location=0
          try{if(!row.goToFirstRow()){throw new Error('本段已处理或整理进度已变化，请刷新')};current=JSON.parse(row.getString(0)) as number[];location=row.getLong(1)
            labels=JSON.parse(row.getString(2)) as string[];priorLocations=JSON.parse(row.getString(3)) as number[];priorLabel=row.getString(4);priorAfter=JSON.parse(row.getString(5)) as string[]}finally{row.close()}
          const allParticipants=Array.from(new Set<number>([...current,...participants]))
          const allLocations=Array.from(new Set<number>([...priorLocations,...(location>0?[location]:[]),...locations]))
          const allLabels=Array.from(new Set<string>([...labels,...participantLabels]))
          const allLocationLabels=Array.from(new Set<string>([priorLabel,locationLabel].filter((label)=>label!==''))).join('；')
          await tx.execute('UPDATE canon_events SET participants=?,location_id=?,participant_labels=?,location_refs=?,location_label=?,after_labels=? WHERE id=? AND story_id=? AND source_id=?',
            [JSON.stringify(allParticipants),location||locations[0]||0,JSON.stringify(allLabels),JSON.stringify(allLocations),allLocationLabels,JSON.stringify(Array.from(new Set<string>([...priorAfter,...afterLabels]))),id,input.storyId,input.sourceId])
        }
        await tx.execute('INSERT OR REPLACE INTO canon_event_mentions(story_id,source_id,event_id,batch_id,timeline,mode) VALUES (?,?,?,?,?,?)',
          [input.storyId,input.sourceId,id,batch,e.timeline,e.mode])
        await this.evidence(tx,input,'event',id,e.evidence);await this.terms(tx,input,'event',id,`${e.title} ${participantLabels.join(' ')} ${locationLabel} ${afterLabels.join(' ')}`)
        await this.receipt(tx,input,batch,'event',e.ref,id,payload)
      }
      for(let eventIndex=0;eventIndex<plan.events.length;eventIndex++){const e=plan.events[eventIndex];for(const parent of e.after){
        if(!events.has(parent)){continue} // Retained as after_labels; never fabricate a chronology edge.
        if(parent!==e.ref&&events.get(parent)===events.get(e.ref)){continue} // 人工确认的重复事件折叠后不再建立自环。
        // Traverse ancestors of this parent only, rather than materializing all graph pairs.
        const cycle=await tx.querySql(`WITH RECURSIVE past(id) AS (SELECT ? UNION SELECT e.parent_id FROM canon_edges e JOIN past p ON e.child_id=p.id
          WHERE e.story_id=? AND e.source_id=?) SELECT id FROM past WHERE id=? LIMIT 1`,
          [events.get(parent)!,input.storyId,input.sourceId,events.get(e.ref)!])
        let invalid=false
        try{invalid=cycle.goToFirstRow()}finally{cycle.close()}
        if(invalid){received.complete=false;received.issues.push(new CanonResponseError(`事件“${e.title}”的前置事件“${parent}”使已有时间线形成循环；该关联尚未保存，请核对前置事件`,'event',received.eventIndexes[eventIndex],'after'));continue}
        await tx.execute('INSERT OR IGNORE INTO canon_edges(story_id,source_id,parent_id,child_id) VALUES (?,?,?,?)',
          [input.storyId,input.sourceId,events.get(parent)!,events.get(e.ref)!])
      }}
      // A reviewed response may remove a row. Remove that batch's former contribution too,
      // rather than leaving an invisible duplicate under its old array position.
      for(const receipt of receipts){if(receipt.section==='fact'&&!received.factIndexes.some((i)=>String(i)===receipt.key)){
        await tx.execute("DELETE FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='fact' AND record_id=?",[input.storyId,input.sourceId,receipt.id])
        await tx.execute("DELETE FROM canon_terms WHERE story_id=? AND source_id=? AND record_type='fact' AND record_id=?",[input.storyId,input.sourceId,receipt.id])
        await tx.execute('DELETE FROM canon_facts WHERE story_id=? AND source_id=? AND batch_id=? AND id=?',[input.storyId,input.sourceId,batch,receipt.id])
        await tx.execute("DELETE FROM canon_receipts WHERE story_id=? AND source_id=? AND batch_id=? AND section='fact' AND local_key=?",[input.storyId,input.sourceId,batch,receipt.key])
      }}
      for(let factIndex=0;factIndex<plan.facts.length;factIndex++){const f=plan.facts[factIndex]
        const key=String(received.factIndexes[factIndex]),payload=JSON.stringify(f),receipt=receipts.find((r)=>r.section==='fact'&&r.key===key)
        if(receipt?.payload===payload){continue}
        if(events.has(f.until)&&events.has(f.event)){
          const order=await tx.querySql(`WITH RECURSIVE past(id) AS (SELECT ? UNION SELECT e.parent_id FROM canon_edges e JOIN past p ON e.child_id=p.id
            WHERE e.story_id=? AND e.source_id=?) SELECT id FROM past WHERE id=? LIMIT 1`,
            [events.get(f.until)!,input.storyId,input.sourceId,events.get(f.event)!])
          let ordered=false
          try{ordered=order.goToFirstRow()}finally{order.close()}
          if(!ordered){received.complete=false;received.issues.push(new CanonResponseError(`资料“${f.predicate}”的结束事件“${f.until}”没有在生效事件“${f.event}”之后的依据；本项未保存，请核对结束事件或补全先后关系`,'fact',received.factIndexes[factIndex],'until'));continue}
        }
        const subjectLabel=entities.has(f.subject)||events.has(f.subject)?'':f.subject
        const objectLabel=entities.has(f.object)||events.has(f.object)?'':f.object,knowerLabel=entities.has(f.knower)?'':f.knower
        // Updating an already accepted item retains its identity; unchanged items (including manual edits) are untouched.
        if(receipt!==undefined){
          await tx.execute("DELETE FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='fact' AND record_id=?",[input.storyId,input.sourceId,receipt.id])
          await tx.execute("DELETE FROM canon_terms WHERE story_id=? AND source_id=? AND record_type='fact' AND record_id=?",[input.storyId,input.sourceId,receipt.id])
          await tx.execute('DELETE FROM canon_facts WHERE story_id=? AND source_id=? AND batch_id=? AND id=?',[input.storyId,input.sourceId,batch,receipt.id])
        }
        const values:relationalStore.ValuesBucket={story_id:input.storyId,source_id:input.sourceId,batch_id:batch,subject_id:entities.get(f.subject)??0,
          subject_event_id:events.get(f.subject)??0,predicate:f.predicate,
          value:f.value,object_id:entities.get(f.object)??0,object_event_id:events.get(f.object)??0,event_id:events.get(f.event)??0,until_id:events.get(f.until)??0,
          event_label:events.has(f.event)?'':f.event,until_label:events.has(f.until)?'':f.until,
          kind:f.kind,basis:f.basis,knower_id:entities.get(f.knower)??0,evidence_scope:f.evidenceScope,
          subject_label:subjectLabel,object_label:objectLabel,knower_label:knowerLabel}
        if(receipt!==undefined){values['id']=receipt.id}
        const id=await tx.insert('canon_facts',values)
        await this.factEvidence(tx,input,id,f);await this.terms(tx,input,'fact',id,`${f.predicate} ${f.value} ${subjectLabel} ${objectLabel} ${knowerLabel} ${events.has(f.event)?'':f.event} ${events.has(f.until)?'':f.until}`)
        await this.receipt(tx,input,batch,'fact',key,id,payload)
      }
      await tx.execute('UPDATE canon_batches SET is_complete=?,model=?,adjustments_json=? WHERE id=? AND story_id=? AND source_id=?',
        [received.complete?1:0,model,JSON.stringify(plan.adjustments),batch,input.storyId,input.sourceId])
      if(received.complete){await tx.execute('DELETE FROM canon_receipts WHERE story_id=? AND source_id=? AND batch_id=?',[input.storyId,input.sourceId,batch])}
      if(received.complete){await tx.execute('DELETE FROM canon_pending WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=?',
        [input.storyId,input.sourceId,input.start,input.end])}
      else{
        const attempt=await tx.querySql('SELECT id FROM canon_attempts WHERE story_id=? AND source_id=? AND start_offset=? AND end_offset=? AND source_signature=? ORDER BY id DESC LIMIT 1',
          [input.storyId,input.sourceId,input.start,input.end,input.signature])
        let id=0;try{if(attempt.goToFirstRow()){id=attempt.getLong(0)}}finally{attempt.close()}
        if(id===0){throw new Error('原作返回尚未归档，请先保存原回复')}
        const issue=received.issues[0]
        await tx.execute('INSERT OR REPLACE INTO canon_pending(story_id,source_id,start_offset,end_offset,attempt_id,reason,diagnostic_json) VALUES (?,?,?,?,?,?,?)',
          [input.storyId,input.sourceId,input.start,input.end,id,issue.message,canonErrorJson(issue as Error)])
      }
      // Local gap recovery belongs to the original task; do not replace its request budget with a new one-segment job.
      const jobRow=await tx.querySql('SELECT job_json FROM canon_jobs WHERE story_id=? AND source_id=?',[input.storyId,input.sourceId])
      let recoveredJob:CanonJob|undefined
      try{if(jobRow.goToFirstRow()){const job=JSON.parse(jobRow.getString(0)) as CanonJob
        if(received.complete&&input.start>=job.start&&input.end<=job.end&&(job.deferred??0)>0){job.committed++;job.deferred--;job.updatedAt=Date.now();recoveredJob=job}
      }}finally{jobRow.close()}
      if(recoveredJob!==undefined){await tx.execute('UPDATE canon_jobs SET job_json=? WHERE story_id=? AND source_id=? AND run_id=?',
        [JSON.stringify(recoveredJob),input.storyId,input.sourceId,recoveredJob.id])}
      await tx.commit()
    }catch(error){await tx.rollback();throw error instanceof Error?error:new Error('原作整理未能保存')}
    // The ordinary pending/editor path stays available after the valid records are committed.
    if(!received.complete){const issue=received.issues[0];throw new CanonResponseError(`有效资料已保存；${received.issues.length} 项仍需核对。${issue.message}`,issue.section,issue.recordIndex,issue.field)}
  }
  private async receipt(tx:relationalStore.Transaction,input:CanonInput,batch:number,section:string,key:string,id:number,payload:string):Promise<void>{
    await tx.execute('INSERT OR REPLACE INTO canon_receipts(story_id,source_id,batch_id,section,local_key,record_id,payload) VALUES (?,?,?,?,?,?,?)',
      [input.storyId,input.sourceId,batch,section,key,id,payload])
  }
  /** Repeated identity declarations and their direct mention citations are local work. */
  private async knownIdentityEvidence(tx:relationalStore.Transaction,input:CanonInput,plan:CanonPlan):Promise<void>{
    const terms=canonIdentityTerms(input)
    if(!input.known.entities.length){return}
    // Include conflicting names/aliases added since capture. All candidates stay
    // inside this source; deleted identities cannot return from archived input.
    const rows=await tx.querySql('SELECT id,entity_type,name,aliases FROM canon_entities '+
      'WHERE story_id=? AND source_id=? AND '+
      '(id IN (SELECT value FROM json_each(?)) OR name IN (SELECT value FROM json_each(?)) OR EXISTS '+
      '(SELECT 1 FROM json_each(canon_entities.aliases) WHERE value IN (SELECT value FROM json_each(?))))',
      [input.storyId,input.sourceId,JSON.stringify(input.known.entities.map((entity)=>Number(entity.ref.substring(1)))),JSON.stringify(terms),JSON.stringify(terms)])
    const directory:CanonEntity[]=[]
    try{if(rows.goToFirstRow()){do{
      const entity=new CanonEntity();entity.ref='E'+rows.getLong(0);entity.type=rows.getString(1) as CanonEntityType
      entity.name=rows.getString(2);entity.aliases=JSON.parse(rows.getString(3)) as string[];directory.push(entity)
    }while(rows.goToNextRow())}}finally{rows.close()}
    for(const mention of canonKnownMentions(input,directory,plan)){
      await this.evidence(tx,input,'entity',Number(mention.ref.substring(1)),mention.evidence)
    }
  }
  private async evidence(tx:relationalStore.Transaction,input:CanonInput,type:string,id:number,spans:number[]):Promise<void>{
    for(const spanId of spans){const s=input.spans.find((span)=>span.id===spanId)!
      await tx.execute('INSERT OR IGNORE INTO canon_evidence(story_id,source_id,record_type,record_id,start_offset,end_offset,quote) VALUES (?,?,?,?,?,?,?)',
        [input.storyId,input.sourceId,type,id,s.start,s.end,s.text])}
  }
  private async factEvidence(tx:relationalStore.Transaction,input:CanonInput,id:number,fact:CanonFact):Promise<void>{
    if(fact.evidenceScope==='direct'){await this.evidence(tx,input,'fact',id,fact.evidence);return}
    if(fact.evidenceScope==='previous_context'){
      await tx.execute('INSERT INTO canon_evidence(story_id,source_id,record_type,record_id,start_offset,end_offset,quote) VALUES (?,?,?,?,?,?,?)',
        [input.storyId,input.sourceId,'fact',id,input.previous.start,input.previous.end,input.previous.text]);return
    }
    // One exact source range per contextual fact avoids duplicating every paragraph.
    // This is a search/review scope, not an assertion that each sentence proves the fact.
    const spans=input.spans.filter((s)=>fact.evidence.includes(s.id))
    const start=fact.evidenceScope==='segment_context'?input.start:Math.min(...spans.map((s)=>s.start))
    const end=fact.evidenceScope==='segment_context'?input.end:Math.max(...spans.map((s)=>s.end))
    await tx.execute('INSERT INTO canon_evidence(story_id,source_id,record_type,record_id,start_offset,end_offset,quote) VALUES (?,?,?,?,?,?,?)',
      [input.storyId,input.sourceId,'fact',id,start,end,input.text.substring(start-input.start,end-input.start)])
  }
  private async terms(tx:relationalStore.Transaction,input:CanonInput,type:string,id:number,text:string):Promise<void>{
    const terms=canonTerms(text);if(terms.length===0){return}
    await tx.execute(`INSERT OR IGNORE INTO canon_terms(story_id,source_id,term,record_type,record_id)
      SELECT ?,?,value,?,? FROM json_each(?)`,[input.storyId,input.sourceId,type,id,JSON.stringify(terms)])
  }
  /** Event-linked versions remain separate. This list is evidence, never an instruction to advance gameplay. */
  async records(story:string,source:string,query:string='',limit:number=80,eventId:number=0,scope?:CanonRecordScope):Promise<CanonRecord[]>{
    const db=await this.db();const args:Array<string|number>=[story,source]
    let filter=''
    if(query.trim()){
      filter=` AND (instr(COALESCE(s.name,se.title,f.subject_label,''),?)>0 OR instr(COALESCE(s.aliases,''),?)>0 OR instr(f.value,?)>0 OR instr(f.predicate,?)>0 OR instr(COALESCE(o.name,oe.title,f.object_label,''),?)>0 OR instr(COALESCE(k.name,f.knower_label,''),?)>0)`
      for(let i=0;i<6;i++){args.push(query.trim())}
    }
    let prefix=''
    if((scope?.subjectId??0)>0){filter+=' AND f.subject_id=?';args.push(scope!.subjectId)}
    if((scope?.eventId??0)>0){filter+=' AND (f.event_id=? OR f.subject_event_id=?)';args.push(scope!.eventId,scope!.eventId)}
    if(eventId>0){
      prefix=`WITH RECURSIVE past(id) AS (SELECT id FROM canon_events WHERE id=? AND story_id=? AND source_id=? UNION
        SELECT e.parent_id FROM canon_edges e JOIN past p ON e.child_id=p.id WHERE e.story_id=? AND e.source_id=?) `
      args.unshift(eventId,story,source,story,source)
      // Unknown start is retained in the source archive, but is not evidence of applicability at this event.
      // A known end alone cannot prove the fact already applied at every earlier point.
      // Equal endpoints record a state inside the event, not after its completion;
      // archive/event browsing retains it while this state projection excludes it.
      filter+=` AND f.event_id IN (SELECT id FROM past) AND f.until_label='' AND (f.until_id=0 OR f.until_id NOT IN (SELECT id FROM past))`
      // A later observed version supersedes an older scalar attribute even when the novel never says "until".
      // Inference and character belief cannot replace explicit state; unrelated event branches cannot do so either.
      filter+=` AND CASE WHEN f.kind='attribute' THEN NOT EXISTS (
        WITH RECURSIVE later(id) AS (
          SELECT e.child_id FROM canon_edges e JOIN past p ON p.id=e.child_id
            WHERE e.story_id=f.story_id AND e.source_id=f.source_id AND e.parent_id=f.event_id
          UNION SELECT e.child_id FROM canon_edges e JOIN later l ON e.parent_id=l.id JOIN past p ON p.id=e.child_id
            WHERE e.story_id=f.story_id AND e.source_id=f.source_id)
        SELECT 1 FROM later l WHERE EXISTS (SELECT 1 FROM canon_facts newer
        WHERE newer.story_id=f.story_id AND newer.source_id=f.source_id AND newer.subject_id=f.subject_id AND newer.subject_event_id=f.subject_event_id AND newer.event_id=l.id
        AND newer.subject_label=f.subject_label AND newer.predicate=f.predicate AND newer.kind=f.kind AND newer.basis=f.basis AND newer.knower_id=f.knower_id AND newer.knower_label=f.knower_label
        AND newer.event_id<>f.event_id)) ELSE 1 END`
    }
    args.push(Math.max(1,Math.min(500,limit)))
    args.push(Math.max(0,scope?.offset??0))
    const rows=await db.querySql(`${prefix}SELECT f.id,COALESCE(s.name,se.title,f.subject_label,''),f.predicate,f.value,COALESCE(o.name,oe.title,f.object_label,''),f.kind,f.basis,f.event_id,
      COALESCE(t.title,f.event_label,''),COALESCE(m.timeline,t.timeline,''),COALESCE(m.mode,t.mode,'unknown'),f.until_id,COALESCE(k.name,f.knower_label,''),v.start_offset,v.end_offset,v.quote,f.evidence_scope,
      f.subject_label,f.object_label,f.knower_label,f.until_label
      FROM canon_facts f LEFT JOIN canon_entities s ON s.id=f.subject_id AND s.story_id=f.story_id AND s.source_id=f.source_id
      LEFT JOIN canon_events se ON se.id=f.subject_event_id AND se.story_id=f.story_id AND se.source_id=f.source_id
      LEFT JOIN canon_entities o ON o.id=f.object_id AND o.story_id=f.story_id AND o.source_id=f.source_id
      LEFT JOIN canon_events oe ON oe.id=f.object_event_id AND oe.story_id=f.story_id AND oe.source_id=f.source_id
      LEFT JOIN canon_entities k ON k.id=f.knower_id AND k.story_id=f.story_id AND k.source_id=f.source_id
      LEFT JOIN canon_events t ON t.id=f.event_id AND t.story_id=f.story_id AND t.source_id=f.source_id
      LEFT JOIN canon_event_mentions m ON m.event_id=f.event_id AND m.batch_id=f.batch_id AND m.story_id=f.story_id AND m.source_id=f.source_id
      JOIN canon_evidence v ON v.story_id=f.story_id AND v.source_id=f.source_id AND v.record_type='fact' AND v.record_id=f.id
      WHERE f.story_id=? AND f.source_id=? ${filter} ORDER BY ${eventId>0?"CASE WHEN f.kind='attribute' THEN 0 ELSE 1 END,f.id DESC":'f.id'},v.start_offset,v.end_offset LIMIT ? OFFSET ?`,args)
    const result:CanonRecord[]=[]
    try{if(rows.goToFirstRow()){do{
      const r=new CanonRecord();r.id=rows.getLong(0);r.subject=rows.getString(1);r.predicate=rows.getString(2);r.value=rows.getString(3)
      r.object=rows.getString(4);r.kind=rows.getString(5);r.basis=rows.getString(6);r.eventId=rows.getLong(7);r.event=rows.getString(8)
      r.timeline=rows.getString(9);r.mode=rows.getString(10);r.untilId=rows.getLong(11);r.knower=rows.getString(12)
      r.evidenceScope=rows.getString(16) as CanonEvidenceScope
      r.needsReview=((r.kind==='knowledge'||r.basis==='belief')&&r.knower==='')||r.evidenceScope!=='direct'||[17,18,19].some((index)=>rows.getString(index)!=='')
      r.until=rows.getString(20);r.timeUncertain=r.eventId===0||r.until!==''
      r.start=rows.getLong(13);r.end=rows.getLong(14);r.quote=rows.getString(15);result.push(r)
    }while(rows.goToNextRow())}}finally{rows.close()};return result
  }
}
