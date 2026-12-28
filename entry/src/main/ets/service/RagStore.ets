import { relationalStore } from '@kit.ArkData'
import { ChatMessage } from '../model/ChatMessage'
import { ensureImportEvidenceSchema, completeImportBlocks } from './ImportEvidenceSchema'
import { NovelProgress } from '../model/NovelProgress'
import { NovelChapterHeading, novelChapterNumber, nextNovelChapter } from '../model/NovelChapterWindow'
import { PROSE_MEMORY_BLOCK_SCHEMA, proseMemoryEligible } from './ProseMemoryPolicy'
import { ensureCanonSchema, canonTerms } from './CanonKnowledgeStore'
import { worldbookReferenceReplySql,worldbookReferenceInputSql } from './WorldbookMemoryScope'

export type RagSourceKind = 'novel' | 'user' | 'assistant'

export class RagPassage {
  id: number = 0
  storyId: string = ''
  conversationId: string = ''
  sourceKey: string = ''
  sourceKind: RagSourceKind = 'novel'
  messageId: number = 0
  sequenceNo: number = 0
  startOffset: number = 0
  endOffset: number = 0
  text: string = ''
  score: number = 0
  selectionReason: string = '词语相关'
}

/** 全文均保存；只有检索结果有预算，不用摘要替代原文或删除聊天历史。 */
export function splitRagText(text: string, maximum: number = 800, overlap: number = 100): RagPassage[] {
  if (maximum < 32 || overlap < 0 || overlap >= maximum) { throw new Error('原文分段预算无效') }
  const boundaries: number[] = [0]
  const chapters = /^\s*第[零〇一二三四五六七八九十百千万两\d]+[章回节卷][^\r\n]*/gm
  let heading = chapters.exec(text)
  while (heading !== null) {
    if (heading.index > 0) { boundaries.push(heading.index) }
    heading = chapters.exec(text)
  }
  boundaries.push(text.length)
  const result: RagPassage[] = []
  for (let index = 0; index + 1 < boundaries.length; index++) {
    const offset = boundaries[index]
    for (const passage of splitRagSection(text.substring(offset, boundaries[index + 1]), maximum, overlap)) {
      passage.startOffset += offset
      passage.endOffset += offset
      result.push(passage)
    }
  }
  return result
}

function splitRagSection(text: string, maximum: number, overlap: number): RagPassage[] {
  const result: RagPassage[] = []
  let start = 0
  while (start < text.length) {
    let end = Math.min(text.length, start + maximum)
    if (end < text.length) {
      const boundary = text.substring(start, end).search(/[。！？\n][^。！？\n]*$/)
      if (boundary >= maximum / 2) { end = start + boundary + 1 }
      if (end > 0 && /[\uD800-\uDBFF]/.test(text.charAt(end - 1))) { end-- }
    }
    const passage = new RagPassage()
    passage.startOffset = start
    passage.endOffset = end
    passage.text = text.substring(start, end)
    if (passage.text.trim().length > 0) { result.push(passage) }
    if (end === text.length) { break }
    start = Math.max(start + 1, end - overlap)
    if (/[\uDC00-\uDFFF]/.test(text.charAt(start))) { start++ }
  }
  return result
}

/** “本会话设定”出现在提问/通用后缀中不等于一条设定声明。 */
function isSettingStatement(text: string): boolean {
  return /(?:^|\n)\s*(?:(?:本会话|本次会话)(?:新增|更正|更新)?设定|(?:新增|更正|更新)(?:本会话|本次会话)?设定|设定)\s*[：:]|改为|改成|更正.{0,20}(?:编号|名字|年龄)|决定\s*[：:]/.test(text)
}

export function ragTerms(text: string): Map<string, number> {
  const result = new Map<string, number>()
  const words = text.toLowerCase().match(/[a-z0-9_]{2,}|[\u4e00-\u9fff]+/g) ?? []
  const noise = ['什么', '怎么', '这个', '那个', '一个', '没有', '可以', '继续', '请问', '的是', '是谁', '为什么', '这里', '我们', '他们', '自己']
  for (const word of words) {
    if (/^[a-z0-9_]+$/.test(word)) { result.set(word, (result.get(word) ?? 0) + 1); continue }
    for (let index = 0; index + 1 < word.length; index++) {
      const term = word.substring(index, index + 2)
      if (noise.indexOf(term) < 0) { result.set(term, (result.get(term) ?? 0) + 1) }
    }
  }
  return result
}

/** Rebuild only this conversation's derived cache, inside the caller's transaction. */
export async function rebuildConversationRagIn(tx:relationalStore.Transaction,storyId:string,conversationId:string):Promise<number>{
  await tx.execute(`DELETE FROM rag_terms WHERE passage_id IN(SELECT id FROM rag_passages WHERE conversation_id=?)`,[conversationId])
  await tx.execute(`DELETE FROM rag_passages WHERE conversation_id=? AND (story_id<>? OR NOT EXISTS
    (SELECT 1 FROM messages m WHERE m.id=rag_passages.message_id AND m.conversation_id=? AND m.is_error=0))`,[conversationId,storyId,conversationId])
  let after=0;let count=0
  while(true){
    const rows=await tx.querySql('SELECT id,content,role,timestamp FROM messages WHERE conversation_id=? AND is_error=0 AND id>? ORDER BY id LIMIT 20',[conversationId,after])
    const messages:ChatMessage[]=[]
    try{if(rows.goToFirstRow()){do{messages.push(new ChatMessage(rows.getString(1),rows.getString(2)==='user'?'user':'assistant',rows.getLong(3),rows.getLong(0)))}while(rows.goToNextRow())}}finally{rows.close()}
    if(!messages.length){break}
    for(const message of messages){
      const expected=splitRagText(message.content)
      const cached=await tx.querySql(`SELECT id,start_offset,end_offset,text,message_timestamp,source_kind,source_key FROM rag_passages
        WHERE story_id=? AND conversation_id=? AND message_id=? ORDER BY start_offset,id`,[storyId,conversationId,message.id])
      const ids:number[]=[];let equal=true;let index=0
      try{if(cached.goToFirstRow()){do{const p=expected[index++];ids.push(cached.getLong(0))
        if(p===undefined||cached.getLong(1)!==p.startOffset||cached.getLong(2)!==p.endOffset||cached.getString(3)!==p.text||
          cached.getLong(4)!==message.timestamp||cached.getString(5)!==message.role||cached.getString(6)!==`message:${message.id}`){equal=false}
      }while(cached.goToNextRow())}}finally{cached.close()}
      if(index!==expected.length){equal=false}
      if(!equal){
        await tx.execute('DELETE FROM rag_passages WHERE story_id=? AND conversation_id=? AND message_id=?',[storyId,conversationId,message.id]);ids.splice(0)
        for(const p of expected){ids.push(await tx.insert('rag_passages',{story_id:storyId,conversation_id:conversationId,source_key:`message:${message.id}`,
          source_kind:message.role,message_id:message.id,message_timestamp:message.timestamp,sequence_no:message.id,start_offset:p.startOffset,end_offset:p.endOffset,text:p.text}))}
      }
      for(let i=0;i<ids.length;i++){
        const terms=Array.from(ragTerms(expected[i].text).entries())
        for(let start=0;start<terms.length;start+=150){const batch=terms.slice(start,start+150);const args:Array<string|number>=[]
          for(const term of batch){args.push(ids[i],term[0],term[1])}
          await tx.execute(`INSERT INTO rag_terms(passage_id,term,frequency) VALUES ${batch.map(()=>'(?,?,?)').join(',')}`,args)
        }
      }
      count++;after=message.id
    }
  }
  return count
}

/** RDB 倒排字词索引。原文来源、会话边界和编辑失效均在检索时校验。 */
export class RagStore {
  private readonly context: Context
  private readonly name: string
  private database: relationalStore.RdbStore | undefined

  constructor(context: Context, name: string = 'novelforge.db') {
    if (!/^[a-zA-Z0-9_-]+\.db$/.test(name)) { throw new Error('数据库名称无效') }
    this.context = context
    this.name = name
  }

  async init(): Promise<void> {
    if (this.database !== undefined) { return }
    const db = await relationalStore.getRdbStore(this.context, { name: this.name, securityLevel: relationalStore.SecurityLevel.S1 })
    await db.executeSql("CREATE TABLE IF NOT EXISTS rag_passages (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, conversation_id TEXT NOT NULL DEFAULT '', source_key TEXT NOT NULL, source_kind TEXT NOT NULL, message_id INTEGER NOT NULL DEFAULT 0, message_timestamp INTEGER NOT NULL DEFAULT 0, sequence_no INTEGER NOT NULL DEFAULT 0, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, text TEXT NOT NULL, UNIQUE(story_id, conversation_id, source_key, start_offset))")
    try { await db.executeSql('ALTER TABLE rag_passages ADD COLUMN message_timestamp INTEGER NOT NULL DEFAULT 0') } catch (_) {}
    await db.executeSql('CREATE TABLE IF NOT EXISTS rag_terms (passage_id INTEGER NOT NULL, term TEXT NOT NULL, frequency INTEGER NOT NULL, PRIMARY KEY(passage_id, term))')
    await db.executeSql('CREATE INDEX IF NOT EXISTS idx_rag_term ON rag_terms(term, passage_id)')
    await db.executeSql('CREATE INDEX IF NOT EXISTS idx_rag_scope ON rag_passages(story_id, conversation_id, source_kind, message_id)')
    await db.executeSql('CREATE INDEX IF NOT EXISTS idx_rag_conversation ON rag_passages(conversation_id, id)')
    await db.executeSql('CREATE INDEX IF NOT EXISTS idx_rag_novel_position ON rag_passages(story_id, source_kind, conversation_id, start_offset, id)')
    await db.executeSql("CREATE INDEX IF NOT EXISTS idx_rag_chapter_heading ON rag_passages(story_id,start_offset,id) WHERE source_kind='novel' AND conversation_id='' AND LTRIM(SUBSTR(text,1,180),CHAR(32,9,10,13,12288,160,65279)) GLOB '第*[章回节卷]*'")
    await db.executeSql('CREATE TABLE IF NOT EXISTS rag_import_versions (story_id TEXT NOT NULL, source_id TEXT NOT NULL, version INTEGER NOT NULL, PRIMARY KEY(story_id, source_id))')
    await db.executeSql(PROSE_MEMORY_BLOCK_SCHEMA)
    await ensureImportEvidenceSchema(db)
    await ensureCanonSchema(db)
    this.database = db
  }

  async indexSource(storyId: string, conversationId: string, sourceKey: string, sourceKind: RagSourceKind,
    text: string, sequenceNo: number = 0, globalOffset: number = 0, messageId: number = 0, messageTimestamp: number = 0): Promise<void> {
    if (!storyId.trim() || !sourceKey.trim() || !Number.isSafeInteger(globalOffset) || globalOffset < 0) { throw new Error('RAG 来源信息无效') }
    const db = await this.db()
    await this.removeSource(storyId, conversationId, sourceKey)
    for (const passage of splitRagText(text)) {
      const id = await db.insert('rag_passages', {
        story_id: storyId, conversation_id: conversationId, source_key: sourceKey, source_kind: sourceKind,
        message_id: messageId, message_timestamp: messageTimestamp, sequence_no: sequenceNo, start_offset: globalOffset + passage.startOffset,
        end_offset: globalOffset + passage.endOffset, text: passage.text
      })
      const rows: string[] = []
      const args: Array<string | number> = []
      ragTerms(passage.text).forEach((frequency: number, term: string) => {
        rows.push('(?, ?, ?)'); args.push(id, term, frequency)
      })
      // 批量参数化写入；不把原文/模型产物当成 SQL。
      for (let offset = 0; offset < rows.length; offset += 150) {
        await db.executeSql(`INSERT INTO rag_terms(passage_id, term, frequency) VALUES ${rows.slice(offset, offset + 150).join(',')}`, args.slice(offset * 3, (offset + 150) * 3))
      }
    }
  }

  async indexMessage(storyId: string, conversationId: string, message: ChatMessage): Promise<void> {
    if (message.isError) { await this.removeSource(storyId, conversationId, `message:${message.id}`); return }
    await this.indexSource(storyId, conversationId, `message:${message.id}`, message.role, message.content, message.id, 0, message.id, message.timestamp)
  }

  async synchronizeMessages(storyId: string, conversationId: string): Promise<void> {
    const db = await this.db()
    let after=-1
    // Bound the history held in memory and release the write transaction after
    // each page. Authority, comparison and repair share the same snapshot.
    while(true){
      const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
      const messages:ChatMessage[]=[]
      try {
        if(after===-1){
          await tx.execute('DELETE FROM rag_terms WHERE passage_id IN (SELECT p.id FROM rag_passages p WHERE p.conversation_id = ? AND p.message_id > 0 AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.id = p.message_id AND m.conversation_id = p.conversation_id AND m.is_error = 0))', [conversationId])
          await tx.execute('DELETE FROM rag_passages WHERE conversation_id = ? AND message_id > 0 AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.id = rag_passages.message_id AND m.conversation_id = rag_passages.conversation_id AND m.is_error = 0)', [conversationId])
        }
        const rs=await tx.querySql('SELECT id,content,role,timestamp,is_error FROM messages WHERE conversation_id=? AND id>? ORDER BY id LIMIT 20',[conversationId,after])
        try{if(rs.goToFirstRow()){do{
          messages.push(new ChatMessage(rs.getString(1),rs.getString(2)==='user'?'user':'assistant',rs.getLong(3),rs.getLong(0),rs.getLong(4)===1))
        }while(rs.goToNextRow())}}finally{rs.close()}
        for(const message of messages){await this.synchronizeMessageIn(tx,storyId,conversationId,message)}
        await tx.commit()
      }catch(error){
        await tx.rollback();throw new Error(error instanceof Error?error.message:String(error))
      }
      if(!messages.length){break}
      after=messages[messages.length-1].id
    }
  }

  /** Derived fragments must match the expected split, not merely reach the end.
   * Keep healthy IDs stable; replace only this message's damaged cache atomically.
   */
  private async synchronizeMessageIn(tx:relationalStore.Transaction,storyId:string,conversationId:string,message:ChatMessage):Promise<void>{
    const expected=message.isError?[]:splitRagText(message.content)
    const terms=expected.map((p)=>Array.from(ragTerms(p.text).entries()))
    const current=await tx.querySql(`SELECT p.text,p.start_offset,p.end_offset,p.message_timestamp,p.source_kind,p.source_key,p.sequence_no,
      (SELECT COUNT(*) FROM rag_terms t WHERE t.passage_id=p.id)
      FROM rag_passages p WHERE p.conversation_id=? AND p.message_id=? AND p.story_id=? ORDER BY p.start_offset,p.id`,[conversationId,message.id,storyId])
    let equal=true,index=0
    try{if(current.goToFirstRow()){do{
      const p=expected[index]
      if(p===undefined||current.getString(0)!==p.text||current.getLong(1)!==p.startOffset||current.getLong(2)!==p.endOffset||
        current.getLong(3)!==message.timestamp||current.getString(4)!==message.role||current.getString(5)!==`message:${message.id}`||
        current.getLong(6)!==message.id||current.getLong(7)!==terms[index].length){equal=false}
      index++
    }while(current.goToNextRow())}}finally{current.close()}
    if(equal&&index===expected.length){return}
    await tx.execute('DELETE FROM rag_terms WHERE passage_id IN(SELECT id FROM rag_passages WHERE story_id=? AND conversation_id=? AND message_id=?)',[storyId,conversationId,message.id])
    await tx.execute('DELETE FROM rag_passages WHERE story_id=? AND conversation_id=? AND message_id=?',[storyId,conversationId,message.id])
    for(let i=0;i<expected.length;i++){
      const p=expected[i],id=await tx.insert('rag_passages',{story_id:storyId,conversation_id:conversationId,source_key:`message:${message.id}`,
        source_kind:message.role,message_id:message.id,message_timestamp:message.timestamp,sequence_no:message.id,start_offset:p.startOffset,end_offset:p.endOffset,text:p.text})
      for(let offset=0;offset<terms[i].length;offset+=150){
        const batch=terms[i].slice(offset,offset+150),args:Array<string|number>=[]
        for(const term of batch){args.push(id,term[0],term[1])}
        await tx.execute(`INSERT INTO rag_terms(passage_id,term,frequency) VALUES ${batch.map(()=>'(?,?,?)').join(',')}`,args)
      }
    }
  }

  /** 选择器使用的本分支原始消息窗口；只读已保存消息，不把摘要或模型推断伪装成证据。 */
  async recentConversationPassages(storyId: string, conversationId: string, beforeMessageId: number, limit: number = 12): Promise<RagPassage[]> {
    if (!storyId.trim() || !conversationId.trim() || !Number.isSafeInteger(beforeMessageId) || beforeMessageId <= 0 ||
      !Number.isSafeInteger(limit) || limit < 1 || limit > 32) { throw new Error('本分支资料窗口参数无效') }
    const db = await this.db()
    const rows = await db.querySql(`SELECT p.id,p.story_id,p.conversation_id,p.source_key,p.source_kind,p.message_id,p.sequence_no,p.start_offset,p.end_offset,p.text
      FROM rag_passages p WHERE p.story_id=? AND p.conversation_id=? AND p.message_id>0 AND p.message_id<=?
      AND p.source_kind IN('user','assistant')
      AND p.id=(SELECT MIN(first.id) FROM rag_passages first WHERE first.story_id=p.story_id AND first.conversation_id=p.conversation_id AND first.message_id=p.message_id)
      AND EXISTS(SELECT 1 FROM messages m WHERE m.id=p.message_id AND m.conversation_id=p.conversation_id AND m.is_error=0 AND m.timestamp=p.message_timestamp
        AND NOT ${worldbookReferenceReplySql('m')} AND NOT ${worldbookReferenceInputSql()})
      ORDER BY p.message_id DESC LIMIT ?`, [storyId,conversationId,beforeMessageId,limit])
    const result: RagPassage[] = []
    try { if (rows.goToFirstRow()) { do {
      const item = new RagPassage(); item.id=rows.getLong(0); item.storyId=rows.getString(1); item.conversationId=rows.getString(2)
      item.sourceKey=rows.getString(3); item.sourceKind=rows.getString(4) as RagSourceKind; item.messageId=rows.getLong(5)
      item.sequenceNo=rows.getLong(6); item.startOffset=rows.getLong(7); item.endOffset=rows.getLong(8); item.text=rows.getString(9)
      item.selectionReason='当前游玩线已保存的原始消息'; result.push(item)
    } while (rows.goToNextRow()) } } finally { rows.close() }
    return result.sort((a,b)=>a.messageId-b.messageId || a.startOffset-b.startOffset || a.id-b.id)
  }

  /** 本线原始消息独立检索，避免整本小说的高分结果挤掉尚未结构化的旧经历。 */
  async relevantConversationPassages(storyId:string,conversationId:string,beforeMessageId:number,query:string):Promise<RagPassage[]> {
    if(!storyId||!conversationId||!Number.isSafeInteger(beforeMessageId)||beforeMessageId<=0){return []}
    const terms=Array.from(ragTerms(query).keys())
    if(!terms.length){return []}
    const db=await this.db()
    const rows=await db.querySql(`WITH weights AS(SELECT t.term,1.0/(1.0+COUNT(*)) AS weight FROM rag_passages p
      CROSS JOIN rag_terms t ON t.passage_id=p.id WHERE p.story_id=? AND p.conversation_id=? AND p.message_id<=?
      AND t.term IN(SELECT value FROM json_each(?)) GROUP BY t.term)
      , ranked AS(SELECT p.id,p.source_key,p.source_kind,p.message_id,p.sequence_no,p.start_offset,p.end_offset,p.text,SUM(w.weight) AS score,
        ROW_NUMBER() OVER(PARTITION BY p.source_kind ORDER BY SUM(w.weight) DESC,p.message_id DESC,p.start_offset) AS role_rank
      FROM rag_passages p CROSS JOIN rag_terms t ON t.passage_id=p.id JOIN weights w ON w.term=t.term
      JOIN messages m ON m.id=p.message_id AND m.conversation_id=p.conversation_id
      WHERE p.story_id=? AND p.conversation_id=? AND p.message_id<=? AND p.source_kind IN('user','assistant')
      AND m.is_error=0 AND m.id<? AND m.timestamp=p.message_timestamp AND ${proseMemoryEligible('m')} AND NOT ${worldbookReferenceReplySql('m')} AND NOT ${worldbookReferenceInputSql()}
      GROUP BY p.id) SELECT * FROM ranked WHERE role_rank<=4 ORDER BY score DESC,message_id DESC,start_offset`,
      [storyId,conversationId,beforeMessageId,JSON.stringify(terms),storyId,conversationId,beforeMessageId,beforeMessageId])
    const result:RagPassage[]=[]
    try{if(rows.goToFirstRow()){do{const p=new RagPassage();p.id=rows.getLong(0);p.storyId=storyId;p.conversationId=conversationId
      p.sourceKey=rows.getString(1);p.sourceKind=rows.getString(2) as RagSourceKind;p.messageId=rows.getLong(3);p.sequenceNo=rows.getLong(4)
      p.startOffset=rows.getLong(5);p.endOffset=rows.getLong(6);p.text=rows.getString(7);p.score=rows.getDouble(8)
      p.selectionReason='当前会话关联原文；按消息时点核对，不代表仍为当前状态';result.push(p)
    }while(rows.goToNextRow())}}finally{rows.close()}
    // Recall a matched user declaration together with its actual reply, not
    // just the beginning of that reply. Long recent AI scenes cannot crowd all
    // old user-established relationships out of the candidate set.
    const replies=new Set<number>(result.map((p:RagPassage)=>p.messageId))
    for(const source of result.filter((p:RagPassage)=>p.sourceKind==='user')){
      const prior=await db.querySql(`SELECT m.id FROM messages m WHERE m.conversation_id=? AND m.role='assistant' AND m.is_error=0
        AND m.id<? AND ${proseMemoryEligible('m')} AND NOT ${worldbookReferenceReplySql('m')}
        AND NOT EXISTS(SELECT 1 FROM messages boundary WHERE boundary.conversation_id=m.conversation_id AND boundary.role='user'
          AND boundary.id>m.id AND boundary.id<?) ORDER BY m.id DESC LIMIT 1`,[conversationId,source.messageId,source.messageId])
      try{if(prior.goToFirstRow()){replies.add(prior.getLong(0))}}finally{prior.close()}
      const paired=await db.querySql(`SELECT m.id FROM messages m WHERE m.conversation_id=? AND m.role='assistant' AND m.is_error=0
        AND m.id>? AND m.id<? AND ${proseMemoryEligible('m')} AND NOT ${worldbookReferenceReplySql('m')}
        AND NOT EXISTS(SELECT 1 FROM messages boundary WHERE boundary.conversation_id=m.conversation_id AND boundary.role='user'
          AND boundary.id>? AND boundary.id<m.id) ORDER BY m.id`,[conversationId,source.messageId,beforeMessageId,source.messageId])
      try{if(paired.goToFirstRow()){do{replies.add(paired.getLong(0))}while(paired.goToNextRow())}}finally{paired.close()}
    }
    for(const passage of await this.associatedConversationPassages(storyId,conversationId,Array.from(replies))){
      if(!result.some((p:RagPassage)=>p.id===passage.id)){passage.selectionReason='当前会话命中的用户陈述所对应的原始回复，按原消息时点核对';result.push(passage)}
    }
    return result
  }

  /** 检索命中但尚未完整整理的本线消息，不能仅因选择器漏选就丢失。
   * 完整整理且无待补的旧场景仍由选择器按需取用，避免重复回放整段旧正文。
   */
  async unresolvedConversationPassages(storyId:string,conversationId:string,beforeMessageId:number,
    candidates:RagPassage[]):Promise<RagPassage[]> {
    const ids=Array.from(new Set<number>(candidates.filter((p)=>p.storyId===storyId && p.conversationId===conversationId &&
      p.sourceKind!=='novel' && p.messageId>0 && p.messageId<beforeMessageId).map((p)=>p.messageId)))
    const db=await this.db(),unresolved:number[]=[]
    for(let offset=0;offset<ids.length;offset+=200){const batch=ids.slice(offset,offset+200)
      const rows=await db.querySql(`SELECT m.id FROM messages m JOIN narrative_message_versions v
        ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
        WHERE m.conversation_id=? AND m.id IN(${batch.map(()=>'?').join(',')}) AND m.is_error=0
        AND v.content=m.content AND v.timestamp=m.timestamp AND NOT ${worldbookReferenceReplySql('m')} AND NOT ${worldbookReferenceInputSql()}
        AND (NOT EXISTS(SELECT 1 FROM auto_memory_turns t WHERE t.conversation_id=m.conversation_id
          AND t.story_id=? AND t.message_id=m.id AND t.revision=v.revision AND t.status='active' AND t.is_complete=1)
        OR EXISTS(SELECT 1 FROM auto_memory_turns t JOIN auto_memory_pending_changes pending ON pending.turn_id=t.id
          WHERE t.conversation_id=m.conversation_id AND t.story_id=? AND t.message_id=m.id
          AND t.revision=v.revision AND t.status='active'))`,[conversationId,...batch,storyId,storyId])
      try{if(rows.goToFirstRow()){do{unresolved.push(rows.getLong(0))}while(rows.goToNextRow())}}finally{rows.close()}
    }
    const result=await this.associatedConversationPassages(storyId,conversationId,unresolved)
    for(const passage of result){passage.selectionReason='当前话题命中的未完整整理游玩记录；保留原始出处，不作为当前场景重演'}
    return result
  }

  /** 沿对象/事件关联索引取出处，无最近轮数限制；保留所有分段，不仅取消息开头。 */
  async associatedConversationPassages(storyId: string, conversationId: string, messageIds: number[]): Promise<RagPassage[]> {
    const ids=messageIds.filter((id:number,index:number,all:number[])=>Number.isSafeInteger(id)&&id>0&&all.indexOf(id)===index)
    const db=await this.db();const result:RagPassage[]=[]
    for(let offset=0;offset<ids.length;offset+=200){const batch=ids.slice(offset,offset+200)
      const rows=await db.querySql(`SELECT p.id,p.source_key,p.source_kind,p.message_id,p.sequence_no,p.start_offset,p.end_offset,p.text
        FROM rag_passages p JOIN messages m ON m.id=p.message_id AND m.conversation_id=p.conversation_id
        WHERE p.story_id=? AND p.conversation_id=? AND p.message_id IN(${batch.map(()=>'?').join(',')})
        AND p.source_kind IN('user','assistant') AND m.is_error=0 AND m.timestamp=p.message_timestamp AND ${proseMemoryEligible('m')}
        AND NOT ${worldbookReferenceReplySql('m')} AND NOT ${worldbookReferenceInputSql()}
        ORDER BY p.message_id,p.start_offset,p.id`,[storyId,conversationId,...batch])
      try{if(rows.goToFirstRow()){do{const p=new RagPassage();p.id=rows.getLong(0);p.storyId=storyId;p.conversationId=conversationId;
        p.sourceKey=rows.getString(1);p.sourceKind=rows.getString(2) as RagSourceKind;p.messageId=rows.getLong(3);p.sequenceNo=rows.getLong(4);
        p.startOffset=rows.getLong(5);p.endOffset=rows.getLong(6);p.text=rows.getString(7);p.selectionReason='跨轮次对象/事件关联命中的本分支原文';result.push(p)
      }while(rows.goToNextRow())}}finally{rows.close()}
    }
    return result
  }

  async removeSource(storyId: string, conversationId: string, sourceKey: string): Promise<void> {
    const db = await this.db()
    const args: string[] = [storyId, conversationId, sourceKey]
    await db.executeSql('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE story_id = ? AND conversation_id = ? AND source_key = ?)', args)
    await db.executeSql('DELETE FROM rag_passages WHERE story_id = ? AND conversation_id = ? AND source_key = ?', args)
  }

  async search(storyId: string, conversationId: string, query: string, limit: number = 8, includeGenerated: boolean = false, progress?: NovelProgress, traitsOnly: boolean = false, novelOnly:boolean=false): Promise<RagPassage[]> {
    const db = await this.db()
    if (progress !== undefined && (progress.storyId !== storyId || progress.conversationId !== conversationId ||
      !Number.isSafeInteger(progress.start) || !Number.isSafeInteger(progress.end) || progress.start < 0 || progress.end <= progress.start || !progress.sourceId.trim())) {
      throw new Error('原文进度与检索范围不一致')
    }
    const terms=Array.from(ragTerms(query).keys())
    if (limit <= 0 || !storyId.trim()) { return [] }
    if (terms.length === 0 && progress === undefined) { return [] }
    // 全书检索降低“仙帝/师父”等常见词的权重，避免它们淹没末尾的特定设定。
    const wholeBook = progress?.wholeBook === true
    // A JSON row set keeps every query term without growing SQL variables or
    // expression depth. Candidate budgets apply after matching the full input.
    const queryTerms=JSON.stringify(terms)
    const weights = wholeBook ? `WITH query_weights AS (SELECT term, 1.0 / (1.0 + COUNT(*)) AS weight FROM rag_terms
      WHERE term IN (SELECT value FROM json_each(?)) GROUP BY term)` : ''
    const args: Array<string | number> = wholeBook ? [queryTerms, queryTerms, storyId, conversationId] : [queryTerms, storyId, conversationId]
    // 在打分及LIMIT之前限制原文来源和上界；聊天仍按本会话权威消息校验。
    const boundary = progress === undefined ? '' : `AND (p.source_kind != 'novel' OR
      (p.end_offset <= ? AND p.source_key IN (SELECT source_id || ':block:' || block_index FROM import_evidence_blocks WHERE story_id = ? AND source_id = ? AND is_complete = 1)))`
    if (progress !== undefined) { args.push(progress.end, storyId, progress.sourceId) }
    const generated = includeGenerated ? "'user','assistant'" : "'user'"
    const rs = await db.querySql(`${weights} SELECT p.id, p.story_id, p.conversation_id, p.source_key, p.source_kind, p.message_id, p.sequence_no, p.start_offset, p.end_offset, p.text,
      SUM((1.0 + MIN(t.frequency, 3) * 0.2) ${wholeBook ? '* w.weight' : ''}) / (0.5 + LENGTH(p.text) / 800.0) AS score
      ${wholeBook ? 'FROM query_weights w CROSS JOIN rag_terms t INDEXED BY idx_rag_term ON t.term=w.term CROSS JOIN rag_passages p ON p.id=t.passage_id' : 'FROM rag_terms t INNER JOIN rag_passages p ON p.id=t.passage_id'}
      WHERE t.term IN (SELECT value FROM json_each(?)) AND p.story_id = ?
      AND ((p.source_kind = 'novel' AND p.conversation_id = '') OR (p.conversation_id = ? AND p.source_kind IN (${generated})))
      ${novelOnly ? "AND p.source_kind='novel'" : ''}
      AND (p.message_id = 0 OR EXISTS (SELECT 1 FROM messages m WHERE m.id = p.message_id AND m.conversation_id = p.conversation_id AND m.is_error = 0 AND m.timestamp = p.message_timestamp AND ${proseMemoryEligible('m')}
        AND NOT ${worldbookReferenceReplySql('m')} AND NOT ${worldbookReferenceInputSql()}))
      ${boundary}
      ${traitsOnly ? "AND p.source_kind='novel' AND EXISTS (SELECT 1 FROM rag_terms trait WHERE trait.passage_id=p.id AND trait.term IN ('性子','性格','生性','为人'))" : ''}
      GROUP BY p.id ORDER BY score DESC, p.message_id DESC, p.start_offset ASC, p.id ASC LIMIT 120`, args)
    const candidates: RagPassage[] = []
    try {
      if (rs.goToFirstRow()) {
        do {
          const passage = new RagPassage()
          passage.id = rs.getLong(0); passage.storyId = rs.getString(1); passage.conversationId = rs.getString(2)
          passage.sourceKey = rs.getString(3); passage.sourceKind = rs.getString(4) as RagSourceKind
          passage.messageId = rs.getLong(5); passage.sequenceNo = rs.getLong(6); passage.startOffset = rs.getLong(7)
          passage.endOffset = rs.getLong(8); passage.text = rs.getString(9); passage.score = rs.getDouble(10)
          candidates.push(passage)
        } while (rs.goToNextRow())
      }
    } finally { rs.close() }
    const result: RagPassage[] = []
    const local: RagPassage[] = []
    if (progress !== undefined && !progress.wholeBook) {
      // 用户只说“继续”也保留当前章节上下文；不凭短消息跳到全书。
      const near = await db.querySql(`SELECT id, story_id, conversation_id, source_key, source_kind, message_id, sequence_no, start_offset, end_offset, text FROM rag_passages
        WHERE story_id = ? AND source_kind = 'novel' AND conversation_id = '' AND start_offset >= ? AND end_offset <= ?
        AND source_key IN (SELECT source_id || ':block:' || block_index FROM import_evidence_blocks WHERE story_id = ? AND source_id = ? AND is_complete = 1)
        ORDER BY start_offset, id LIMIT 8`, [storyId, progress.start, progress.end, storyId, progress.sourceId])
      try {
        if (near.goToFirstRow()) {
          do {
            const item = new RagPassage(); item.id = near.getLong(0); item.storyId = near.getString(1); item.conversationId = near.getString(2)
            item.sourceKey = near.getString(3); item.sourceKind = near.getString(4) as RagSourceKind; item.messageId = near.getLong(5)
            item.sequenceNo = near.getLong(6); item.startOffset = near.getLong(7); item.endOffset = near.getLong(8); item.text = near.getString(9)
            item.selectionReason = '当前原文进度邻近资料'; local.push(item)
          } while (near.goToNextRow())
        }
      } finally { near.close() }
    }
    // 给原文和本会话设定各保留名额，避免近期聊天淹没原作依据。
    const novel = candidates.filter((item: RagPassage) => item.sourceKind === 'novel')
    const chat = candidates.filter((item: RagPassage) => item.sourceKind !== 'novel')
    chat.sort((left: RagPassage, right: RagPassage) => {
      const leftSetting = isSettingStatement(left.text) ? 1 : 0
      const rightSetting = isSettingStatement(right.text) ? 1 : 0
      if (leftSetting !== rightSetting) { return rightSetting - leftSetting }
      if (leftSetting > 0 && left.messageId !== right.messageId) { return right.messageId - left.messageId }
      return right.score - left.score
    })
    const ordered = progress === undefined || progress.wholeBook ? [...novel.slice(0, Math.max(1, limit - 2)), ...chat.slice(0, 2), ...candidates] :
      [...local.slice(0, Math.min(2, limit)), ...chat.slice(0, 2), ...novel, ...local, ...candidates]
    for (const passage of ordered) {
      if (result.length >= limit) { break }
      // 分段的少量重叠用于保留跨段事实，不能把相邻整段误删；只排除近乎相同的证据。
      if (result.some((item: RagPassage) => item.sourceKey === passage.sourceKey &&
        Math.max(0, Math.min(item.endOffset, passage.endOffset) - Math.max(item.startOffset, passage.startOffset)) >=
        Math.min(item.endOffset - item.startOffset, passage.endOffset - passage.startOffset) * 0.8)) { continue }
      if (!result.some((item: RagPassage) => item.id === passage.id || (item.sourceKind==='novel' && passage.sourceKind==='novel' && item.text.trim()===passage.text.trim()))) { result.push(passage) }
    }
    if (progress !== undefined) {
      // 检索评分用于选择；资料展示按原文顺序及消息顺序，不能把评分当剧情先后。
      result.sort((a: RagPassage, b: RagPassage): number => {
        if (a.sourceKind !== b.sourceKind) { return a.sourceKind === 'novel' ? -1 : b.sourceKind === 'novel' ? 1 : a.messageId - b.messageId }
        return a.sourceKind === 'novel' ? a.startOffset - b.startOffset || a.id - b.id : a.messageId - b.messageId || a.startOffset - b.startOffset
      })
    }
    return result
  }

  async countNovelPassages(storyId: string): Promise<number> {
    const rs = await (await this.db()).querySql("SELECT COUNT(*) FROM rag_passages WHERE story_id = ? AND source_kind = 'novel'", [storyId])
    try { return rs.goToFirstRow() ? rs.getLong(0) : 0 } finally { rs.close() }
  }

  /** 选中短段后按真实章标题读取连续原文，不把关键词命中段当成完整事件。 */
  async expandNovelContext(progress: NovelProgress, seeds: RagPassage[], followingChapter: boolean): Promise<RagPassage[]> {
    if(seeds.length===0){return []}
    const db=await this.db()
    const scope=`p.story_id=? AND p.source_kind='novel' AND p.conversation_id='' AND p.end_offset<=?
      AND p.source_key IN (SELECT source_id || ':block:' || block_index FROM import_evidence_blocks WHERE story_id=? AND source_id=? AND is_complete=1)`
    const args:Array<string|number>=[progress.storyId,progress.end,progress.storyId,progress.sourceId]
    const result:RagPassage[]=[...seeds]
    const heading=`LTRIM(SUBSTR(p.text,1,180),CHAR(32,9,10,13,12288,160,65279)) GLOB '第*[章回节卷]*'`
    // 标题元数据走局部索引；只读取标题，不把整本原文加载到内存。
    const catalogue=await db.querySql(`SELECT p.start_offset,SUBSTR(p.text,1,180) FROM rag_passages p WHERE ${scope} AND ${heading} ORDER BY p.start_offset,p.id`,args)
    const headings:NovelChapterHeading[]=[]
    try{if(catalogue.goToFirstRow()){do{
      const match=catalogue.getString(1).trimStart().match(/^第([零〇一二三四五六七八九十百千万两\d]+)([章回节卷])/)
      if(match===null){continue}
      const item=new NovelChapterHeading();item.start=catalogue.getLong(0);item.number=novelChapterNumber(match[1]);item.unit=match[2]
      if(headings.length===0 || headings[headings.length-1].start!==item.start){headings.push(item)}
    }while(catalogue.goToNextRow())}}finally{catalogue.close()}
    for(let i=0;i<headings.length;i++){headings[i].end=headings[i+1]?.start ?? progress.end}
    const windows:NovelChapterHeading[]=[]
    for(let seedIndex=0;seedIndex<seeds.length;seedIndex++){
      const anchor=seeds[seedIndex]
      const index=headings.findIndex((item)=>item.start<=anchor.startOffset && anchor.startOffset<item.end)
      if(index<0){const local=new NovelChapterHeading();local.start=Math.max(0,anchor.startOffset-1600);local.end=Math.min(progress.end,anchor.endOffset+4800);windows.push(local);continue}
      if(!windows.some((item)=>item.start===headings[index].start)){windows.push(headings[index])}
      // 补齐每个选中事件；主事件额外提供逻辑下一章，绝不把它标记为分支已发生。
      if(seedIndex===0 && followingChapter){const next=nextNovelChapter(headings,index)
        if(next>=0 && !windows.some((item)=>item.start===headings[next].start)){windows.push(headings[next])}}
    }
    for(const window of windows){const start=window.start;const end=window.end
    // 极长章节分页读取，最大64条，避免一次加载整本；是否读完整由来源范围明确展示。
    const rows=await db.querySql(`SELECT p.id,p.story_id,p.conversation_id,p.source_key,p.source_kind,p.message_id,p.sequence_no,p.start_offset,p.end_offset,p.text
      FROM rag_passages p WHERE ${scope} AND p.start_offset>=? AND p.start_offset<? ORDER BY p.start_offset,p.id LIMIT 64`,[...args,start,end])
    let read=0;let covered=start
    try{if(rows.goToFirstRow()){do{
      const item=new RagPassage();item.id=rows.getLong(0);item.storyId=rows.getString(1);item.conversationId=rows.getString(2)
      item.sourceKey=rows.getString(3);item.sourceKind=rows.getString(4) as RagSourceKind;item.messageId=rows.getLong(5)
      item.sequenceNo=rows.getLong(6);item.startOffset=rows.getLong(7);item.endOffset=rows.getLong(8);item.text=rows.getString(9)
      item.selectionReason='按选中原文所在章节连续补齐；原作后续仅作参考，不表示已发生'
      read++;covered=Math.max(covered,item.endOffset)
      if(!result.some((p)=>p.id===item.id)){result.push(item)}
    }while(rows.goToNextRow())}}finally{rows.close()}
    if(read===64 && covered<end){result[0].selectionReason='连续原文分页未完；本次未覆盖整章，不能将后续补写称为原文'}
    }
    return result.sort((a,b)=>a.startOffset-b.startOffset || a.id-b.id)
  }

  /** 用户明确说出章节时直接找真实标题，不让通用人名的相关性分数盖掉进度。 */
  async chapterAnchors(progress:NovelProgress,text:string):Promise<RagPassage[]> {
    const markers:string[]=text.match(/第[零〇一二三四五六七八九十百千万两\d]+[章回节卷]/g) ?? []
    const unique=markers.filter((m,i)=>markers.indexOf(m)===i).slice(-4)
    if(unique.length===0){return []}
    const db=await this.db()
    const rows=await db.querySql(`SELECT p.id,p.story_id,p.source_key,p.sequence_no,p.start_offset,p.end_offset,p.text FROM rag_passages p
      WHERE p.story_id=? AND p.source_kind='novel' AND p.conversation_id='' AND p.end_offset<=?
      AND p.source_key IN (SELECT source_id || ':block:' || block_index FROM import_evidence_blocks WHERE story_id=? AND source_id=? AND is_complete=1)
      AND (${unique.map(()=>"INSTR(LTRIM(SUBSTR(p.text,1,180),CHAR(32,9,10,13,12288,160,65279)),?)=1").join(' OR ')})
      ORDER BY p.start_offset,p.id LIMIT 8`,[progress.storyId,progress.end,progress.storyId,progress.sourceId,...unique])
    const result:RagPassage[]=[]
    try{if(rows.goToFirstRow()){do{
      const item=new RagPassage();item.id=rows.getLong(0);item.storyId=rows.getString(1);item.sourceKey=rows.getString(2)
      item.sequenceNo=rows.getLong(3);item.startOffset=rows.getLong(4);item.endOffset=rows.getLong(5);item.text=rows.getString(6)
      item.selectionReason='用户或起始设定明确指定的章节标题';result.push(item)
    }while(rows.goToNextRow())}}finally{rows.close()}
    return result
  }

  /** Structured canon is an association index; resolve its pointers back to unchanged original passages. */
  async manualCanonContext(progress:NovelProgress,query:string,passages:RagPassage[]):Promise<string>{
    const db=await this.db()
    const ranges=JSON.stringify(passages.filter((p:RagPassage)=>p.sourceKind==='novel').map((p:RagPassage):number[]=>[p.startOffset,p.endOffset]))
    const terms=JSON.stringify(canonTerms(query))
    const rows=await db.querySql(`SELECT c.id,COALESCE(s.name,se.title,c.subject_label,''),c.predicate,c.value,COALESCE(o.name,oe.title,c.object_label,''),
      COALESCE(e.title,c.event_label,''),COALESCE(u.title,c.until_label,''),COALESCE(k.name,c.knower_label,''),c.basis,c.kind
      FROM canon_facts c LEFT JOIN canon_entities s ON s.id=c.subject_id AND s.story_id=c.story_id AND s.source_id=c.source_id
      LEFT JOIN canon_events se ON se.id=c.subject_event_id AND se.story_id=c.story_id AND se.source_id=c.source_id
      LEFT JOIN canon_entities o ON o.id=c.object_id AND o.story_id=c.story_id AND o.source_id=c.source_id
      LEFT JOIN canon_events oe ON oe.id=c.object_event_id AND oe.story_id=c.story_id AND oe.source_id=c.source_id
      LEFT JOIN canon_entities k ON k.id=c.knower_id AND k.story_id=c.story_id AND k.source_id=c.source_id
      LEFT JOIN canon_events e ON e.id=c.event_id AND e.story_id=c.story_id AND e.source_id=c.source_id
      LEFT JOIN canon_events u ON u.id=c.until_id AND u.story_id=c.story_id AND u.source_id=c.source_id
      WHERE c.story_id=? AND c.source_id=? AND EXISTS(SELECT 1 FROM memory_manual_edits edit
        WHERE edit.scope='canon' AND edit.owner=c.story_id AND edit.source=c.source_id AND edit.record_id=c.id AND edit.undone=0 AND edit.after_json!='')
      AND (EXISTS(SELECT 1 FROM json_each(?) q WHERE instr(COALESCE(s.name,se.title,c.subject_label,'')||c.predicate||c.value||c.object_label||c.knower_label,q.value)>0)
        OR EXISTS(SELECT 1 FROM canon_evidence v,json_each(?) range WHERE v.story_id=c.story_id AND v.source_id=c.source_id
          AND v.record_type='fact' AND v.record_id=c.id AND v.start_offset<json_extract(range.value,'$[1]') AND v.end_offset>json_extract(range.value,'$[0]')))
      ORDER BY c.id`,[progress.storyId,progress.sourceId,terms,ranges])
    const lines:string[]=[]
    try{if(rows.goToFirstRow()){do{lines.push(JSON.stringify({subject:rows.getString(1),attribute:rows.getString(2),value:rows.getString(3),
      target:rows.getString(4),fromEvent:rows.getString(5),untilEvent:rows.getString(6),knower:rows.getString(7),basis:rows.getString(8),kind:rows.getString(9),origin:'背景档案'}))}while(rows.goToNextRow())}}finally{rows.close()}
    return lines.length?`BEGIN_BACKGROUND_RECORDS\n以下是当前背景档案。按适用事件和知情范围使用，档案内容与引用原句分别读取；不能覆盖当前游玩线已发生的改变，也不表示事件已经发生或所有人已知。\n${lines.join('\n')}\nEND_BACKGROUND_RECORDS`:''
  }

  async canonPassages(progress:NovelProgress,query:string,limit:number=12):Promise<RagPassage[]>{
    const terms=canonTerms(query);if(terms.length===0){return []}
    const db=await this.db();const story=progress.storyId,source=progress.sourceId
    const rows=await db.querySql(`WITH scope(story,source,text,terms) AS (VALUES(?,?,?,?)), hits AS (
      SELECT t.record_type,t.record_id,COUNT(*) AS score FROM scope i CROSS JOIN json_each(i.terms) q
      CROSS JOIN canon_terms t ON t.story_id=i.story AND t.source_id=i.source AND t.term=q.value GROUP BY t.record_type,t.record_id),
      identities AS (SELECT e.id,h.score,CASE WHEN instr(i.text,lower(e.name))>0 THEN 0
        WHEN EXISTS(SELECT 1 FROM json_each(e.aliases) a WHERE instr(i.text,lower(a.value))>0) THEN 1 ELSE 2 END AS priority
        FROM hits h JOIN canon_entities e ON h.record_type='entity' AND e.id=h.record_id JOIN scope i ON e.story_id=i.story AND e.source_id=i.source
        ORDER BY priority,h.score DESC,e.id DESC LIMIT 16),
      events AS (SELECT e.id,h.score,CASE WHEN instr(i.text,lower(e.title))>0 THEN 0 ELSE 2 END AS priority
        FROM hits h JOIN canon_events e ON h.record_type='event' AND e.id=h.record_id JOIN scope i ON e.story_id=i.story AND e.source_id=i.source
        ORDER BY priority,h.score DESC,e.id DESC LIMIT 8),
      facts AS (SELECT record_id,score FROM hits WHERE record_type='fact' ORDER BY score DESC,record_id DESC LIMIT 16),
      related_events(id,priority,score) AS (SELECT id,priority,score FROM events
        UNION ALL SELECT l.event_id,h.priority,h.score FROM identities h CROSS JOIN scope i
          CROSS JOIN canon_event_entities l ON l.entity_id=h.id AND l.story_id=i.story AND l.source_id=i.source),
      refs(record_type,record_id,priority,score) AS (SELECT 'entity',id,priority,score FROM identities
        UNION ALL SELECT 'fact',record_id,2,score FROM facts
        UNION ALL SELECT 'fact',f.id,h.priority,h.score FROM identities h CROSS JOIN scope i
          CROSS JOIN canon_facts f ON f.subject_id=h.id AND f.story_id=i.story AND f.source_id=i.source
        UNION ALL SELECT 'fact',f.id,h.priority,h.score FROM identities h CROSS JOIN scope i
          CROSS JOIN canon_facts f ON f.object_id=h.id AND f.story_id=i.story AND f.source_id=i.source
        UNION ALL SELECT 'fact',f.id,h.priority,h.score FROM identities h CROSS JOIN scope i
          CROSS JOIN canon_facts f ON f.knower_id=h.id AND f.story_id=i.story AND f.source_id=i.source
        UNION ALL SELECT 'event',id,priority,score FROM related_events
        UNION ALL SELECT 'fact',f.id,h.priority,h.score FROM related_events h CROSS JOIN scope i
          CROSS JOIN canon_facts f ON f.subject_event_id=h.id AND f.story_id=i.story AND f.source_id=i.source
        UNION ALL SELECT 'fact',f.id,h.priority,h.score FROM related_events h CROSS JOIN scope i
          CROSS JOIN canon_facts f ON f.object_event_id=h.id AND f.story_id=i.story AND f.source_id=i.source)
      SELECT p.id,p.story_id,p.source_key,p.sequence_no,p.start_offset,p.end_offset,p.text,MAX(h.score) FROM refs h
      CROSS JOIN scope i CROSS JOIN canon_evidence e ON e.record_type=h.record_type AND e.record_id=h.record_id AND e.story_id=i.story AND e.source_id=i.source
      CROSS JOIN rag_passages p ON p.story_id=e.story_id AND p.conversation_id='' AND p.source_kind='novel' AND p.start_offset<e.end_offset AND p.end_offset>e.start_offset
      WHERE p.end_offset<=? AND p.source_key IN (SELECT source_id||':block:'||block_index FROM import_evidence_blocks WHERE story_id=? AND source_id=? AND is_complete=1)
      GROUP BY p.id ORDER BY MIN(h.priority),MAX(h.score) DESC,p.start_offset,p.id LIMIT ?`,
      [story,source,query.toLowerCase(),JSON.stringify(terms),progress.end,story,source,Math.max(1,Math.min(32,limit))])
    const result:RagPassage[]=[]
    try{if(rows.goToFirstRow()){do{
      const p=new RagPassage();p.id=rows.getLong(0);p.storyId=rows.getString(1);p.sourceKey=rows.getString(2);p.sequenceNo=rows.getLong(3)
      p.startOffset=rows.getLong(4);p.endOffset=rows.getLong(5);p.text=rows.getString(6);p.score=rows.getDouble(7)
      p.selectionReason='原作对象、事件、关系及属性关联索引；只引用原文，不代表当前游玩状态';result.push(p)
    }while(rows.goToNextRow())}}finally{rows.close()};return result
  }

  async removeConversation(conversationId: string): Promise<void> {
    const db = await this.db()
    await db.executeSql('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE conversation_id = ?)', [conversationId])
    await db.executeSql('DELETE FROM rag_passages WHERE conversation_id = ?', [conversationId])
  }

  async removeStory(storyId: string): Promise<void> {
    const db = await this.db()
    await db.executeSql('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE story_id = ?)', [storyId])
    await db.executeSql('DELETE FROM rag_passages WHERE story_id = ?', [storyId])
    await db.executeSql('DELETE FROM rag_import_versions WHERE story_id = ?', [storyId])
  }

  async hasCompleteNovelSource(storyId: string, sourceId: string): Promise<boolean> {
    const db = await this.db()
    const rs = await db.querySql('SELECT version FROM rag_import_versions WHERE story_id = ? AND source_id = ?', [storyId, sourceId])
    let current = false
    try { current = rs.goToFirstRow() && rs.getLong(0) >= 3 } finally { rs.close() }
    return current && await completeImportBlocks(db, storyId, sourceId)
  }

  async markNovelSourceComplete(storyId: string, sourceId: string): Promise<void> {
    const db = await this.db()
    if (!await completeImportBlocks(db, storyId, sourceId)) { throw new Error('证据分块不完整，不能标记完成') }
    await db.executeSql('INSERT OR REPLACE INTO rag_import_versions(story_id, source_id, version) VALUES (?, ?, 3)', [storyId, sourceId])
  }

  async invalidateNovelSource(storyId: string, sourceId: string): Promise<void> {
    await (await this.db()).executeSql('DELETE FROM rag_import_versions WHERE story_id = ? AND source_id = ?', [storyId, sourceId])
  }

  private async db(): Promise<relationalStore.RdbStore> {
    await this.init()
    if (this.database === undefined) { throw new Error('RAG 数据库未初始化') }
    return this.database
  }

  async close(): Promise<void> {
    const db = this.database
    this.database = undefined
    if (db !== undefined) { await db.close() }
  }
}

class RagDeliverySpan {
  source: RagPassage
  ids: number[]
  start: number
  end: number
  text: string
  constructor(source: RagPassage) {
    this.source=source;this.ids=[source.id];this.start=source.startOffset;this.end=source.endOffset;this.text=source.text
  }
}

/** Merge only byte-for-byte agreeing source ranges; never mutate the audited fragments. */
function ragDeliverySpans(passages: RagPassage[]): RagDeliverySpan[] {
  const groups=new Map<string,RagPassage[]>()
  for(const passage of passages){
    const key=JSON.stringify([passage.storyId,passage.conversationId,passage.sourceKind,passage.sourceKey,passage.messageId,passage.sequenceNo])
    const group=groups.get(key)??[];group.push(passage);groups.set(key,group)
  }
  const result:RagDeliverySpan[]=[]
  for(const group of groups.values()){
    group.sort((a,b)=>a.startOffset-b.startOffset || a.endOffset-b.endOffset)
    let span:RagDeliverySpan|undefined=undefined
    for(const passage of group){
      const overlap=span===undefined?0:Math.min(span.end,passage.endOffset)-passage.startOffset
      if(span!==undefined && passage.startOffset<=span.end && passage.startOffset>=span.start &&
        span.end-span.start===span.text.length && passage.endOffset-passage.startOffset===passage.text.length &&
        overlap>=0 && span.text.substring(passage.startOffset-span.start,passage.startOffset-span.start+overlap)===passage.text.substring(0,overlap)){
        if(passage.endOffset>span.end){span.text+=passage.text.substring(overlap);span.end=passage.endOffset}
        span.ids.push(passage.id)
      }else{span=new RagDeliverySpan(passage);result.push(span)}
    }
  }
  return result
}

export function formatRagPassages(passages: RagPassage[], historyMessageIds: number[] = []): string {
  // The writer already receives these exact complete messages in role history.
  const delivered=passages.filter((p)=>p.sourceKind==='novel'||!historyMessageIds.includes(p.messageId))
  if (delivered.length === 0) { return '' }
  let text = 'BEGIN_RAG_EVIDENCE\n以下为引用资料。原作事实以引文为据，游玩线以实际进展和最新更正为准。\n'
  if(passages.some((p)=>p.selectionReason.includes('分页未完'))){text+='本轮连续原文分页未完，仅有以下引文。\n'}
  for (const span of ragDeliverySpans(delivered)) {
    const passage=span.source
    text += `来源=${passage.sourceKind === 'novel' ? '小说原文' : passage.sourceKind === 'user' ? '本分支用户原始消息' : '本分支已保存AI原始消息'}；编号=${passage.sourceKey}；段序=${passage.sequenceNo}；片段ID=${JSON.stringify(span.ids)}；UTF16偏移=${span.start}～${span.end}\n引用=${JSON.stringify(span.text)}\n`
  }
  return `${text}END_RAG_EVIDENCE`
}
