import { relationalStore } from '@kit.ArkData'
import { CanonEventBrief,CanonEventCandidate,CanonEventDetail,CanonEventQuote,CanonEventMerge,canonEventTitleSimilarity } from '../model/CanonEventReview'

interface EventSnapshot { events:Record<string,relationalStore.ValueType>[];facts:Record<string,relationalStore.ValueType>[];mentions:Record<string,relationalStore.ValueType>[];edges:Record<string,relationalStore.ValueType>[];evidence:Record<string,relationalStore.ValueType>[];terms:Record<string,relationalStore.ValueType>[];receipts:Record<string,relationalStore.ValueType>[];aliases:Record<string,relationalStore.ValueType>[];edits:Record<string,relationalStore.ValueType>[] }
interface MergeSnapshot { before:EventSnapshot;after:EventSnapshot }

export async function ensureCanonEventMaintenanceSchema(db:relationalStore.RdbStore):Promise<void>{
  await db.executeSql('CREATE TABLE IF NOT EXISTS canon_event_aliases(story_id TEXT NOT NULL,source_id TEXT NOT NULL,alias_id INTEGER NOT NULL,target_id INTEGER NOT NULL,PRIMARY KEY(story_id,source_id,alias_id))')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_event_alias_target ON canon_event_aliases(story_id,source_id,target_id)')
  await db.executeSql('CREATE TABLE IF NOT EXISTS canon_event_merges(id INTEGER PRIMARY KEY AUTOINCREMENT,story_id TEXT NOT NULL,source_id TEXT NOT NULL,keep_id INTEGER NOT NULL,removed_id INTEGER NOT NULL,title TEXT NOT NULL,snapshot_json TEXT NOT NULL,created_at INTEGER NOT NULL,undone INTEGER NOT NULL DEFAULT 0)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_event_merge_source ON canon_event_merges(story_id,source_id,id)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_canon_evidence_source_range ON canon_evidence(story_id,source_id,record_type,start_offset,end_offset,record_id)')
  for(const operation of ['DELETE','UPDATE']){
    await db.executeSql(`CREATE TRIGGER IF NOT EXISTS canon_event_review_source_${operation.toLowerCase()} AFTER ${operation} ON import_evidence_blocks
      ${operation==='UPDATE'?'WHEN OLD.digest<>NEW.digest OR OLD.start_offset<>NEW.start_offset OR OLD.end_offset<>NEW.end_offset OR NEW.is_complete=0':''} BEGIN
      DELETE FROM canon_event_aliases WHERE story_id=OLD.story_id AND source_id=OLD.source_id;
      DELETE FROM canon_event_merges WHERE story_id=OLD.story_id AND source_id=OLD.source_id; END`)
  }
}

/** 同一背景来源内的人工事件核对。候选扫描只读；合并及撤销均为本地事务。 */
export class CanonEventMaintenance {
  private db:relationalStore.RdbStore
  lastScanCount:number=0
  constructor(db:relationalStore.RdbStore){this.db=db}
  private async records(db:relationalStore.RdbStore|relationalStore.Transaction,sql:string,args:relationalStore.ValueType[]):Promise<Record<string,relationalStore.ValueType>[]>{
    const rs=await db.querySql(sql,args),result:Record<string,relationalStore.ValueType>[]=[]
    try{if(rs.goToFirstRow()){do{const row:Record<string,relationalStore.ValueType>={};for(let i=0;i<rs.columnCount;i++){
      const name=rs.getColumnName(i);if(rs.isColumnNull(i)){row[name]=null}else{const type=await rs.getColumnType(i);row[name]=type===1||type===2?rs.getDouble(i):rs.getString(i)}
    };result.push(row)}while(rs.goToNextRow())}}finally{rs.close()};return result
  }
  private async brief(db:relationalStore.RdbStore|relationalStore.Transaction,story:string,source:string,id:number):Promise<CanonEventBrief>{
    const rs=await db.querySql(`SELECT e.id,e.title,e.timeline,e.mode,
      COALESCE((SELECT group_concat(n.name,'、') FROM json_each(e.participants) p JOIN canon_entities n ON n.id=p.value AND n.story_id=e.story_id AND n.source_id=e.source_id),'')||
      CASE WHEN e.participant_labels='[]' THEN '' ELSE ' '||e.participant_labels END,
      COALESCE((SELECT name FROM canon_entities n WHERE n.id=e.location_id AND n.story_id=e.story_id AND n.source_id=e.source_id),e.location_label)
      FROM canon_events e WHERE e.story_id=? AND e.source_id=? AND e.id=?`,[story,source,id])
    try{if(!rs.goToFirstRow()){throw new Error('事件已变化，请刷新候选列表')};const result=new CanonEventBrief()
      result.id=rs.getLong(0);result.title=rs.getString(1);result.timeline=rs.getString(2);result.mode=rs.getString(3)
      result.participants=rs.getString(4);result.location=rs.getString(5);return result
    }finally{rs.close()}
  }
  async candidates(story:string,source:string,offset:number=0):Promise<CanonEventCandidate[]>{
    const rs=await this.db.querySql(`WITH page AS (
      SELECT a.record_id AS first_id,b.record_id AS second_id,
        COUNT(DISTINCT a.start_offset||':'||a.end_offset) AS overlap_count,
        SUM(CASE WHEN a.start_offset=b.start_offset AND a.end_offset=b.end_offset THEN 1 ELSE 0 END) AS exact_count
      FROM canon_evidence a JOIN canon_evidence b ON b.story_id=a.story_id AND b.source_id=a.source_id AND b.record_type='event'
        AND a.record_id<b.record_id AND a.start_offset<b.end_offset AND b.start_offset<a.end_offset
      JOIN canon_events x ON x.id=a.record_id AND x.story_id=a.story_id AND x.source_id=a.source_id
      JOIN canon_events y ON y.id=b.record_id AND y.story_id=b.story_id AND y.source_id=b.source_id AND y.timeline=x.timeline
      WHERE a.story_id=? AND a.source_id=? AND a.record_type='event'
      GROUP BY a.record_id,b.record_id ORDER BY a.record_id,b.record_id LIMIT 100 OFFSET ?
    )
    SELECT p.first_id,p.second_id,p.overlap_count,x.title,y.title,
      CASE WHEN p.exact_count>=2 AND x.mode=y.mode
        AND json_extract(x.participants,'$[0]')=json_extract(y.participants,'$[0]')
        AND json_extract(x.participants,'$[1]')=json_extract(y.participants,'$[1]')
        AND (p.exact_count=(SELECT COUNT(*) FROM canon_evidence WHERE story_id=x.story_id AND source_id=x.source_id AND record_type='event' AND record_id=x.id)
          OR p.exact_count=(SELECT COUNT(*) FROM canon_evidence WHERE story_id=y.story_id AND source_id=y.source_id AND record_type='event' AND record_id=y.id))
        THEN 1 ELSE 0 END
    FROM page p JOIN canon_events x ON x.id=p.first_id JOIN canon_events y ON y.id=p.second_id
    ORDER BY p.first_id,p.second_id`,[story,source,Math.max(0,offset)])
    // In the fallback, one record's passages are all present in the other. It may
    // describe a smaller action within the same scene, so only offer a comparison.
    const result:CanonEventCandidate[]=[]
    this.lastScanCount=0
    try{
      if(rs.goToFirstRow()){
        do{
          this.lastScanCount++
          const similarity=canonEventTitleSimilarity(rs.getString(3),rs.getString(4))
          if(similarity<0.35 && rs.getLong(5)===0){continue}
          const candidate=new CanonEventCandidate()
          candidate.first.id=rs.getLong(0)
          candidate.second.id=rs.getLong(1)
          candidate.sharedEvidence=rs.getLong(2)
          candidate.similarity=similarity
          candidate.evidenceMatch=similarity<0.35
          result.push(candidate)
        }while(rs.goToNextRow())
      }
    }finally{rs.close()}
    for(const candidate of result){
      candidate.first=await this.brief(this.db,story,source,candidate.first.id)
      candidate.second=await this.brief(this.db,story,source,candidate.second.id)
    }
    return result
  }
  async detail(story:string,source:string,id:number,offset:number=0):Promise<CanonEventDetail>{
    const result=new CanonEventDetail();result.event=await this.brief(this.db,story,source,id)
    const rs=await this.db.querySql("SELECT start_offset,end_offset,quote FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='event' AND record_id=? ORDER BY start_offset,end_offset LIMIT 31 OFFSET ?",[story,source,id,Math.max(0,offset)])
    try{if(rs.goToFirstRow()){do{const quote=new CanonEventQuote();quote.start=rs.getLong(0);quote.end=rs.getLong(1);quote.text=rs.getString(2);result.quotes.push(quote)}while(rs.goToNextRow())}}finally{rs.close()}
    result.more=result.quotes.length>30;if(result.more){result.quotes.pop()}
    const count=await this.db.querySql('SELECT COUNT(*) FROM canon_facts WHERE story_id=? AND source_id=? AND (event_id=? OR until_id=? OR subject_event_id=? OR object_event_id=?)',[story,source,id,id,id,id])
    try{if(count.goToFirstRow()){result.facts=count.getLong(0)}}finally{count.close()};return result
  }
  private async snapshot(tx:relationalStore.Transaction,story:string,source:string,keep:number,removed:number):Promise<EventSnapshot>{
    const scope=[story,source],ids=[keep,removed],both=[...scope,...ids]
    const events=await this.records(tx,'SELECT * FROM canon_events WHERE story_id=? AND source_id=? AND id IN (?,?) ORDER BY id',both)
    const facts=await this.records(tx,'SELECT * FROM canon_facts WHERE story_id=? AND source_id=? AND (event_id IN (?,?) OR until_id IN (?,?) OR subject_event_id IN (?,?) OR object_event_id IN (?,?)) ORDER BY id',[...scope,...ids,...ids,...ids,...ids])
    const mentions=await this.records(tx,'SELECT * FROM canon_event_mentions WHERE story_id=? AND source_id=? AND event_id IN (?,?) ORDER BY event_id,batch_id',both)
    const edges=await this.records(tx,'SELECT * FROM canon_edges WHERE story_id=? AND source_id=? AND (parent_id IN (?,?) OR child_id IN (?,?)) ORDER BY parent_id,child_id',[...scope,...ids,...ids])
    const evidence=await this.records(tx,"SELECT * FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='event' AND record_id IN (?,?) ORDER BY record_id,start_offset,end_offset",both)
    const terms=await this.records(tx,"SELECT * FROM canon_terms WHERE story_id=? AND source_id=? AND record_type='event' AND record_id IN (?,?) ORDER BY record_id,term",both)
    const receipts=await this.records(tx,"SELECT * FROM canon_receipts WHERE story_id=? AND source_id=? AND section='event' AND record_id IN (?,?) ORDER BY batch_id,local_key",both)
    const aliases=await this.records(tx,'SELECT * FROM canon_event_aliases WHERE story_id=? AND source_id=? AND (alias_id IN (?,?) OR target_id IN (?,?)) ORDER BY alias_id',[...scope,...ids,...ids])
    const editFields=['event_id','until_id','subject_event_id','object_event_id'],conditions:string[]=[],editArgs:relationalStore.ValueType[]=[...scope]
    for(const column of ['before_json','after_json']){for(const field of editFields){conditions.push(`json_extract(CASE WHEN json_valid(${column}) THEN ${column} ELSE '{}' END,'$.${field}') IN (?,?)`);editArgs.push(...ids)}}
    const edits=await this.records(tx,`SELECT * FROM memory_manual_edits WHERE scope='canon' AND owner=? AND source=? AND (${conditions.join(' OR ')}) ORDER BY id`,editArgs)
    return {events:events,facts:facts,mentions:mentions,edges:edges,evidence:evidence,terms:terms,receipts:receipts,aliases:aliases,edits:edits}
  }
  async merge(story:string,source:string,keep:number,removed:number):Promise<number>{
    if(!Number.isSafeInteger(keep)||!Number.isSafeInteger(removed)||keep<1||removed<1||keep===removed){throw new Error('请选择两个不同的事件')}
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const first=await this.brief(tx,story,source,keep),second=await this.brief(tx,story,source,removed)
      if(first.timeline!==second.timeline){throw new Error('两条事件属于不同时间线，请保留为独立事件')}
      const conflict=await tx.querySql('SELECT 1 FROM canon_event_mentions a JOIN canon_event_mentions b ON b.story_id=a.story_id AND b.source_id=a.source_id AND b.batch_id=a.batch_id WHERE a.story_id=? AND a.source_id=? AND a.event_id=? AND b.event_id=? AND (a.mode<>b.mode OR a.timeline<>b.timeline) LIMIT 1',[story,source,keep,removed])
      let conflicting=false;try{conflicting=conflict.goToFirstRow()}finally{conflict.close()}
      if(conflicting){throw new Error('同一段对这两个事件记录了不同的时态；请先核对事件是否确为同一件事')}
      const cycle=await tx.querySql(`WITH RECURSIVE mapped(parent,child) AS (SELECT CASE parent_id WHEN ? THEN ? ELSE parent_id END,CASE child_id WHEN ? THEN ? ELSE child_id END FROM canon_edges WHERE story_id=? AND source_id=?),
        reach(id) AS (SELECT child FROM mapped WHERE parent=? AND child<>parent UNION SELECT m.child FROM mapped m JOIN reach r ON m.parent=r.id WHERE m.parent<>m.child)
        SELECT 1 FROM reach WHERE id=? LIMIT 1`,[removed,keep,removed,keep,story,source,keep,keep])
      let cyclic=false;try{cyclic=cycle.goToFirstRow()}finally{cycle.close()}
      if(cyclic){throw new Error('两条事件之间还经过其他事件，合并会造成时间循环；请保留为独立事件')}
      const before=await this.snapshot(tx,story,source,keep,removed),a=before.events.find((v)=>v['id']===keep)!,b=before.events.find((v)=>v['id']===removed)!
      const union=(field:string):string=>JSON.stringify(Array.from(new Set<Object>([...JSON.parse(a[field] as string) as Object[],...JSON.parse(b[field] as string) as Object[]])))
      const locations=Array.from(new Set<number>([...JSON.parse(union('location_refs')) as number[],Number(a['location_id']),Number(b['location_id'])].filter((value)=>value>0)))
      await tx.execute('UPDATE canon_events SET participants=?,participant_labels=?,location_refs=?,location_id=?,location_label=?,after_labels=? WHERE story_id=? AND source_id=? AND id=?',
        [union('participants'),union('participant_labels'),JSON.stringify(locations),Number(a['location_id'])||Number(b['location_id']),Array.from(new Set<string>([a['location_label'] as string,b['location_label'] as string].filter((v)=>!!v))).join('；'),union('after_labels'),story,source,keep])
      for(const field of ['event_id','until_id','subject_event_id','object_event_id']){await tx.execute(`UPDATE canon_facts SET ${field}=? WHERE story_id=? AND source_id=? AND ${field}=?`,[keep,story,source,removed])}
      await tx.execute('INSERT OR IGNORE INTO canon_event_mentions SELECT story_id,source_id,?,batch_id,timeline,mode FROM canon_event_mentions WHERE story_id=? AND source_id=? AND event_id=?',[keep,story,source,removed])
      await tx.execute('INSERT OR IGNORE INTO canon_edges SELECT story_id,source_id,CASE parent_id WHEN ? THEN ? ELSE parent_id END,CASE child_id WHEN ? THEN ? ELSE child_id END FROM canon_edges WHERE story_id=? AND source_id=? AND (parent_id=? OR child_id=?) AND CASE parent_id WHEN ? THEN ? ELSE parent_id END<>CASE child_id WHEN ? THEN ? ELSE child_id END',[removed,keep,removed,keep,story,source,removed,removed,removed,keep,removed,keep])
      await tx.execute('DELETE FROM canon_edges WHERE story_id=? AND source_id=? AND (parent_id=? OR child_id=?)',[story,source,removed,removed])
      await tx.execute("INSERT OR IGNORE INTO canon_evidence SELECT story_id,source_id,record_type,?,start_offset,end_offset,quote FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='event' AND record_id=?",[keep,story,source,removed])
      await tx.execute("INSERT OR IGNORE INTO canon_terms SELECT story_id,source_id,term,record_type,? FROM canon_terms WHERE story_id=? AND source_id=? AND record_type='event' AND record_id=?",[keep,story,source,removed])
      await tx.execute("UPDATE canon_receipts SET record_id=? WHERE story_id=? AND source_id=? AND section='event' AND record_id=?",[keep,story,source,removed])
      await tx.execute('UPDATE canon_event_aliases SET target_id=? WHERE story_id=? AND source_id=? AND target_id=?',[keep,story,source,removed])
      await tx.execute('INSERT INTO canon_event_aliases(story_id,source_id,alias_id,target_id) VALUES (?,?,?,?)',[story,source,removed,keep])
      for(const field of ['event_id','until_id','subject_event_id','object_event_id']){
        for(const column of ['before_json','after_json']){await tx.execute(`UPDATE memory_manual_edits SET ${column}=json_set(${column},'$.${field}',?) WHERE scope='canon' AND owner=? AND source=? AND json_valid(${column}) AND json_extract(${column},'$.${field}')=?`,[keep,story,source,removed])}
      }
      await tx.execute("DELETE FROM canon_evidence WHERE story_id=? AND source_id=? AND record_type='event' AND record_id=?",[story,source,removed])
      await tx.execute("DELETE FROM canon_terms WHERE story_id=? AND source_id=? AND record_type='event' AND record_id=?",[story,source,removed])
      await tx.execute('DELETE FROM canon_events WHERE story_id=? AND source_id=? AND id=?',[story,source,removed])
      const after=await this.snapshot(tx,story,source,keep,removed),snapshot:MergeSnapshot={before:before,after:after}
      const id=await tx.insert('canon_event_merges',{story_id:story,source_id:source,keep_id:keep,removed_id:removed,title:first.title,snapshot_json:JSON.stringify(snapshot),created_at:Date.now(),undone:0})
      await tx.commit();return id
    }catch(error){await tx.rollback();throw error as Error}
  }
  async history(story:string,source:string):Promise<CanonEventMerge[]>{
    const rs=await this.db.querySql('SELECT id,keep_id,removed_id,title,undone FROM canon_event_merges WHERE story_id=? AND source_id=? ORDER BY id DESC LIMIT 20',[story,source]),result:CanonEventMerge[]=[]
    try{if(rs.goToFirstRow()){do{const row=new CanonEventMerge();row.id=rs.getLong(0);row.keep=rs.getLong(1);row.removed=rs.getLong(2);row.title=rs.getString(3);row.undone=rs.getLong(4)!==0;result.push(row)}while(rs.goToNextRow())}}finally{rs.close()};return result
  }
  async undo(story:string,source:string,id:number):Promise<void>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const rows=await tx.querySql('SELECT keep_id,removed_id,snapshot_json,undone FROM canon_event_merges WHERE story_id=? AND source_id=? AND id=?',[story,source,id])
      let keep=0,removed=0,snapshot:MergeSnapshot|undefined
      try{if(!rows.goToFirstRow()||rows.getLong(3)!==0){throw new Error('合并记录不存在或已经撤销')};keep=rows.getLong(0);removed=rows.getLong(1);snapshot=JSON.parse(rows.getString(2)) as MergeSnapshot}finally{rows.close()}
      const current=await this.snapshot(tx,story,source,keep,removed)
      if(JSON.stringify(current)!==JSON.stringify(snapshot.after)){throw new Error('这些事件或关联资料在合并后又有修改，不能用旧快照覆盖；可在资料管理中核对当前内容，或先撤销后续合并')}
      // 删除当前涉及两条事件的贡献，再按快照恢复；其他背景及其他资料不变。
      for(const row of current.facts){await tx.execute('DELETE FROM canon_facts WHERE story_id=? AND source_id=? AND id=?',[story,source,Number(row['id'])])}
      for(const row of current.edits){await tx.execute('DELETE FROM memory_manual_edits WHERE id=? AND scope=\'canon\' AND owner=? AND source=?',[Number(row['id']),story,source])}
      await tx.execute("DELETE FROM canon_receipts WHERE story_id=? AND source_id=? AND section='event' AND record_id IN (?,?)",[story,source,keep,removed])
      await tx.execute('DELETE FROM canon_edges WHERE story_id=? AND source_id=? AND (parent_id IN (?,?) OR child_id IN (?,?))',[story,source,keep,removed,keep,removed])
      for(const table of ['canon_evidence','canon_terms']){await tx.execute(`DELETE FROM ${table} WHERE story_id=? AND source_id=? AND record_type='event' AND record_id IN (?,?)`,[story,source,keep,removed])}
      await tx.execute('DELETE FROM canon_event_aliases WHERE story_id=? AND source_id=? AND (alias_id IN (?,?) OR target_id IN (?,?))',[story,source,keep,removed,keep,removed])
      await tx.execute('DELETE FROM canon_events WHERE story_id=? AND source_id=? AND id IN (?,?)',[story,source,keep,removed])
      const before=snapshot.before
      for(const entry of [['canon_events',before.events],['canon_facts',before.facts],['canon_event_mentions',before.mentions],['canon_edges',before.edges],['canon_evidence',before.evidence],['canon_terms',before.terms],['canon_receipts',before.receipts],['canon_event_aliases',before.aliases],['memory_manual_edits',before.edits]] as [string,Record<string,relationalStore.ValueType>[]][]){
        for(const row of entry[1]){await tx.insert(entry[0],row as relationalStore.ValuesBucket)}
      }
      await tx.execute('UPDATE canon_event_merges SET undone=1 WHERE story_id=? AND source_id=? AND id=?',[story,source,id]);await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
}
