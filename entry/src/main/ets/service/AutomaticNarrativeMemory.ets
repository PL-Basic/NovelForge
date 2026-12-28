import { relationalStore } from '@kit.ArkData'
import { AutoMemoryEntity, AutoMemoryMessage, AutoMemoryPlan, AutoMemoryTurn, AutoMemoryIssue, AutoMemoryFrame, AutoMemoryCurrentState, AutoMemoryPreparation, parseAutoMemory, autoMemorySlice } from '../model/AutomaticNarrativeMemory'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'
import { AiClient, AiConfig, ChatCompletionMessage, AiCompletionTransport } from './AiClient'
import { AiDataReference } from '../model/AiCallRecord'
import { passageReferences } from './AiCallContext'
import { RagStore, RagPassage, ragTerms, formatRagPassages } from './RagStore'
import { NovelProgressStore } from './NovelProgressStore'
import { PROSE_MEMORY_BLOCK_SCHEMA, proseMemoryEligible } from './ProseMemoryPolicy'
import { appendPlotNodeIn } from './NarrativePlotBranch'
import { narrativeTaskPrompt } from './NarrativeTaskSkills'
import { ensureAssociationSchemaIn, NarrativeAssociationIndex, AssociationSnapshot, PendingMemoryRecord } from './NarrativeAssociationIndex'
import { ConversationCastStore } from './ConversationCastStore'
import { ensureAutomaticMemorySettingsIn } from './AutomaticMemorySettingsStore'
import { AutomaticMemorySettings, validateAutomaticMemorySettings } from '../model/AutomaticMemorySettings'
import { worldbookReferenceReplySql } from './WorldbookMemoryScope'
import { receiveAutoMemory, readAutoMemoryEnvelope } from '../model/AutoMemoryReception'
import { ensureMemoryEditorialSchema } from './MemoryEditorialSchema'
import { AiRequestFailure, AiFailureDiagnostic } from '../model/AiRequestFailure'
import { automaticMemoryCoverageIn,organizedHistoryMessagesIn } from './AutomaticMemoryCoverage'
import { copyAiOptions } from './AiConnectionOptions'
import { analysisIsLabeled } from '../model/LabeledAnalysis'

export interface AutoMemoryProvider {
  extract(messages: AutoMemoryMessage[], entities: AutoMemoryEntity[], passages: RagPassage[], previous: string, correction?: string): Promise<string>
}
class AutoReaderSource {
  subjectId: number = 0
  sourceId: string = ''
  signature: string = ''
}

export const AUTO_MEMORY_PROMPT: string = narrativeTaskPrompt('memory')

const AUTO_TURNS_SCHEMA: string = `CREATE TABLE auto_memory_turns (id INTEGER PRIMARY KEY AUTOINCREMENT,
  conversation_id TEXT NOT NULL, story_id TEXT NOT NULL, message_id INTEGER NOT NULL, revision INTEGER NOT NULL,
  mode TEXT NOT NULL, time_quote TEXT NOT NULL, anchor_passage_id INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'active',
  payload_json TEXT NOT NULL DEFAULT '', segment_start INTEGER NOT NULL DEFAULT 0, segment_end INTEGER NOT NULL DEFAULT 0,
  is_complete INTEGER NOT NULL DEFAULT 1, retry_requested INTEGER NOT NULL DEFAULT 0,
  UNIQUE(conversation_id,message_id,revision,segment_start))`

const AUTO_MEMORY_REPAIR_RULE: string = `一条消息可能先有已发生的动作，再有问句：例如“我把信收回衣袋，问钟楼里还有谁？”整体mode用advance；只提取确有出处的当前动作，不把问题里的未知内容补成事实。纯提问/假设/回忆仍用question/forecast/recall，不能产生current。不要为满足协议篡改语义；无法定位身份或精确原句就省略该change，保留消息turn。`

/** 固定诊断，不把服务错误原文、URL或密钥写进记录/下一次提示。 */
function autoCandidateDiagnostic(error: Object): string {
  const message = error instanceof Error ? error.message : ''
  const known = ['自动记忆提取协议或消息覆盖不完整', '自动时间线候选无效或越界', '自动状态候选的身份、值或精确出处无效',
    '属性必须使用稳定的受控类型及具体事项，不能把多项能力混为一项', '候选值丢失紧邻的否定范围',
    '原作阅读权限不能从假设、传闻或他人知识推定', 'AI不能替玩家补造阅读经历并授予全书权限',
    '回忆或讨论不能改写当前状态', '同一消息有未消解的状态冲突', 'AI补写不能擅自更正用户设定']
  return known.indexOf(message) >= 0 ? message : '返回条目暂未匹配消息或资料字段，原返回已保留，可在软件内修改后本地重试'
}

export class CloudAutoMemoryProvider implements AutoMemoryProvider {
  private readonly client: AiClient
  private readonly apiKey: string
  constructor(base: AiConfig, transport?: AiCompletionTransport, settings: AutomaticMemorySettings = new AutomaticMemorySettings()) {
    const budget = validateAutomaticMemorySettings(settings)
    this.apiKey=base.apiKey
    const official = /^https:\/\/api\.deepseek\.com(\/|$)/i.test(base.baseUrl.trim())
    const options=copyAiOptions(base.connectionOptions);options.responseFormat='auto'
    const config: AiConfig = { apiKey: base.apiKey, baseUrl: base.baseUrl, model: base.model, connectionOptions: options,
      systemPrompt: AUTO_MEMORY_PROMPT, audit:base.audit, maxTokens: budget.maxTokens, purpose: 'claim-extraction', requestScope:'gameplay-memory-extraction', readTimeoutMs: budget.timeoutSeconds * 1000,
      thinking: official ? false : undefined, jsonOutput: false }
    this.client = new AiClient(config, undefined, transport)
  }
  cancel(): void { this.client.cancel() }
  async extract(messages: AutoMemoryMessage[], entities: AutoMemoryEntity[], passages: RagPassage[], previous: string, correction: string = ''): Promise<string> {
    const request: ChatCompletionMessage[] = []
    // Detailed repair guidance is loaded only for an already scheduled correction, not every normal extraction.
    if (correction.length > 0) { request.push(new ChatCompletionMessage('system', AUTO_MEMORY_REPAIR_RULE)) }
    request.push(new ChatCompletionMessage('user', JSON.stringify({ messages: messages, entities: entities,
      passages: passages, previous: previous, validationFeedback: correction })))
    const references=messages.map((m)=>{const ref=new AiDataReference('游玩消息',String(m.id));ref.revision=m.revision;return ref})
    const result = await this.client.complete(request,[...references,...passageReferences(passages)])
    if (result.finishReason === 'length'||result.partial||!result.complete) {
      const diagnostic=new AiFailureDiagnostic();diagnostic.kind='invalid_json';diagnostic.finishReason=result.finishReason
      diagnostic.responseIncomplete=true
      throw new AiRequestFailure(result.finishReason==='length'?'整理输出达到所选预算，已保留返回':'整理返回未确认完整结束，已保留返回供本地恢复',diagnostic,
        this.apiKey?result.content.split(this.apiKey).join('[REDACTED_API_KEY]'):result.content)
    }
    return result.content
  }
}

export async function ensureAutomaticMemorySchema(db: relationalStore.RdbStore): Promise<void> {
  await ensureMemoryEditorialSchema(db)
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await ensureAutomaticMemorySettingsIn(tx)
    await tx.execute(PROSE_MEMORY_BLOCK_SCHEMA)
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_configuration(id INTEGER PRIMARY KEY AUTOINCREMENT,conversation_id TEXT NOT NULL,
      story_id TEXT NOT NULL,setup TEXT NOT NULL,opening TEXT NOT NULL,persona_type TEXT NOT NULL,persona_character_id INTEGER NOT NULL,
      persona_name TEXT NOT NULL,content TEXT NOT NULL,status TEXT NOT NULL DEFAULT 'active')`)
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_source_baseline(conversation_id TEXT PRIMARY KEY,story_id TEXT NOT NULL,source_id TEXT NOT NULL,
      section_start INTEGER NOT NULL,allowed_end INTEGER NOT NULL,title TEXT NOT NULL)`)
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_turns (id INTEGER PRIMARY KEY AUTOINCREMENT,
      conversation_id TEXT NOT NULL, story_id TEXT NOT NULL, message_id INTEGER NOT NULL, revision INTEGER NOT NULL,
      mode TEXT NOT NULL, time_quote TEXT NOT NULL, anchor_passage_id INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'active',
      UNIQUE(conversation_id,message_id,revision))`)
    const turnColumns=await tx.querySql('PRAGMA table_info(auto_memory_turns)');let hasRetryRequested=false
    try{if(turnColumns.goToFirstRow()){do{if(turnColumns.getString(1)==='retry_requested'){hasRetryRequested=true}}while(turnColumns.goToNextRow())}}finally{turnColumns.close()}
    if(!hasRetryRequested){await tx.execute('ALTER TABLE auto_memory_turns ADD COLUMN retry_requested INTEGER NOT NULL DEFAULT 0')}
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_changes (id INTEGER PRIMARY KEY AUTOINCREMENT, turn_id INTEGER NOT NULL,
      subject_id INTEGER NOT NULL, attribute TEXT NOT NULL, value TEXT NOT NULL, quote TEXT NOT NULL, start_offset INTEGER NOT NULL,
      end_offset INTEGER NOT NULL, temporal_mode TEXT NOT NULL, knower_id INTEGER NOT NULL, read_original INTEGER NOT NULL)`)
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_attempts(id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL,
      branch_version INTEGER NOT NULL, message_versions TEXT NOT NULL, attempt INTEGER NOT NULL, outcome TEXT NOT NULL,
      diagnostic TEXT NOT NULL, candidate_json TEXT NOT NULL, candidate_truncated INTEGER NOT NULL, created_at INTEGER NOT NULL)`)
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_pending_changes(id INTEGER PRIMARY KEY AUTOINCREMENT,
      turn_id INTEGER NOT NULL,ordinal INTEGER NOT NULL,raw_json TEXT NOT NULL,diagnostic TEXT NOT NULL)`)
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_auto_pending_turn ON auto_memory_pending_changes(turn_id,id)')
    await tx.execute(`CREATE TABLE IF NOT EXISTS auto_memory_receptions(id INTEGER PRIMARY KEY AUTOINCREMENT,
      turn_id INTEGER NOT NULL,raw_json TEXT NOT NULL,diagnostic TEXT NOT NULL)`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_pending_remove AFTER DELETE ON auto_memory_turns BEGIN
      DELETE FROM auto_memory_pending_changes WHERE turn_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_reception_remove AFTER DELETE ON auto_memory_turns BEGIN
      DELETE FROM auto_memory_receptions WHERE turn_id=OLD.id; END`)
    const changeColumns=await tx.querySql('PRAGMA table_info(auto_memory_changes)');const changeNames=new Set<string>()
    try{if(changeColumns.goToFirstRow()){do{changeNames.add(changeColumns.getString(1))}while(changeColumns.goToNextRow())}}finally{changeColumns.close()}
    if(!changeNames.has('target_id')){await tx.execute('ALTER TABLE auto_memory_changes ADD COLUMN target_id INTEGER')}
    if(!changeNames.has('facet')){await tx.execute("ALTER TABLE auto_memory_changes ADD COLUMN facet TEXT NOT NULL DEFAULT ''")}
    if(!changeNames.has('basis')){await tx.execute("ALTER TABLE auto_memory_changes ADD COLUMN basis TEXT NOT NULL DEFAULT 'explicit'")}
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_auto_attempt_conversation ON auto_memory_attempts(conversation_id,id)')
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_attempt_remove AFTER DELETE ON conversations BEGIN
      DELETE FROM auto_memory_attempts WHERE conversation_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS memory_manual_conversation_remove AFTER DELETE ON conversations BEGIN
      DELETE FROM memory_manual_edits WHERE scope='play' AND owner=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS memory_manual_conversation_move AFTER UPDATE OF story_id ON conversations
      WHEN OLD.story_id<>NEW.story_id BEGIN DELETE FROM memory_manual_edits WHERE scope='play' AND owner=OLD.id; END`)
    const schema=await tx.querySql('PRAGMA table_info(auto_memory_changes)');let hasReadSource=false;let hasReadSignature=false;let hasPlayer=false
    try{if(schema.goToFirstRow()){do{if(schema.getString(1)==='read_source_id'){hasReadSource=true};if(schema.getString(1)==='read_signature'){hasReadSignature=true};if(schema.getString(1)==='player_signature'){hasPlayer=true}}while(schema.goToNextRow())}}finally{schema.close()}
    if(!hasReadSource){await tx.execute("ALTER TABLE auto_memory_changes ADD COLUMN read_source_id TEXT NOT NULL DEFAULT ''")}
    if(!hasReadSignature){await tx.execute("ALTER TABLE auto_memory_changes ADD COLUMN read_signature TEXT NOT NULL DEFAULT ''")}
    if(!hasPlayer){await tx.execute("ALTER TABLE auto_memory_changes ADD COLUMN player_signature TEXT NOT NULL DEFAULT ''")}
    const turnSchema=await tx.querySql('PRAGMA table_info(auto_memory_turns)');let hasPayload=false
    try{if(turnSchema.goToFirstRow()){do{if(turnSchema.getString(1)==='payload_json'){hasPayload=true}}while(turnSchema.goToNextRow())}}finally{turnSchema.close()}
    if(!hasPayload){await tx.execute("ALTER TABLE auto_memory_turns ADD COLUMN payload_json TEXT NOT NULL DEFAULT ''")}
    const segments=await tx.querySql('PRAGMA table_info(auto_memory_turns)');let hasSegments=false
    try{if(segments.goToFirstRow()){do{if(segments.getString(1)==='segment_start'){hasSegments=true}}while(segments.goToNextRow())}}finally{segments.close()}
    if(!hasSegments){
      // Preserve IDs, evidence and event links while replacing the old one-row-per-message uniqueness rule.
      // Recreate under its original name so triggers on other tables keep their references intact.
      const triggers=await tx.querySql("SELECT sql FROM sqlite_master WHERE type='trigger' AND tbl_name='auto_memory_turns' AND sql IS NOT NULL")
      const triggerSql:string[]=[]
      try{if(triggers.goToFirstRow()){do{triggerSql.push(triggers.getString(0))}while(triggers.goToNextRow())}}finally{triggers.close()}
      const sequence=await tx.querySql("SELECT seq FROM sqlite_sequence WHERE name='auto_memory_turns'");let highWater=0
      try{if(sequence.goToFirstRow()){highWater=sequence.getLong(0)}}finally{sequence.close()}
      await tx.execute('CREATE TABLE auto_memory_turns_upgrade AS SELECT * FROM auto_memory_turns')
      await tx.execute('DROP TABLE auto_memory_turns')
      await tx.execute(AUTO_TURNS_SCHEMA)
      await tx.execute(`INSERT INTO auto_memory_turns(id,conversation_id,story_id,message_id,revision,mode,time_quote,anchor_passage_id,status,payload_json)
        SELECT id,conversation_id,story_id,message_id,revision,mode,time_quote,anchor_passage_id,status,payload_json FROM auto_memory_turns_upgrade`)
      await tx.execute('DROP TABLE auto_memory_turns_upgrade')
      await tx.execute("UPDATE sqlite_sequence SET seq=MAX(seq,?) WHERE name='auto_memory_turns'",[highWater])
      for(const sql of triggerSql){await tx.execute(sql)}
    }
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_auto_memory_turns_scope ON auto_memory_turns(conversation_id,status,message_id)')
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_auto_memory_changes_subject ON auto_memory_changes(subject_id,attribute,turn_id)')
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_auto_memory_changes_turn ON auto_memory_changes(turn_id)')
    await ensureAssociationSchemaIn(tx)
    await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_cast_identities(conversation_id TEXT NOT NULL,card_id INTEGER NOT NULL,
      object_id INTEGER NOT NULL UNIQUE,PRIMARY KEY(conversation_id,card_id))`)
    for(const action of ['DELETE','UPDATE OF story_id']){const label=action==='DELETE'?'delete':'move'
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS cast_identity_${label} AFTER ${action} ON conversations
        ${label==='move'?'WHEN OLD.story_id!=NEW.story_id':''} BEGIN
        DELETE FROM story_objects WHERE id IN(SELECT object_id FROM narrative_cast_identities WHERE conversation_id=OLD.id);
        DELETE FROM narrative_cast_identities WHERE conversation_id=OLD.id; END`)}
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_changes_immutable BEFORE UPDATE ON auto_memory_changes BEGIN SELECT RAISE(ABORT,'auto memory evidence immutable'); END`)
    for(const action of ['INSERT','DELETE']){const row=action==='DELETE'?'OLD':'NEW'
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_change_version_${action.toLowerCase()} AFTER ${action} ON auto_memory_changes BEGIN
        UPDATE narrative_branches SET version=version+1 WHERE conversation_id IN(SELECT conversation_id FROM auto_memory_turns WHERE id=${row}.turn_id); END`)
    }
    for (const action of ['INSERT', 'UPDATE', 'DELETE']) {
      const row = action === 'DELETE' ? 'OLD' : 'NEW'
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_turn_version_${action.toLowerCase()} AFTER ${action} ON auto_memory_turns BEGIN
        UPDATE narrative_branches SET version=version+1 WHERE conversation_id=${row}.conversation_id; END`)
    }
    for(const action of ['INSERT','UPDATE','DELETE']){const row=action==='DELETE'?'OLD':'NEW'
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_config_version_${action.toLowerCase()} AFTER ${action} ON auto_memory_configuration BEGIN
        UPDATE narrative_branches SET version=version+1 WHERE conversation_id=${row}.conversation_id; END`)}
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_config_immutable BEFORE UPDATE OF story_id,conversation_id,setup,opening,persona_type,persona_character_id,persona_name,content
      ON auto_memory_configuration BEGIN SELECT RAISE(ABORT,'automatic configuration evidence immutable'); END`)
    for (const action of ['UPDATE OF content,timestamp,is_error', 'DELETE']) {
      const label = action.startsWith('UPDATE') ? 'edit' : 'delete'
      const condition = label === 'edit' ? 'WHEN OLD.content!=NEW.content OR OLD.timestamp!=NEW.timestamp OR OLD.is_error!=NEW.is_error' : ''
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_memory_${label} AFTER ${action} ON messages ${condition} BEGIN
        UPDATE auto_memory_turns SET status='invalid' WHERE conversation_id=OLD.conversation_id AND message_id>=OLD.id; END`)
    }
    const cleanup = `DELETE FROM auto_memory_changes WHERE turn_id IN (SELECT id FROM auto_memory_turns WHERE conversation_id=OLD.id);
      DELETE FROM auto_memory_turns WHERE conversation_id=OLD.id; DELETE FROM auto_memory_configuration WHERE conversation_id=OLD.id;
      DELETE FROM auto_memory_source_baseline WHERE conversation_id=OLD.id;`
    await tx.execute('DROP TRIGGER IF EXISTS auto_memory_move');await tx.execute('DROP TRIGGER IF EXISTS auto_memory_remove')
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_memory_move AFTER UPDATE OF story_id ON conversations WHEN OLD.story_id!=NEW.story_id BEGIN ${cleanup} END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_memory_remove AFTER DELETE ON conversations BEGIN ${cleanup} END`)
    // 机器认知绑定身份。对象失效不能让旧权限继续使用。
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS auto_memory_object_delete AFTER DELETE ON story_objects BEGIN
      UPDATE auto_memory_turns SET status='invalid' WHERE id IN (SELECT turn_id FROM auto_memory_changes WHERE subject_id=OLD.id OR knower_id=OLD.id); END`)
    await tx.commit()
  } catch (error) { await rollbackAuto(tx, error) }
}

async function rollbackAuto(tx: relationalStore.Transaction, error: Object): Promise<void> {
  const reason = error instanceof Error ? error.message : String(error)
  try { await tx.rollback() } catch (_) { throw new Error(`${reason}；自动记忆回滚失败`) }
  throw new Error(reason)
}

/** t/nt是程序常量；配置引用单独核对，不伪造messages中的用户发言。 */
export function validAutoEvidence(alias:'t'|'nt'|'bt'):string{
  return `(((${alias}.message_id>0 AND EXISTS(SELECT 1 FROM narrative_message_versions evidence WHERE evidence.message_id=${alias}.message_id
    AND evidence.revision=${alias}.revision AND evidence.conversation_id=${alias}.conversation_id AND evidence.is_current=1 AND ${proseMemoryEligible('evidence')})) OR
    (${alias}.message_id<0 AND EXISTS(SELECT 1 FROM auto_memory_configuration cfg JOIN conversations owner ON owner.id=cfg.conversation_id
      WHERE cfg.id=-${alias}.message_id AND cfg.conversation_id=${alias}.conversation_id AND cfg.story_id=${alias}.story_id AND cfg.status='active'
      AND cfg.setup=owner.setup AND cfg.opening=owner.opening AND cfg.persona_type=owner.persona_type AND cfg.persona_character_id=owner.persona_character_id
      AND cfg.persona_name=owner.persona_name AND owner.deleted_at=0))) AND NOT ${worldbookReferenceReplySql(alias)})`
}

/** 自动增量处理，无手动章边界；每次结果绑定消息版本/分支快照。 */
export class AutomaticNarrativeMemory {
  private readonly db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }

  // Some older databases and isolated recovery fixtures were created before
  // the retry flag existed. Keep every production entry self-healing instead
  // of requiring a developer migration or making the current chat unusable.
  private async ensureRetryColumn(): Promise<void> {
    try { await this.db.executeSql('ALTER TABLE auto_memory_turns ADD COLUMN retry_requested INTEGER NOT NULL DEFAULT 0') } catch (_) { }
  }

  async inspectAssociations(conversationId:string,query:string='',asOfNode:number=0,beforeId:number=0):Promise<AssociationSnapshot>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
      const coverage=await automaticMemoryCoverageIn(tx,token,validAutoEvidence('t'))
      const result=await new NarrativeAssociationIndex().inspectIn(tx,token,query,await this.playerSignatureIn(tx,conversationId),validAutoEvidence('t'),asOfNode,beforeId,coverage)
      result.pendingCount=coverage.unprocessedCount
      const unresolved=await tx.querySql(`SELECT p.id,t.message_id,p.ordinal,p.diagnostic,p.raw_json,COUNT(*) OVER() FROM auto_memory_pending_changes p
        JOIN auto_memory_turns t ON t.id=p.turn_id WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')} ORDER BY p.id DESC LIMIT 20`,[conversationId])
      try{if(unresolved.goToFirstRow()){do{const item=new PendingMemoryRecord();item.id=unresolved.getLong(0);item.messageId=unresolved.getLong(1);
        item.ordinal=unresolved.getLong(2);item.reason=unresolved.getString(3);item.raw=unresolved.getString(4);result.pendingChanges.push(item);
        result.pendingChangeCount=unresolved.getLong(5)}while(unresolved.goToNextRow())}}finally{unresolved.close()}
      await tx.commit();return result
    }catch(error){await rollbackAuto(tx,error);return new AssociationSnapshot()}
  }

  async prepare(conversationId: string, provider: AutoMemoryProvider, rag: RagStore, onProgress?: (text: string) => void): Promise<AutoMemoryPreparation> {
    const result = new AutoMemoryPreparation()
    await this.ensureRetryColumn()
    await this.synchronizeReference(conversationId)
    await this.ensureCastIdentities(conversationId)
    await this.ensureConfiguration(conversationId)
    await this.recoverPending(conversationId)
    await this.acknowledgeReferenceReplies(conversationId)
    let batches = 0
    while (true) {
      const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
      let token = new NarrativeBranchToken(); const messages: AutoMemoryMessage[] = []; const entities: AutoMemoryEntity[] = []
      let previous = ''; let sourceId = ''; let timeNodeIds:number[]=[];let passages:RagPassage[]=[];let retryId=0
      try {
        const memory = new NarrativeMemoryStore(this.db); token = await memory.readToken(tx, conversationId)
        token.evidenceVersion = await memory.evidenceVersion(tx, token.storyId)
        const retry=await tx.querySql(`SELECT t.id,t.message_id,t.revision,COALESCE(m.role,'user'),COALESCE(m.content,cfg.content,''),t.segment_start,t.segment_end
          FROM auto_memory_turns t LEFT JOIN messages m ON m.id=t.message_id AND m.conversation_id=t.conversation_id
          LEFT JOIN auto_memory_configuration cfg ON cfg.id=-t.message_id AND cfg.conversation_id=t.conversation_id
          WHERE t.conversation_id=? AND t.status='active' AND t.retry_requested=1 AND ${validAutoEvidence('t')}
          AND EXISTS(SELECT 1 FROM auto_memory_pending_changes p WHERE p.turn_id=t.id AND p.ordinal=-1)
          ORDER BY t.message_id,t.segment_start LIMIT 1`,[conversationId])
        try{if(retry.goToFirstRow()){
          retryId=retry.getLong(0);const m=new AutoMemoryMessage();m.id=retry.getLong(1);m.revision=retry.getLong(2);m.role=retry.getString(3)
          const full=retry.getString(4),from=retry.getLong(5),to=retry.getLong(6);m.text=full.substring(from,to)
          if(from>0||to<full.length){m.sourceStart=from;m.sourceLength=full.length};messages.push(m)
          // Consume explicit authorization once, even if the network request fails.
          await tx.execute('UPDATE auto_memory_turns SET retry_requested=0 WHERE id=?',[retryId])
          token=await memory.readToken(tx,conversationId);token.evidenceVersion=await memory.evidenceVersion(tx,token.storyId)
        }}finally{retry.close()}
        if(retryId===0){
        const pending = await tx.querySql(`SELECT m.id,v.revision,m.role,m.content FROM messages m JOIN narrative_message_versions v
          ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1 WHERE m.conversation_id=? AND m.is_error=0
          AND ${proseMemoryEligible('m')}
          AND NOT EXISTS(SELECT 1 FROM auto_memory_turns t WHERE t.conversation_id=m.conversation_id AND t.message_id=m.id
            AND t.revision=v.revision AND t.status='active' AND t.is_complete=1) ORDER BY m.id LIMIT 3`, [conversationId])
        try { if (pending.goToFirstRow()) { do { const m = new AutoMemoryMessage(); m.id=pending.getLong(0); m.revision=pending.getLong(1);
          m.role=pending.getString(2); m.text=pending.getString(3); messages.push(m) } while (pending.goToNextRow()) } } finally { pending.close() }
        const configured=await tx.querySql(`SELECT cfg.id,cfg.content FROM auto_memory_configuration cfg WHERE cfg.conversation_id=? AND cfg.status='active'
          AND NOT EXISTS(SELECT 1 FROM auto_memory_turns t WHERE t.conversation_id=cfg.conversation_id AND t.message_id=-cfg.id AND t.status='active' AND t.is_complete=1) LIMIT 1`,[conversationId])
        try{if(configured.goToFirstRow()){const m=new AutoMemoryMessage();m.id=-configured.getLong(0);m.revision=1;m.role='user';m.text=configured.getString(1);messages.unshift(m)}}finally{configured.close()}
        }
        if (!messages.length) { await tx.commit(); return result }
        const first=messages[0]
        const progress=await tx.querySql(`SELECT COALESCE(MAX(segment_end),0) FROM auto_memory_turns WHERE conversation_id=?
          AND message_id=? AND revision=? AND status='active'`,[conversationId,first.id,first.revision])
        let start=0;try{if(progress.goToFirstRow()){start=progress.getLong(0)}}finally{progress.close()}
        if(retryId>0){start=first.sourceStart??0}
        else if(start>0&&start>=first.text.length){throw new Error('消息整理进度不完整')}
        if(retryId===0&&(first.text.length>24000||start>0)){
          messages.splice(0,messages.length,autoMemorySlice(first,start))
        }else if(retryId===0){
          let size=0;let count=0
          for(const message of messages){if(message.text.length>24000||size+message.text.length>48000){break};size+=message.text.length;count++}
          messages.splice(count)
        }
        const saved = await tx.querySql('SELECT source_id FROM conversation_source_progress WHERE conversation_id=? AND story_id=?', [conversationId,token.storyId])
        try { if (saved.goToFirstRow()) { sourceId=saved.getString(0) } } finally { saved.close() }
        // Resolve a character's current/event-linked bucket, not every subject
        // ever seen in this conversation. Dense text is processed in consecutive
        // source ranges; 128 is a planning target, never a whole-cast ceiling.
        while(true){
          const text=messages.map((m:AutoMemoryMessage)=>m.text).join('\n')
          const frame=await this.compileIn(tx,token,text,null,true)
          passages=sourceId?await this.searchIn(tx,token.storyId,sourceId,text,8,-1):[]
          const focus=Array.from(new Set<number>(frame.states.flatMap((s:AutoMemoryCurrentState)=>[s.subjectId,s.knowerId])))
          const candidates=await this.identityCandidatesIn(tx,token,text,focus,passages)
          const names=new Set<string>(candidates.filter((e:AutoMemoryEntity)=>text.includes(e.name)).map((e:AutoMemoryEntity)=>e.name))
          if(retryId===0&&(candidates.length>128||names.size>32)){
            if(messages.length>1){messages.splice(1);continue}
            if(messages[0].text.length>256){
              messages.splice(0,1,autoMemorySlice(first,start,Math.ceil(messages[0].text.length/2)));continue
            }
          }
          entities.push(...candidates)
          const part=messages[0]
          if(retryId>0){previous='本轮重新整理已保存的原始消息片段，保留其原有时间位置。\n'}
          else if(part.sourceLength!==undefined){
            previous=`整条消息开头（仅助理解假设/回忆/引语范围）：${start>0?first.text.substring(0,800):''}\n相邻上下文仅用于理解，不重复提取：${first.text.substring(Math.max(0,start-800),start)}\n后文：${first.text.substring(start+part.text.length,start+part.text.length+800)}\n`
          }
          previous+=`${frame.current}\n已有故事时点目录（ID只引用这里的节点）：${frame.timeDirectory}`
          break
        }
        const player=new AutoMemoryEntity();player.id=0;player.name='当前玩家本人（会话内工作身份，不是NPC，AI台词中的我不绑定到此身份）';entities.push(player)
        timeNodeIds=await new NarrativeAssociationIndex().nodeIdsIn(tx,token)
        await tx.commit()
      } catch (error) { await rollbackAuto(tx,error) }
      batches++
      if (onProgress !== undefined) {
        const part=messages[0]
        const detail=part.sourceLength!==undefined?` · 分段 ${part.sourceStart!+part.text.length}/${part.sourceLength} 字符`:''
        onProgress(`正在自动整理剧情时间与人物状态 · 第 ${batches} 批${detail}…`)
      }
      let plan: AutoMemoryPlan | undefined;let raw='';let feedback=''
      // Shape differences are handled locally, not by a second paid request.
      result.attempts++
      try { raw = await provider.extract(messages,entities,passages,previous) }
      catch (error) {
        let reason='整理服务请求未完成，请检查自动整理连接后继续',incomplete=false
        if(error instanceof AiRequestFailure){
          raw=error.responseText
          const d=error.diagnostic
          incomplete=d.responseIncomplete
          if(d.finishReason==='length'){reason='整理输出达到所选 Token 预算，可调整预算后重试或对照原文补入'}
          else if(d.responseIncomplete){reason='整理返回未完整结束，已收到的内容已保留，可核对后补入'}
          else if(d.kind==='configuration'){reason='整理连接配置不完整，请检查自动整理设置'}
          else if(d.kind==='http'){reason=`整理服务返回 HTTP ${d.httpStatus??0}，请检查账号、模型或服务状态`}
          else if(d.kind==='network'){reason='整理连接中断，原始消息与已完成进度保留'}
          else if(d.kind==='cancelled'){reason='整理已停止，原始消息与已完成进度保留'}
          else if(d.kind==='invalid_json'){reason='整理服务返回格式无法识别，已保留返回供补入'}
          else if(d.kind==='refusal'){reason='整理模型未接受本次请求，可更换整理连接或手动补入'}
          else if(d.kind==='empty_content'){reason='整理服务未返回正文，原始消息仍保留'}
        }
        await this.recordAttempt(token,messages,1,'unavailable',reason,raw)
        if(raw){
          const retained=new AutoMemoryPlan();retained.issues=[]
          for(const message of messages){const turn=new AutoMemoryTurn();turn.messageId=message.id;retained.turns.push(turn)
            const issue=new AutoMemoryIssue();issue.messageId=message.id;issue.ordinal=-1
            // Keep the original paid return above, but do not let automatic local
            // recovery mistake a syntactically valid prefix for complete coverage.
            issue.raw=incomplete?JSON.stringify({version:'auto-memory-incomplete',raw:raw}):raw
            issue.reason=reason;retained.issues.push(issue)}
          await this.applyResult(token,retained,messages,passages,retryId)
        }
        result.deferred = true; result.warning = `${reason}。可在“游玩档案”中继续处理，本轮聊天可继续。`; return result
      }
      try { plan = receiveAutoMemory(raw,messages,entities,passages.map((p: RagPassage) => p.id),timeNodeIds) }
      catch (error) { feedback = autoCandidateDiagnostic(error) }
      await this.recordAttempt(token,messages,1,plan === undefined ? 'invalid' : (plan.issues?.length??0)>0?'partial':'validated',plan === undefined ? feedback : '',raw)
      if (plan === undefined) {
        plan=new AutoMemoryPlan();plan.issues=[]
        for(const message of messages){
          const turn=new AutoMemoryTurn();turn.messageId=message.id;plan.turns.push(turn)
          const issue=new AutoMemoryIssue();issue.messageId=message.id;issue.ordinal=-1;issue.raw=raw;issue.reason='完整返回无法解析，已保留对应原始消息';plan.issues.push(issue)
        }
      }
      // 保存/版本/事务错误仍抛出，不能把真实数据损坏伪装成提取降级。
      await this.applyResult(token,plan,messages,passages,retryId)
      if((plan.issues?.length??0)>0){result.deferred=true;result.warning='有效资料已保存；未确定条目已完整归档待核对，后续消息照常整理，未自动付费重试。'}
      await new Promise<void>((resolve) => setTimeout(resolve,0))
    }
  }

  private async identityCandidatesIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,text:string,focus:number[],passages:RagPassage[]):Promise<AutoMemoryEntity[]>{
    const nearby=passages.length?` AND (${passages.map(()=>'(chunk.start_offset<? AND chunk.end_offset>?)').join(' OR ')})`:''
    const bounds:number[]=[];for(const passage of passages){bounds.push(passage.endOffset,passage.startOffset)}
    const rows=await tx.querySql(`WITH known_subjects AS (
      SELECT DISTINCT c.subject_id FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id
      WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')}),
      named_aliases AS (SELECT DISTINCT c.subject_id FROM auto_memory_changes c JOIN auto_memory_turns t ON t.id=c.turn_id
      WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')}
      AND c.attribute IN('姓名','别名') AND INSTR(?,c.value)>0)
      SELECT o.id,o.canonical_name FROM story_objects o WHERE o.story_id=?
      AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities private_owner WHERE private_owner.object_id=o.id AND private_owner.conversation_id!=?) AND
      (o.id IN(SELECT object_id FROM narrative_cast_identities WHERE conversation_id=?) OR o.id IN(SELECT CAST(value AS INTEGER) FROM json_each(?)) OR
       o.id IN(SELECT subject_id FROM named_aliases) OR
       (INSTR(?,o.canonical_name)>0 AND (o.id IN(SELECT subject_id FROM known_subjects) OR o.is_confirmed=1 OR EXISTS(SELECT 1 FROM object_mentions mention CROSS JOIN story_chunks chunk ON chunk.id=mention.chunk_id
         CROSS JOIN conversation_source_progress p ON p.story_id=chunk.story_id AND p.source_id=chunk.source_id
         WHERE p.conversation_id=? AND mention.story_id=o.story_id AND mention.object_id=o.id AND chunk.start_offset>=p.section_start AND chunk.end_offset<=p.allowed_end ${nearby}))))
      AND (o.is_confirmed=1 OR NOT EXISTS(SELECT 1 FROM auto_memory_changes bound JOIN auto_memory_turns bt ON bt.id=bound.turn_id
        JOIN story_objects working ON working.id=bound.subject_id WHERE bt.conversation_id=? AND bt.status='active' AND working.id!=o.id
        AND ${validAutoEvidence('bt')} AND working.story_id=o.story_id AND working.canonical_name=o.canonical_name))
      ORDER BY o.is_confirmed DESC,o.id`,[token.conversationId,token.conversationId,text,token.storyId,token.conversationId,token.conversationId,JSON.stringify(focus),text,token.conversationId,...bounds,token.conversationId])
    const result:AutoMemoryEntity[]=[]
    try{if(rows.goToFirstRow()){do{const e=new AutoMemoryEntity();e.id=rows.getLong(0);e.name=rows.getString(1);result.push(e)}while(rows.goToNextRow())}}finally{rows.close()}
    return result
  }

  /** Reference scope is already known from the completed writer task. Keep its
   * prose, complete bookkeeping locally, and never pay to extract it as gameplay.
   */
  private async acknowledgeReferenceReplies(conversationId:string):Promise<void>{
    while(true){
      const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
      let token=new NarrativeBranchToken();const messages:AutoMemoryMessage[]=[]
      try{
        token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
        const rows=await tx.querySql(`SELECT m.id,v.revision,m.content FROM messages m JOIN narrative_message_versions v
          ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
          WHERE m.conversation_id=? AND m.is_error=0 AND ${proseMemoryEligible('m')} AND ${worldbookReferenceReplySql('m')}
          AND NOT EXISTS(SELECT 1 FROM auto_memory_turns t WHERE t.conversation_id=m.conversation_id AND t.message_id=m.id
            AND t.revision=v.revision AND t.status='active' AND t.is_complete=1) ORDER BY m.id LIMIT 32`,[conversationId])
        try{if(rows.goToFirstRow()){do{const m=new AutoMemoryMessage();m.id=rows.getLong(0);m.revision=rows.getLong(1);m.role='assistant';m.text=rows.getString(2);messages.push(m)}while(rows.goToNextRow())}}finally{rows.close()}
        await tx.commit()
      }catch(error){await rollbackAuto(tx,error)}
      if(!messages.length){return}
      const plan=new AutoMemoryPlan()
      for(const m of messages){const turn=new AutoMemoryTurn();turn.messageId=m.id;turn.mode='question';plan.turns.push(turn)}
      await this.apply(token,plan,messages,[])
    }
  }

  /** 人物卡ID与故事对象ID明确绑定，给原作中不存在的玩家人物一个本会话稳定身份。 */
  private async ensureCastIdentities(conversationId:string):Promise<void>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{const token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
      const cards=await new ConversationCastStore(this.db).listIn(tx,conversationId)
      for(const card of cards){
        const bound=await tx.querySql('SELECT object_id FROM narrative_cast_identities WHERE conversation_id=? AND card_id=?',[conversationId,card.id])
        let exists=false;try{exists=bound.goToFirstRow()}finally{bound.close()};if(exists){continue}
        const now=Date.now();const id=await tx.insert('story_objects',{story_id:token.storyId,object_type:'character',canonical_name:card.name,
          aliases:card.aliases,summary:'',status:'gameplay-card',is_confirmed:0,created_at:now,updated_at:now})
        await tx.insert('narrative_cast_identities',{conversation_id:conversationId,card_id:card.id,object_id:id})
      };await tx.commit()
    }catch(error){await rollbackAuto(tx,error)}
  }

  private async recordAttempt(token: NarrativeBranchToken, messages: AutoMemoryMessage[], attempt: number, outcome: string, diagnostic: string, raw: string): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await new NarrativeMemoryStore(this.db).checkToken(tx,token)
      await tx.insert('auto_memory_attempts',{ conversation_id: token.conversationId, branch_version: token.version,
        message_versions: JSON.stringify(messages.map((m: AutoMemoryMessage) => [m.id,m.revision])), attempt: attempt,
        outcome: outcome, diagnostic: diagnostic, candidate_json: raw, candidate_truncated: 0, created_at: Date.now() })
      await tx.commit()
    } catch (error) { await rollbackAuto(tx,error) }
  }

  /** Re-read saved failed envelopes only. No network, no replay of stale message revisions. */
  async recoverPending(conversationId:string):Promise<number>{
    const rows=await this.db.querySql(`SELECT DISTINCT t.id FROM auto_memory_turns t JOIN auto_memory_pending_changes p ON p.turn_id=t.id
      WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')} AND p.ordinal=-1
      AND NOT EXISTS(SELECT 1 FROM auto_memory_changes c WHERE c.turn_id=t.id
        AND NOT EXISTS(SELECT 1 FROM memory_manual_edits e WHERE e.scope='play' AND e.owner=t.conversation_id
          AND e.record_id=c.id AND e.undone=0 AND e.after_json<>'')) ORDER BY t.message_id,t.segment_start`,[conversationId])
    const ids:number[]=[];try{if(rows.goToFirstRow()){do{ids.push(rows.getLong(0))}while(rows.goToNextRow())}}finally{rows.close()}
    let recovered=0
    for(const id of ids){
      const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
      let token=new NarrativeBranchToken();let message=new AutoMemoryMessage();let plan:AutoMemoryPlan|undefined;const passages:RagPassage[]=[]
      try{
        token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
        const source=await tx.querySql(`SELECT t.message_id,t.revision,t.segment_start,t.segment_end,p.raw_json,
          COALESCE(m.content,cfg.content,''),COALESCE(m.role,'user') FROM auto_memory_turns t JOIN auto_memory_pending_changes p ON p.turn_id=t.id
          LEFT JOIN messages m ON m.id=t.message_id AND m.conversation_id=t.conversation_id
          LEFT JOIN auto_memory_configuration cfg ON cfg.id=-t.message_id AND cfg.conversation_id=t.conversation_id
          WHERE t.id=? AND t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')} AND p.ordinal=-1 ORDER BY p.id LIMIT 1`,[id,conversationId])
        let raw=''
        try{if(source.goToFirstRow()){
          message.id=source.getLong(0);message.revision=source.getLong(1);const start=source.getLong(2);const end=source.getLong(3);raw=source.getString(4)
          const text=source.getString(5);message.text=text.substring(start,end);message.role=source.getString(6)
          if(start>0||end<text.length){message.sourceStart=start;message.sourceLength=text.length}
        }}finally{source.close()}
        if(raw){
          // A shell issue may store a turn rather than a complete envelope.
          let envelope:AutoMemoryPlan|undefined
          const scoped=analysisIsLabeled(raw)?await this.identityCandidatesIn(tx,token,message.text+'\n'+raw,[],[]):[]
          try{envelope=readAutoMemoryEnvelope(raw,[message],scoped)}catch(_){
            try{const turn=JSON.parse(raw) as AutoMemoryTurn;if(turn.messageId===message.id&&Array.isArray(turn.changes)){envelope=new AutoMemoryPlan();envelope.turns=[turn]}}catch(_){ }
          }
          if(envelope){
            const selected=new AutoMemoryPlan();selected.turns=envelope.turns.filter((t:AutoMemoryTurn)=>t.messageId===message.id)
            const entities=await this.entitiesForPlanIn(tx,selected,token.storyId,conversationId)
            const anchors=Array.from(new Set<number>(selected.turns.map((t:AutoMemoryTurn)=>t.anchorPassageId).filter((p:number)=>p>0)))
            for(const anchor of anchors){
              const p=await tx.querySql(`SELECT p.id,p.text,p.start_offset,p.end_offset FROM rag_passages p JOIN conversation_source_progress s
                ON s.story_id=p.story_id AND s.conversation_id=? WHERE p.id=? AND p.story_id=? AND p.source_kind='novel' AND p.conversation_id=''
                AND p.source_key IN(SELECT source_id||':block:'||block_index FROM import_evidence_blocks WHERE story_id=? AND source_id=s.source_id AND is_complete=1)`,[conversationId,anchor,token.storyId,token.storyId])
              try{if(p.goToFirstRow()){const passage=new RagPassage();passage.id=p.getLong(0);passage.text=p.getString(1);passage.startOffset=p.getLong(2);passage.endOffset=p.getLong(3);passages.push(passage)}}finally{p.close()}
            }
            plan=receiveAutoMemory(JSON.stringify(selected),[message],entities,passages.map((p:RagPassage)=>p.id),await new NarrativeAssociationIndex().nodeIdsIn(tx,token))
            if(plan.issues?.some((issue:AutoMemoryIssue)=>issue.ordinal===-1)){plan=undefined}
          }
        }
        await tx.commit()
      }catch(error){await rollbackAuto(tx,error)}
      if(plan!==undefined){await this.applyResult(token,plan,[message],passages,id);recovered++}
      await new Promise<void>((resolve)=>setTimeout(resolve,0))
    }
    if(recovered>0){
      const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
      try{const token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId);await new NarrativeAssociationIndex().synchronizeIn(tx,token);await tx.commit()}
      catch(error){await rollbackAuto(tx,error)}
    }
    return recovered
  }

  /**
   * 让用户在应用内明确要求重新整理结构异常的消息。
   * 普通聊天不会自动反复付费重发；只有点击重试后，下一次 prepare 才会重新请求这些消息。
   */
  async requestPendingRetry(conversationId:string):Promise<number>{
    await this.ensureRetryColumn()
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const rows=await tx.querySql(`SELECT COUNT(*) FROM auto_memory_turns t
        WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')} AND EXISTS(
          SELECT 1 FROM auto_memory_pending_changes p WHERE p.turn_id=t.id AND p.ordinal=-1
        )`,[conversationId])
      let count=0;try{if(rows.goToFirstRow()){count=rows.getLong(0)}}finally{rows.close()}
      await tx.execute(`UPDATE auto_memory_turns SET retry_requested=1 WHERE id IN(
        SELECT t.id FROM auto_memory_turns t WHERE t.conversation_id=? AND t.status='active' AND ${validAutoEvidence('t')}
        AND EXISTS(SELECT 1 FROM auto_memory_pending_changes p WHERE p.turn_id=t.id AND p.ordinal=-1))`,[conversationId])
      await tx.commit()
      return count
    }catch(error){await rollbackAuto(tx,error);throw new Error(error instanceof Error?error.message:'待整理资料未能加入重试队列')}
  }

  async apply(token: NarrativeBranchToken, plan: AutoMemoryPlan, messages: AutoMemoryMessage[], passages: RagPassage[]): Promise<void> {
    await this.applyResult(token,plan,messages,passages)
  }
  private async applyResult(token: NarrativeBranchToken, plan: AutoMemoryPlan, messages: AutoMemoryMessage[], passages: RagPassage[], recoveryId:number=0): Promise<void> {
    await this.ensureRetryColumn()
    // 即使调用者跳过parser，保存仍进行同样的来源核验。
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try {
      const memory=new NarrativeMemoryStore(this.db); await memory.checkToken(tx,token)
      const associations=new NarrativeAssociationIndex();await associations.synchronizeIn(tx,token)
      const validatedPlan=parseAutoMemory(JSON.stringify(plan),messages,await this.entitiesForPlanIn(tx,plan,token.storyId,token.conversationId),passages.map((p: RagPassage)=>p.id),await associations.nodeIdsIn(tx,token))
      for(const issue of validatedPlan.issues??[]){
        if(!messages.some((m:AutoMemoryMessage)=>m.id===issue.messageId)||!Number.isSafeInteger(issue.ordinal)||typeof issue.raw!=='string'||typeof issue.reason!=='string'){
          throw new Error('待核对条目来源无效')
        }
      }
      for (const turn of validatedPlan.turns) {
        const message=messages.find((m: AutoMemoryMessage)=>m.id===turn.messageId)!
        const source=message.id<0?await tx.querySql(`SELECT cfg.content,'user' FROM auto_memory_configuration cfg JOIN conversations c ON c.id=cfg.conversation_id
          WHERE cfg.id=? AND cfg.conversation_id=? AND cfg.story_id=? AND cfg.status='active' AND cfg.setup=c.setup AND cfg.opening=c.opening
          AND cfg.persona_type=c.persona_type AND cfg.persona_character_id=c.persona_character_id AND cfg.persona_name=c.persona_name`,[-message.id,token.conversationId,token.storyId]):await tx.querySql(`SELECT m.content,m.role FROM messages m JOIN narrative_message_versions v ON v.message_id=m.id
          AND v.conversation_id=m.conversation_id WHERE m.id=? AND m.conversation_id=? AND v.revision=? AND v.is_current=1 AND m.is_error=0 AND ${proseMemoryEligible('m')}`,
          [message.id,token.conversationId,message.revision])
        let sourceText=''
        const start=message.sourceStart??0
        try {
          if(!source.goToFirstRow()){throw new Error('自动记忆来源已变更')}
          sourceText=source.getString(0)
          if(!Number.isSafeInteger(start)||start<0||start+message.text.length>sourceText.length||
            (message.sourceLength!==undefined&&message.sourceLength!==sourceText.length)||
            sourceText.substring(start,start+message.text.length)!==message.text||source.getString(1)!==message.role||
            (message.sourceLength===undefined&&(start!==0||message.text!==sourceText))||(!message.text.length&&sourceText.length>0)){
            throw new Error('自动记忆来源已变更')
          }
        }finally{source.close()}
        for(const change of turn.changes){change.start+=start;change.end+=start}
        if (turn.mode==='correction' && message.role!=='user') { throw new Error('AI补写不能擅自更正用户设定') }
        const old=await tx.querySql('SELECT id,status,payload_json,retry_requested,segment_end,is_complete FROM auto_memory_turns WHERE conversation_id=? AND message_id=? AND revision=? AND segment_start=?',[token.conversationId,message.id,message.revision,start])
        let oldId=0;let active=false;let oldPayload='';let retryRequested=false;let manualHolder=false
        try { if(old.goToFirstRow()){oldId=old.getLong(0);active=old.getString(1)==='active';oldPayload=old.getString(2);retryRequested=old.getLong(3)===1
          manualHolder=active&&oldPayload===''&&start===0&&old.getLong(4)===0&&old.getLong(5)===0} } finally {old.close()}
        let repairing=retryRequested||manualHolder
        if(active&&recoveryId===oldId){
          const allowed=await tx.querySql(`SELECT 1 FROM auto_memory_pending_changes WHERE turn_id=? AND ordinal=-1 LIMIT 1`,[oldId])
          try{repairing=allowed.goToFirstRow()}finally{allowed.close()}
          if(!repairing){throw new Error('待补资料已变化，请刷新后查看')}
        }
        if(active&&!repairing){
          if(oldPayload!==JSON.stringify(turn)){throw new Error('同一有效消息版本不能被重试改写记忆')}
          const pending=await tx.querySql('SELECT ordinal,raw_json,diagnostic FROM auto_memory_pending_changes WHERE turn_id=? ORDER BY id',[oldId])
          const saved:string[]=[];try{if(pending.goToFirstRow()){do{saved.push(JSON.stringify([pending.getLong(0),pending.getString(1),pending.getString(2)]))}while(pending.goToNextRow())}}finally{pending.close()}
          const expected=(validatedPlan.issues??[]).filter((issue)=>issue.messageId===message.id).map((issue)=>JSON.stringify([issue.ordinal,issue.raw,issue.reason]))
          if(JSON.stringify(saved)!==JSON.stringify(expected)){throw new Error('同一有效消息版本不能被重试改写待核对资料')}
          continue
        }
        const prefix=await tx.querySql(`SELECT COALESCE(MAX(segment_end),0),COALESCE(MAX(is_complete),0) FROM auto_memory_turns
          WHERE conversation_id=? AND message_id=? AND revision=? AND status='active'`,[token.conversationId,message.id,message.revision])
        try{if(!repairing&&prefix.goToFirstRow()&&(prefix.getLong(0)!==start||prefix.getLong(1)!==0)){throw new Error('长消息整理顺序已变更')}}finally{prefix.close()}
        const priorReadSources=new Map<number,string>();const priorReadSignatures=new Map<number,string>()
        if(oldId){const prior=await tx.querySql('SELECT subject_id,read_source_id,read_signature FROM auto_memory_changes WHERE turn_id=? AND read_original=1',[oldId])
          try{if(prior.goToFirstRow()){do{priorReadSources.set(prior.getLong(0),prior.getString(1));priorReadSignatures.set(prior.getLong(0),prior.getString(2))}while(prior.goToNextRow())}}finally{prior.close()}}
        if(oldId&&!repairing){await tx.execute('DELETE FROM auto_memory_changes WHERE turn_id=?',[oldId]);await tx.execute('DELETE FROM auto_memory_turns WHERE id=?',[oldId])}
        if(repairing){
          // Keep live user edits while repairing the model's result. Those
          // fields must not be overwritten by re-extracting the same source.
          const manual=await tx.querySql(`SELECT c.subject_id,c.attribute,c.knower_id FROM auto_memory_changes c WHERE c.turn_id=?
            AND EXISTS(SELECT 1 FROM memory_manual_edits e WHERE e.scope='play' AND e.owner=? AND e.record_id=c.id AND e.undone=0 AND e.after_json<>'')`,[oldId,token.conversationId])
          const protectedFields=new Set<string>()
          try{if(manual.goToFirstRow()){do{protectedFields.add(JSON.stringify([manual.getLong(0),manual.getString(1),manual.getLong(2)]))}while(manual.goToNextRow())}}finally{manual.close()}
          turn.changes=turn.changes.filter((change)=>!protectedFields.has(JSON.stringify([change.subjectId,change.attribute,change.knowerId])))
          await tx.execute('INSERT INTO auto_memory_receptions(turn_id,raw_json,diagnostic) SELECT turn_id,raw_json,diagnostic FROM auto_memory_pending_changes WHERE turn_id=?',[oldId])
          await tx.execute('DELETE FROM auto_memory_pending_changes WHERE turn_id=?',[oldId])
          await tx.execute('UPDATE auto_memory_turns SET mode=?,time_quote=?,anchor_passage_id=?,payload_json=?,retry_requested=0,segment_end=?,is_complete=? WHERE id=?',
            [turn.mode,turn.timeQuote,turn.anchorPassageId,JSON.stringify(turn),start+message.text.length,start+message.text.length===sourceText.length?1:0,oldId])
        }
        const id=repairing?oldId:await tx.insert('auto_memory_turns',{conversation_id:token.conversationId,story_id:token.storyId,message_id:message.id,revision:message.revision,
          mode:turn.mode,time_quote:turn.timeQuote,anchor_passage_id:turn.anchorPassageId,status:'active',payload_json:JSON.stringify(turn),
          segment_start:start,segment_end:start+message.text.length,is_complete:start+message.text.length===sourceText.length?1:0})
        const readingSource=await tx.querySql('SELECT source_id FROM conversation_source_progress WHERE conversation_id=? AND story_id=?',[token.conversationId,token.storyId])
        let readSourceId='';try{if(readingSource.goToFirstRow()){readSourceId=readingSource.getString(0)}}finally{readingSource.close()}
        const playerIdentity=await this.playerSignatureIn(tx,token.conversationId)
        for(const change of turn.changes){
          const boundSource=priorReadSources.get(change.subjectId)??readSourceId
          const signature=change.readOriginal?(priorReadSignatures.get(change.subjectId)??await this.sourceSignatureIn(tx,token.storyId,boundSource)):''
          await tx.insert('auto_memory_changes',{turn_id:id,subject_id:change.subjectId,attribute:change.attribute,value:change.value,
          quote:change.quote,start_offset:change.start,end_offset:change.end,temporal_mode:change.mode,knower_id:change.knowerId,read_original:change.readOriginal?1:0,
          read_source_id:change.attribute==='原作阅读'?boundSource:'',read_signature:signature,player_signature:change.subjectId===0?playerIdentity:'',
          target_id:change.targetId??null,facet:change.facet??'',basis:change.basis??'explicit'})}
        for(const issue of validatedPlan.issues??[]){if(issue.messageId===message.id){
          await tx.insert('auto_memory_pending_changes',{turn_id:id,ordinal:issue.ordinal,raw_json:issue.raw,diagnostic:issue.reason})
        }}
        await associations.indexTurnIn(tx,token,id,turn,repairing)
        if(message.id>0 && token.storyTime!==null && ['advance','correction'].indexOf(turn.mode)>=0){
          for(const change of turn.changes){
            if(change.mode!=='current' || change.knowerId!==0 || change.subjectId<=0){continue}
            const conflict=await tx.querySql(`SELECT id FROM narrative_facts WHERE story_id=? AND subject_id=? AND predicate=?
              AND kind='canon' AND status='active' AND confirmed=1 AND value!=? AND valid_from IS NOT NULL AND valid_from<=?
              AND (valid_to IS NULL OR valid_to>?) LIMIT 1`,[token.storyId,change.subjectId,change.attribute,change.value,token.storyTime,token.storyTime])
            let diverges=false;try{diverges=conflict.goToFirstRow()}finally{conflict.close()}
            if(diverges){await appendPlotNodeIn(tx,token,message.id,message.revision,'automatic',id);break}
          }
        }
        if(turn.anchorPassageId>0){
          const p=passages.find((item: RagPassage)=>item.id===turn.anchorPassageId)!
          const saved=await tx.querySql(`SELECT source_id FROM conversation_source_progress WHERE conversation_id=? AND story_id=?`,[token.conversationId,token.storyId])
          let sourceId='';try{if(saved.goToFirstRow()){sourceId=saved.getString(0)}}finally{saved.close()}
          const evidence=await tx.querySql(`SELECT p.id FROM rag_passages p WHERE p.id=? AND p.story_id=? AND p.source_kind='novel' AND p.conversation_id=''
            AND p.text=? AND p.start_offset=? AND p.end_offset=? AND p.source_key IN (SELECT source_id||':block:'||block_index FROM import_evidence_blocks
              WHERE story_id=? AND source_id=? AND is_complete=1)`,[p.id,token.storyId,p.text,p.startOffset,p.endOffset,token.storyId,sourceId])
          try{if(!sourceId || !evidence.goToFirstRow()){throw new Error('自动原文锚点来源失效')}}finally{evidence.close()}
          // 只改原文参考窗口，不伪造日历时间；独立事件图仍保留自己的证据。
          await tx.execute("UPDATE conversation_source_progress SET section_start=?,allowed_end=?,title=? WHERE conversation_id=? AND story_id=? AND reference_mode='chapter'",
            [p.startOffset,p.endOffset,`自动剧情定位 · 原文 ${p.startOffset}～${p.endOffset}`,token.conversationId,token.storyId])
        }
      }
      await tx.commit()
    }catch(error){await rollbackAuto(tx,error)}
  }

  private async entitiesForPlanIn(tx:relationalStore.Transaction,plan: AutoMemoryPlan,storyId:string,conversationId:string):Promise<AutoMemoryEntity[]>{
    const ids:number[]=[];for(const turn of plan.turns){for(const change of turn.changes){ids.push(change.subjectId,...(change.relatedIds??[]));if(change.targetId!==undefined){ids.push(change.targetId)};if(change.knowerId>0){ids.push(change.knowerId)}}}
    const player=new AutoMemoryEntity();player.id=0;player.name='当前玩家本人'
    if(!ids.length){return [player]}
    const identityIds=Array.from(new Set<number>(ids));const result:AutoMemoryEntity[]=[player]
    for(let offset=0;offset<identityIds.length;offset+=200){
      const batch=identityIds.slice(offset,offset+200)
      const rows=await tx.querySql(`SELECT o.id,o.canonical_name FROM story_objects o WHERE o.story_id=? AND o.id IN (${batch.map(()=>'?').join(',')})
        AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities owner WHERE owner.object_id=o.id AND owner.conversation_id!=?)`,[storyId,...batch,conversationId])
      try{if(rows.goToFirstRow()){do{const e=new AutoMemoryEntity();e.id=rows.getLong(0);e.name=rows.getString(1);result.push(e)}while(rows.goToNextRow())}}finally{rows.close()}
    }
    return result
  }

  async sourceSearch(storyId:string,sourceId:string,query:string,limit:number=6,after:number=-1):Promise<RagPassage[]>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{const result=await this.searchIn(tx,storyId,sourceId,query,limit,after);await tx.commit();return result}catch(error){await rollbackAuto(tx,error);return []}
  }

  private async sourceSignatureIn(tx:relationalStore.Transaction,storyId:string,sourceId:string):Promise<string>{
    if(!sourceId){return ''}
    const rows=await tx.querySql(`SELECT GROUP_CONCAT(digest,'|') FROM (SELECT digest FROM import_evidence_blocks
      WHERE story_id=? AND source_id=? AND is_complete=1 ORDER BY block_index)`,[storyId,sourceId])
    try{return rows.goToFirstRow()&&!rows.isColumnNull(0)?rows.getString(0):''}finally{rows.close()}
  }
  private async playerSignatureIn(tx:relationalStore.Transaction,conversationId:string):Promise<string>{
    const row=await tx.querySql('SELECT persona_type,persona_character_id,persona_name FROM conversations WHERE id=? AND deleted_at=0',[conversationId])
    try{if(!row.goToFirstRow()){throw new Error('当前玩家身份不可用')};return JSON.stringify([row.getString(0),row.getLong(1),row.getString(2)])}finally{row.close()}
  }

  private async ensureConfiguration(conversationId:string):Promise<void>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
      const row=await tx.querySql('SELECT setup,opening,persona_type,persona_character_id,persona_name FROM conversations WHERE id=? AND deleted_at=0',[conversationId])
      let setup='';let opening='';let persona='';let personaId=0;let personaName=''
      try{if(!row.goToFirstRow()){throw new Error('会话配置不存在')};setup=row.getString(0);opening=row.getString(1);persona=row.getString(2);personaId=row.getLong(3);personaName=row.getString(4)}finally{row.close()}
      const old=await tx.querySql(`SELECT id FROM auto_memory_configuration WHERE conversation_id=? AND story_id=? AND status='active'
        AND setup=? AND opening=? AND persona_type=? AND persona_character_id=? AND persona_name=?`,[conversationId,token.storyId,setup,opening,persona,personaId,personaName])
      let same=false;try{same=old.goToFirstRow()}finally{old.close()}
      const prior=await tx.querySql("SELECT id FROM auto_memory_configuration WHERE conversation_id=? AND status='active' LIMIT 1",[conversationId])
      let hadActive=false;try{hadActive=prior.goToFirstRow()}finally{prior.close()}
      if(!same&&(setup.trim()||opening.trim()||hadActive)){
        await tx.execute("UPDATE auto_memory_configuration SET status='invalid' WHERE conversation_id=? AND status='active'",[conversationId])
        if(setup.trim()||opening.trim()){await tx.insert('auto_memory_configuration',{conversation_id:conversationId,story_id:token.storyId,setup:setup,opening:opening,
          persona_type:persona,persona_character_id:personaId,persona_name:personaName,content:[setup,opening].filter((s:string)=>s.trim()).join('\n'),status:'active'})}
      }
      await tx.commit()
    }catch(error){await rollbackAuto(tx,error)}
  }

  /** 编辑/撤回后自动恢复最近仍有效的原文定位；不让旧自动书签留在未来。 */
  private async synchronizeReference(conversationId:string):Promise<void>{
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
      const current=await tx.querySql('SELECT source_id,section_start,allowed_end,title FROM conversation_source_progress WHERE conversation_id=? AND story_id=?',[conversationId,token.storyId])
      let sourceId='';let start=0;let end=0;let title=''
      try{if(current.goToFirstRow()){sourceId=current.getString(0);start=current.getLong(1);end=current.getLong(2);title=current.getString(3)}}finally{current.close()}
      if(!sourceId){await tx.commit();return}
      const base=await tx.querySql('SELECT source_id,section_start,allowed_end,title FROM auto_memory_source_baseline WHERE conversation_id=?',[conversationId])
      let exists=false;let baseSource='';let baseStart=0;let baseEnd=0;let baseTitle=''
      try{if(base.goToFirstRow()){exists=true;baseSource=base.getString(0);baseStart=base.getLong(1);baseEnd=base.getLong(2);baseTitle=base.getString(3)}}finally{base.close()}
      if(!exists||baseSource!==sourceId||!title.startsWith('自动剧情定位')){
        if(!exists||baseSource!==sourceId||baseStart!==start||baseEnd!==end||baseTitle!==title){await tx.execute(`INSERT OR REPLACE INTO auto_memory_source_baseline
          (conversation_id,story_id,source_id,section_start,allowed_end,title) VALUES(?,?,?,?,?,?)`,[conversationId,token.storyId,sourceId,start,end,title])}
        await tx.commit();return
      }
      const latest=await tx.querySql(`SELECT p.start_offset,p.end_offset FROM auto_memory_turns t JOIN rag_passages p ON p.id=t.anchor_passage_id
        WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validAutoEvidence('t')}
        AND p.story_id=t.story_id AND p.source_kind='novel' AND p.source_key IN(SELECT source_id||':block:'||block_index FROM import_evidence_blocks WHERE story_id=? AND source_id=? AND is_complete=1)
        ORDER BY t.message_id DESC LIMIT 1`,[conversationId,token.storyId,token.storyId,sourceId])
      let nextStart=baseStart;let nextEnd=baseEnd;let nextTitle=baseTitle
      try{if(latest.goToFirstRow()){nextStart=latest.getLong(0);nextEnd=latest.getLong(1);nextTitle=`自动剧情定位 · 原文 ${nextStart}～${nextEnd}`}}finally{latest.close()}
      if(start!==nextStart||end!==nextEnd||title!==nextTitle){await tx.execute("UPDATE conversation_source_progress SET section_start=?,allowed_end=?,title=? WHERE conversation_id=? AND story_id=? AND reference_mode='chapter'",
        [nextStart,nextEnd,nextTitle,conversationId,token.storyId])}
      await tx.commit()
    }catch(error){await rollbackAuto(tx,error)}
  }

  private async searchIn(tx:relationalStore.Transaction,storyId:string,sourceId:string,query:string,limit:number,after:number):Promise<RagPassage[]>{
    const terms=Array.from(ragTerms(query).keys())
    if(!terms.length){return []}
    if(!Number.isSafeInteger(limit)||limit<1||limit>12){throw new Error('提前资料预算无效')}
    const ready=await tx.querySql('SELECT version FROM rag_import_versions WHERE story_id=? AND source_id=?',[storyId,sourceId])
    try{if(!ready.goToFirstRow()||ready.getLong(0)<3){throw new Error('原作索引未完成')}}finally{ready.close()}
    const blocks=await tx.querySql('SELECT block_index,start_offset,end_offset,is_complete FROM import_evidence_blocks WHERE story_id=? AND source_id=? ORDER BY block_index',[storyId,sourceId])
    let expected=0;let covered=0
    try{if(!blocks.goToFirstRow()){throw new Error('原作来源分块缺失')};do{
      if(blocks.getLong(0)!==expected||blocks.getLong(1)<0||blocks.getLong(1)>covered||blocks.getLong(2)<covered||blocks.getLong(3)!==1){throw new Error('原作来源分块不完整')}
      expected++;covered=blocks.getLong(2)
    }while(blocks.goToNextRow())}finally{blocks.close()}
    const rows=await tx.querySql(`SELECT p.id,p.source_key,p.sequence_no,p.start_offset,p.end_offset,p.text,
      SUM(1.0+MIN(t.frequency,3)*0.2)/(0.5+LENGTH(p.text)/800.0) AS score FROM rag_terms t JOIN rag_passages p ON p.id=t.passage_id
      WHERE t.term IN (SELECT value FROM json_each(?)) AND p.story_id=? AND p.source_kind='novel' AND p.conversation_id=''
      AND p.end_offset>? AND p.source_key IN(SELECT source_id||':block:'||block_index FROM import_evidence_blocks WHERE story_id=? AND source_id=? AND is_complete=1)
      AND EXISTS(SELECT 1 FROM story_chunks c WHERE c.story_id=p.story_id AND c.source_id=? AND c.start_offset=p.start_offset AND c.end_offset=p.end_offset AND c.text=p.text)
      GROUP BY p.id ORDER BY score DESC,p.start_offset,p.id LIMIT ?`,[JSON.stringify(terms),storyId,after,storyId,sourceId,sourceId,limit])
    const result:RagPassage[]=[];try{if(rows.goToFirstRow()){do{const p=new RagPassage();p.id=rows.getLong(0);p.storyId=storyId;p.sourceKey=rows.getString(1);
      p.sequenceNo=rows.getLong(2);p.startOffset=rows.getLong(3);p.endOffset=rows.getLong(4);p.text=rows.getString(5);p.score=rows.getDouble(6);result.push(p)}while(rows.goToNextRow())}}finally{rows.close()}
    result.sort((a:RagPassage,b:RagPassage)=>a.startOffset-b.startOffset||a.id-b.id);return result
  }

  async compileIn(tx:relationalStore.Transaction,token:NarrativeBranchToken,query:string,actorId:number|null,narrator:boolean,includeOriginal:boolean=true,includeRecentSources:boolean=true,turnScoped:boolean=false):Promise<AutoMemoryFrame>{
    const frame=new AutoMemoryFrame();const playerIdentity=await this.playerSignatureIn(tx,token.conversationId)
    frame.organizedMessageIds=await organizedHistoryMessagesIn(tx,token,validAutoEvidence('t'))
    const coverage=await automaticMemoryCoverageIn(tx,token,validAutoEvidence('t'))
    frame.pendingCount=coverage.unprocessedCount;frame.pendingChangeCount=coverage.pendingChangeCount;frame.pendingSourceCount=coverage.pendingSourceCount
    const association=await new NarrativeAssociationIndex().compileIn(tx,token,query,actorId,narrator,playerIdentity,validAutoEvidence('t'),0,coverage,turnScoped)
    frame.recallQuery=association.recallQuery
    frame.requestedEventMessageIds=association.requestedEventMessages
    const pendingMessages:number[]=[];const pendingCandidates:string[]=[]
    if(narrator){
      const terms=JSON.stringify(Array.from(ragTerms(association.recallQuery??query).keys()))
      const match=`EXISTS(SELECT 1 FROM json_each(?) needle WHERE INSTR(p.raw_json,needle.value)>0
        OR INSTR(COALESCE(pending_source.content,pending_config.content,''),needle.value)>0)`
      const unresolved=await tx.querySql(`SELECT t.message_id,p.raw_json,p.diagnostic FROM auto_memory_pending_changes p
        JOIN auto_memory_turns t ON t.id=p.turn_id
        LEFT JOIN messages pending_source ON pending_source.id=t.message_id AND pending_source.conversation_id=t.conversation_id
        LEFT JOIN auto_memory_configuration pending_config ON pending_config.id=-t.message_id AND pending_config.conversation_id=t.conversation_id
        WHERE t.conversation_id=? AND t.story_id=? AND t.status='active'
        AND ${validAutoEvidence('t')} AND ((${match}) OR t.message_id=(SELECT MAX(latest.message_id) FROM auto_memory_turns latest
          WHERE latest.conversation_id=t.conversation_id AND latest.status='active')) ORDER BY t.message_id DESC,p.id DESC LIMIT 8`,
        [token.conversationId,token.storyId,terms])
      try{if(unresolved.goToFirstRow()){do{pendingMessages.push(unresolved.getLong(0));pendingCandidates.push(JSON.stringify({
        messageId:unresolved.getLong(0),reason:unresolved.getString(2),source:'须从对应消息原文核对'}))}while(unresolved.goToNextRow())}}finally{unresolved.close()}
    }
    const turns=await tx.querySql(`SELECT t.id,t.message_id,t.revision,t.mode,t.time_quote FROM auto_memory_turns t
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validAutoEvidence('t')} AND t.mode IN('advance','correction') ORDER BY t.message_id DESC,t.id DESC LIMIT 1`,[token.conversationId,token.storyId])
    let currentId=0;let timeQuote='';try{if(turns.goToFirstRow()){currentId=turns.getLong(0);frame.currentMessageId=turns.getLong(1);timeQuote=turns.getString(4)}}finally{turns.close()}
    frame.current=`自动剧情锚点=${currentId||'未知'}；明确时点原句=${JSON.stringify(narrator?timeQuote:'')}；消息序号仅标识本分支推进顺序，不是日期。\n`
    if(pendingCandidates.length){frame.current+=`以下消息有未入状态索引的条目，不是已确认事实；只引用对应原始消息及其时点，不将待核对产物作为事实：\n${pendingCandidates.join('\n')}\n`}
    const playlineRows:string[]=[]
    if(narrator && includeRecentSources){
    const playline=await tx.querySql(`SELECT t.message_id,t.revision,t.mode,t.time_quote,m.role,m.content,t.segment_start,t.segment_end
      FROM auto_memory_turns t JOIN messages m ON m.id=t.message_id AND m.conversation_id=t.conversation_id
      JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.revision=t.revision AND v.is_current=1
      WHERE t.conversation_id=? AND t.story_id=? AND t.status='active' AND ${validAutoEvidence('t')}
      ORDER BY t.message_id DESC,t.id DESC LIMIT 16`,[token.conversationId,token.storyId])
    try{if(playline.goToFirstRow()){do{
      const start=playline.getLong(6);const end=playline.getLong(7)
      const text=playline.getString(5).substring(start,end>0?Math.min(end,start+720):start+720)
      playlineRows.unshift(JSON.stringify({messageId:playline.getLong(0),revision:playline.getLong(1),role:playline.getString(4),mode:playline.getString(2),timeQuote:playline.getString(3),text:text}))
    }while(playline.goToNextRow())}}finally{playline.close()}
    }
    // 不删除旧值：当前值与历史记录分开。当前响应只读取自身认知或旁白世界状态。
    frame.current+=`当前状态（按对象及故事时间节点投影）：\n${association.current}\n`
    if(association.lastKnown){frame.current+=`上次已知状态（仅为最近一次已核对的记录；后续资料有缺口，不能断言仍是现在，以最新原文为准，也不能推定这些事实已被推翻）：\n${association.lastKnown}\n`}
    frame.current+=`历史记录（跨轮次关联召回，不移动当前剧情）：\n${association.history}\n`
    frame.states=association.states;frame.relatedMessageIds=Array.from(new Set<number>([...association.evidenceMessages,...pendingMessages.filter((id:number)=>id>0)]));frame.timeDirectory=association.directory;frame.timeNodeId=association.cursor
    if(narrator && playlineRows.length>0){frame.current+=`本分支已结构化游玩线（近期原文补充；故事进度以事件节点为准）：\n${playlineRows.join('\n')}\n`}
    const readerSources:AutoReaderSource[]=[]
    for(const state of frame.states){
      if(state.attribute!=='原作阅读'){continue}
      const reading=await tx.querySql(`SELECT c.read_source_id,c.read_signature,c.read_original FROM auto_memory_changes c
        JOIN auto_memory_turns t ON t.id=c.turn_id WHERE t.conversation_id=? AND t.message_id=? AND t.revision=? AND t.status='active'
        AND c.subject_id=? AND c.attribute=? AND c.value=? AND c.knower_id=? AND ${validAutoEvidence('t')}`,
        [token.conversationId,state.messageId,state.revision,state.subjectId,state.attribute,state.value,state.knowerId])
      try{if(reading.goToFirstRow()&&reading.getLong(2)===1&&reading.getString(0)&&reading.getString(1)&&(narrator||state.knowerId===actorId)){
        const item=new AutoReaderSource();item.subjectId=state.subjectId;item.sourceId=reading.getString(0);item.signature=reading.getString(1);readerSources.push(item)
      }}finally{reading.close()}
    }
    if (frame.pendingCount > 0 || frame.pendingChangeCount > 0) {
      frame.current += `\n记忆覆盖不完整：${frame.pendingCount}条来源尚未完整处理；${frame.pendingSourceCount}条已处理来源仍有${frame.pendingChangeCount}项资料待核对。处理过不等于资料完整。上次已知状态保留作参考，不否定最新原文；待核对产物不作为事实，未提供的经历保持未知。\n`
    }
    const config=await tx.querySql('SELECT persona_type FROM conversations WHERE id=? AND story_id=? AND deleted_at=0',[token.conversationId,token.storyId])
    let god=false;try{god=config.goToFirstRow()&&config.getString(0)==='god'}finally{config.close()}
    let sourceId='';let end=0
    const progress=await tx.querySql('SELECT source_id,allowed_end FROM conversation_source_progress WHERE conversation_id=? AND story_id=?',[token.conversationId,token.storyId])
    try{if(progress.goToFirstRow()){sourceId=progress.getString(0);end=progress.getLong(1)}}finally{progress.close()}
    const authorizedActors:number[]=[];const signature=sourceId?await this.sourceSignatureIn(tx,token.storyId,sourceId):''
    for(const reading of readerSources){if(reading.sourceId===sourceId&&signature&&reading.signature===signature&&authorizedActors.indexOf(reading.subjectId)<0){authorizedActors.push(reading.subjectId)}}
    const permitted=(narrator&&god)||authorizedActors.length>0
    const hits=includeOriginal&&permitted&&sourceId&&query.trim()?await this.searchIn(tx,token.storyId,sourceId,query,6,-1):[]
    frame.advance=`生成主体=${actorId===null?'旁白':`人物ID ${actorId}`}；提前原作权限=${permitted?'有获准主体':'未获知'}；上帝玩家=${narrator&&god}；原作读者ID=${JSON.stringify(authorizedActors)}（0是当前玩家工作身份）。此资料只允许上帝玩家及列出的原作读者提前知道；旁白负责区分这些主体，不能让未授权人物因模型看到资料而知道秘密。原作未来仅为原作记载，本分支未必发生，不推进当前事件。\n`
    frame.advance+=formatRagPassages(hits)
    if(!hits.length){frame.advance+='\n本轮无获准命中的提前原作片段；不表示原作没有定义，也不能猜成原作事实。'}
    frame.trace=JSON.stringify({version:'automatic-dual-channel-v1',currentTurnId:currentId,actorId:actorId,narrator:narrator,
      sourceId:sourceId,sourceBoundary:end,authorized:permitted,authorizedActors:authorizedActors,passages:hits,pendingCount:frame.pendingCount,
      pendingChangeCount:frame.pendingChangeCount,pendingSourceCount:frame.pendingSourceCount})
    return frame
  }

  async ensureSource(conversationId:string):Promise<void>{
    const progress=new NovelProgressStore(this.db)
    if(await progress.get(conversationId)!==undefined){return}
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE});let storyId=''
    try{storyId=(await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)).storyId;await tx.commit()}catch(error){await rollbackAuto(tx,error)}
    const sources=await progress.listSources(storyId)
    if(sources.length===1){const sections=await progress.sections(storyId,sources[0].id);if(sections.length){await progress.set(conversationId,sources[0].id,sections[0].start)}}
    else if(sources.length>1){throw new Error('这个故事有多个原作版本，请仅选择一次来源；之后时间线自动跟随剧情')}
  }
}
