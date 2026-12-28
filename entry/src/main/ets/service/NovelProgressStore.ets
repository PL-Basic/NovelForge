import { relationalStore } from '@kit.ArkData'
import { LibrarySource, NovelSource, NovelSection, NovelProgress, OrdinaryContextPacket } from '../model/NovelProgress'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'
import { completeImportBlocks } from './ImportEvidenceSchema'
import { ChatMessage } from '../model/ChatMessage'
import { NarrativeTimelineStore } from './NarrativeTimelineStore'
import { AutomaticNarrativeMemory } from './AutomaticNarrativeMemory'
import { ConversationCastStore } from './ConversationCastStore'
import { readOrdinaryHistorySnapshot } from './OrdinaryHistoryContext'
import { WorldbookTurn, WorldTask } from '../model/WorldbookTurn'
import { ordinaryHistoryNotice } from '../model/OrdinaryHistory'
import { RagPassage } from './RagStore'

/** 和创建会话同事务绑定；来源失效时不能留下一个无背景的半成品会话。 */
export async function bindWholeBookIn(tx: relationalStore.Transaction, conversationId: string, storyId: string, sourceId: string): Promise<void> {
  const ready = await tx.querySql(`SELECT v.version FROM rag_import_versions v JOIN stories s ON s.id=v.story_id AND s.deleted_at=0
    WHERE v.story_id=? AND v.source_id=?`, [storyId, sourceId])
  try { if (!ready.goToFirstRow() || ready.getLong(0) < 3) { throw new Error('小说尚未导入完成或已删除，请重新选择世界书') } } finally { ready.close() }
  const blocks = await tx.querySql('SELECT block_index,start_offset,end_offset,is_complete FROM import_evidence_blocks WHERE story_id=? AND source_id=? ORDER BY block_index', [storyId, sourceId])
  let index = 0; let end = 0
  try {
    if (blocks.goToFirstRow()) { do {
      if (blocks.getLong(0) !== index || blocks.getLong(1) < 0 || blocks.getLong(1) > end || blocks.getLong(2) < end || blocks.getLong(3) !== 1) { throw new Error('全书索引不完整，请等待导入完成') }
      index++; end = blocks.getLong(2)
    } while (blocks.goToNextRow()) }
  } finally { blocks.close() }
  if (!index || end <= 0) { throw new Error('世界书没有完整原文') }
  await tx.execute(`INSERT OR REPLACE INTO conversation_source_progress(conversation_id,story_id,source_id,section_start,allowed_end,title,reference_mode)
    VALUES(?,?,?,0,?,'全书背景','worldbook')`, [conversationId, storyId, sourceId, end])
}

/** ConversationStore装配；安装在消息/分支/原文schema之后。 */
export async function ensureNovelProgressSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
  await tx.execute('CREATE TABLE IF NOT EXISTS conversation_source_progress (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL UNIQUE, story_id TEXT NOT NULL, source_id TEXT NOT NULL, section_start INTEGER NOT NULL, allowed_end INTEGER NOT NULL, title TEXT NOT NULL)')
  const progressColumns = await tx.querySql('PRAGMA table_info(conversation_source_progress)')
  let hasMode = false
  try { if (progressColumns.goToFirstRow()) { do { hasMode = hasMode || progressColumns.getString(1) === 'reference_mode' } while (progressColumns.goToNextRow()) } } finally { progressColumns.close() }
  if (!hasMode) { await tx.execute("ALTER TABLE conversation_source_progress ADD COLUMN reference_mode TEXT NOT NULL DEFAULT 'chapter'") }
  await tx.execute("CREATE TABLE IF NOT EXISTS ordinary_context_runs (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, story_id TEXT NOT NULL, branch_version INTEGER NOT NULL, head_message_id INTEGER NOT NULL, input_message_id INTEGER NOT NULL, input_revision INTEGER NOT NULL, progress_id INTEGER NOT NULL DEFAULT 0, source_id TEXT NOT NULL DEFAULT '', section_start INTEGER, allowed_end INTEGER, evidence_version INTEGER NOT NULL, context TEXT NOT NULL, passages_json TEXT NOT NULL, reply_message_id INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)")
  await tx.execute("CREATE TABLE IF NOT EXISTS pending_worldbook_replies (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, run_id INTEGER NOT NULL, story_id TEXT NOT NULL, branch_id TEXT NOT NULL, branch_version INTEGER NOT NULL, head_message_id INTEGER NOT NULL, evidence_version INTEGER NOT NULL, content TEXT NOT NULL, reasoning TEXT NOT NULL DEFAULT '', agent_slot INTEGER NOT NULL DEFAULT -1, agent_name TEXT NOT NULL DEFAULT '', agent_avatar TEXT NOT NULL DEFAULT '', agent_color TEXT NOT NULL DEFAULT '', agent_model TEXT NOT NULL DEFAULT '', reason TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL, UNIQUE(conversation_id, run_id))")
  const columns = await tx.querySql('PRAGMA table_info(ordinary_context_runs)')
  const names: string[] = []
  try { if (columns.goToFirstRow()) { do { names.push(columns.getString(1)) } while (columns.goToNextRow()) } } finally { columns.close() }
  for (const column of ['input_message_id', 'input_revision']) {
    if (names.indexOf(column) < 0) { await tx.execute(`ALTER TABLE ordinary_context_runs ADD COLUMN ${column} INTEGER NOT NULL DEFAULT 0`) }
  }
  if (names.indexOf('timeline_json') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN timeline_json TEXT NOT NULL DEFAULT 'null'") }
  if (names.indexOf('automatic_json') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN automatic_json TEXT NOT NULL DEFAULT 'null'") }
  if (names.indexOf('output_review_json') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN output_review_json TEXT NOT NULL DEFAULT ''") }
  if (names.indexOf('history_json') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN history_json TEXT NOT NULL DEFAULT ''") }
  if (names.indexOf('turn_plan_json') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN turn_plan_json TEXT NOT NULL DEFAULT ''") }
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_ordinary_reply_scope ON ordinary_context_runs(conversation_id,reply_message_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_ordinary_input_scope ON ordinary_context_runs(conversation_id,input_message_id,input_revision)')
  if (names.indexOf('director_epoch') < 0) { await tx.execute('ALTER TABLE ordinary_context_runs ADD COLUMN director_epoch INTEGER NOT NULL DEFAULT 0') }
  if (names.indexOf('director_branch_id') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN director_branch_id TEXT NOT NULL DEFAULT ''") }
  if (names.indexOf('director_cast') < 0) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN director_cast TEXT NOT NULL DEFAULT ''") }
  if (names.indexOf('director_story_time') < 0) { await tx.execute('ALTER TABLE ordinary_context_runs ADD COLUMN director_story_time INTEGER') }
  const conversationColumns=await tx.querySql('PRAGMA table_info(conversations)'); let hasEpoch=false
  try { if(conversationColumns.goToFirstRow()){do{if(conversationColumns.getString(1)==='director_epoch'){hasEpoch=true}}while(conversationColumns.goToNextRow())} } finally {conversationColumns.close()}
  if(!hasEpoch){await tx.execute('ALTER TABLE conversations ADD COLUMN director_epoch INTEGER NOT NULL DEFAULT 0')}
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS worldbook_message_edit AFTER UPDATE OF content,is_error ON messages
    WHEN OLD.content!=NEW.content OR OLD.is_error!=NEW.is_error BEGIN
    UPDATE conversations SET director_epoch=director_epoch+1 WHERE id=OLD.conversation_id; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS worldbook_message_delete AFTER DELETE ON messages BEGIN
    UPDATE conversations SET director_epoch=director_epoch+1 WHERE id=OLD.conversation_id; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS worldbook_setup_edit AFTER UPDATE OF setup,persona_type,persona_name,perspective ON conversations
    WHEN OLD.setup!=NEW.setup OR OLD.persona_type!=NEW.persona_type OR OLD.persona_name!=NEW.persona_name OR OLD.perspective!=NEW.perspective
    BEGIN UPDATE conversations SET director_epoch=director_epoch+1 WHERE id=NEW.id; END`)
  // RagStore已创建隔离表；删除会话消息时精确清理，用户编辑后旧版本的隔离不绑定新正文。
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS prose_block_message_delete AFTER DELETE ON messages BEGIN
    DELETE FROM prose_memory_blocks WHERE message_id=OLD.id AND conversation_id=OLD.conversation_id; END`)
  await tx.execute('DROP TRIGGER IF EXISTS prose_block_message_edit')
  await tx.execute(`CREATE TRIGGER prose_block_message_edit AFTER UPDATE OF content,timestamp,is_error ON messages
    WHEN OLD.content!=NEW.content OR OLD.timestamp!=NEW.timestamp OR OLD.is_error!=NEW.is_error BEGIN
    DELETE FROM prose_memory_blocks WHERE message_id=OLD.id AND conversation_id=OLD.conversation_id AND (OLD.content!=NEW.content OR OLD.is_error!=NEW.is_error);
    UPDATE prose_memory_blocks SET message_timestamp=NEW.timestamp WHERE message_id=OLD.id AND conversation_id=OLD.conversation_id; END`)
  await tx.execute('DROP TRIGGER IF EXISTS novel_rag_update')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_ordinary_context_conversation ON ordinary_context_runs(conversation_id, id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_pending_worldbook_conversation ON pending_worldbook_replies(conversation_id, id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_rag_source_offsets ON rag_passages(story_id, source_key, start_offset, end_offset)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_rag_novel_progress ON rag_passages(story_id, source_kind, conversation_id, start_offset, id)')
  // 修改原文进度与修改消息一样使生成快照失效；REPLACE插入也会递增版本。
  for (const action of ['INSERT', 'UPDATE', 'DELETE']) {
    const row = action === 'DELETE' ? 'OLD' : 'NEW'
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS novel_progress_${action.toLowerCase()} AFTER ${action} ON conversation_source_progress BEGIN
      UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = ${row}.conversation_id;
    END`)
    // 索引重建、导入取消/失效，均不能让旧请求继续落盘。
    const novelCondition = action === 'UPDATE' ? "OLD.source_kind = 'novel' OR NEW.source_kind = 'novel'" : `${row}.source_kind = 'novel'`
    const oldScope = action === 'UPDATE' ? `INSERT OR IGNORE INTO narrative_story_versions(story_id, version) VALUES(OLD.story_id, 0);
      UPDATE narrative_story_versions SET version = version + 1 WHERE story_id = OLD.story_id;` : ''
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS novel_rag_${action.toLowerCase()} AFTER ${action} ON rag_passages WHEN ${novelCondition} BEGIN
      ${oldScope}
      INSERT OR IGNORE INTO narrative_story_versions(story_id, version) VALUES(${row}.story_id, 0);
      UPDATE narrative_story_versions SET version = version + 1 WHERE story_id = ${row}.story_id;
    END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS novel_import_${action.toLowerCase()} AFTER ${action} ON import_evidence_blocks BEGIN
      INSERT OR IGNORE INTO narrative_story_versions(story_id, version) VALUES(${row}.story_id, 0);
      UPDATE narrative_story_versions SET version = version + 1 WHERE story_id = ${row}.story_id;
    END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS novel_complete_${action.toLowerCase()} AFTER ${action} ON rag_import_versions BEGIN
      INSERT OR IGNORE INTO narrative_story_versions(story_id, version) VALUES(${row}.story_id, 0);
      UPDATE narrative_story_versions SET version = version + 1 WHERE story_id = ${row}.story_id;
    END`)
  }
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS novel_progress_owner_guard BEFORE UPDATE ON conversation_source_progress
    WHEN NEW.id != OLD.id OR NEW.conversation_id != OLD.conversation_id OR NEW.story_id != OLD.story_id
    BEGIN SELECT RAISE(ABORT, 'source progress ownership immutable'); END`)
  await tx.commit()
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    try { await tx.rollback() } catch (rollbackError) { throw new Error(`${message}；原文进度迁移回滚失败：${String(rollbackError)}`) }
    throw new Error(message)
  }
}

export class NovelProgressStore {
  private readonly db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }

  async listSources(storyId: string): Promise<NovelSource[]> {
    const rs = await this.db.querySql('SELECT source_id, MAX(end_offset) FROM import_evidence_blocks WHERE story_id = ? GROUP BY source_id ORDER BY source_id', [storyId])
    const sources: NovelSource[] = []
    try {
      if (rs.goToFirstRow()) {
        do { const source = new NovelSource(); source.id = rs.getString(0); source.length = rs.getLong(1); sources.push(source) } while (rs.goToNextRow())
      }
    } finally { rs.close() }
    const ready: NovelSource[] = []
    for (const source of sources) { if (await this.complete(source.id, storyId)) { ready.push(source) } }
    return ready
  }

  /** 以原文为准。旧版可能已删除任务，不能按书名推断归属或丢掉完整原文。 */
  async listLibrarySources(storyId: string = '', includeIncomplete: boolean = false): Promise<LibrarySource[]> {
    const scope = storyId ? 'WHERE b.story_id=?' : ''
    const sql = `WITH sources AS (
      SELECT b.story_id,b.source_id,MAX(b.end_offset) AS size FROM import_evidence_blocks b ${scope} GROUP BY b.story_id,b.source_id
      UNION ALL SELECT t.story_id,t.id,0 FROM novel_import_tasks t WHERE t.status='completed'
        ${storyId ? 'AND t.story_id=?' : ''} AND NOT EXISTS (SELECT 1 FROM import_evidence_blocks b WHERE b.story_id=t.story_id AND b.source_id=t.id)
    ) SELECT b.story_id,b.source_id,b.size,COALESCE(NULLIF(t.file_name,''),s.title),COALESCE(t.status,'')
      FROM sources b JOIN stories s ON s.id=b.story_id AND s.deleted_at=0
      LEFT JOIN novel_import_tasks t ON t.id=b.source_id AND t.story_id=b.story_id
      WHERE t.id IS NULL OR t.status='completed' ORDER BY s.updated_at DESC,b.source_id`
    const rs = await this.db.querySql(sql, storyId ? [storyId, storyId] : [])
    const sources: LibrarySource[] = []
    try {
      if (rs.goToFirstRow()) {
        do {
          const source = new LibrarySource()
          source.storyId = rs.getString(0); source.id = rs.getString(1); source.length = rs.getLong(2)
          source.name = rs.getString(3); source.canRepair = rs.getString(4) === 'completed'
          sources.push(source)
        } while (rs.goToNextRow())
      }
    } finally { rs.close() }
    for (const source of sources) {
      source.ready = source.length > 0 && await this.complete(source.id, source.storyId)
      source.canRepair = !source.ready && source.canRepair
    }
    return sources.filter((source: LibrarySource) => source.ready || includeIncomplete)
  }

  private async complete(sourceId: string, storyId: string): Promise<boolean> {
    const rs = await this.db.querySql('SELECT version FROM rag_import_versions WHERE story_id = ? AND source_id = ?', [storyId, sourceId])
    let ready = false
    try { ready = rs.goToFirstRow() && rs.getLong(0) >= 3 } finally { rs.close() }
    return ready && await completeImportBlocks(this.db, storyId, sourceId)
  }

  /** 使用真实原文偏移识别章节；不把block编号冒充章号。无章标题时选择原文片段。 */
  async sections(storyId: string, sourceId: string): Promise<NovelSection[]> {
    const source = (await this.listSources(storyId)).find((item: NovelSource) => item.id === sourceId)
    if (source === undefined || source.length <= 0) { throw new Error('原文来源未完成或已失效') }
    const headings: NovelSection[] = []
    const seen = new Set<number>()
    let lastStart = -1; let lastId = 0
    // 用索引顺序和keyset分页；避免p×b拼接JOIN在第一行读取时扫描整本书并阻塞UI。
    while (true) {
      const rs = await this.sourcePage(storyId, sourceId, lastStart, lastId, true)
      let count = 0
      try {
        if (rs.goToFirstRow()) {
          do {
            lastId = rs.getLong(0); lastStart = rs.getLong(1); count++
            const heading = /^\s*第[零〇一二三四五六七八九十百千万两\d]+[章回节卷][^\r\n]*/.exec(rs.getString(3))
            if (heading !== null && !seen.has(lastStart)) {
              const section = new NovelSection(); section.start = lastStart; section.title = heading[0].trim().substring(0, 80)
              headings.push(section); seen.add(lastStart)
            }
          } while (rs.goToNextRow())
        }
      } finally { rs.close() }
      if (count < 64) { break }
      await new Promise<void>((resolve) => { setTimeout(resolve, 0) })
    }
    if (headings.length === 0) {
      lastStart = -1; lastId = 0
      let covered = 0
      const result: NovelSection[] = []
      while (true) {
        const rs = await this.sourcePage(storyId, sourceId, lastStart, lastId, false)
        let count = 0
        try {
          if (rs.goToFirstRow()) {
            do {
              lastId = rs.getLong(0); lastStart = rs.getLong(1); count++
              const end = rs.getLong(2)
              if (end > covered) {
                const fragment = new NovelSection(); fragment.start = lastStart; fragment.end = end
                fragment.title = `原文片段 ${result.length + 1}`; result.push(fragment); covered = end
              }
            } while (rs.goToNextRow())
          }
        } finally { rs.close() }
        if (count < 64) { break }
        await new Promise<void>((resolve) => { setTimeout(resolve, 0) })
      }
      return result
    }
    if (headings[0].start > 0) { const beginning = new NovelSection(); beginning.title = '开篇 / 序言'; headings.unshift(beginning) }
    for (let i = 0; i < headings.length; i++) { headings[i].end = i + 1 < headings.length ? headings[i + 1].start : source.length }
    return headings
  }

  private async sourcePage(storyId: string, sourceId: string, start: number, id: number, headingsOnly: boolean): Promise<relationalStore.ResultSet> {
    const headingFilter = headingsOnly ? "AND LTRIM(SUBSTR(p.text, 1, 180), CHAR(32,9,10,13,12288,160,65279)) GLOB '第*'" : ''
    return await this.db.querySql(`SELECT p.id, p.start_offset, p.end_offset, ${headingsOnly ? 'SUBSTR(p.text, 1, 180)' : "''"}
      FROM rag_passages p WHERE p.story_id = ? AND p.source_kind = 'novel' AND p.conversation_id = ''
      AND p.start_offset >= ? AND (p.start_offset > ? OR p.id > ?)
      AND p.source_key IN (SELECT source_id || ':block:' || block_index FROM import_evidence_blocks WHERE story_id = ? AND source_id = ? AND is_complete = 1)
      ${headingFilter} ORDER BY p.start_offset, p.id LIMIT 64`, [storyId, start, start, id, storyId, sourceId])
  }

  async get(conversationId: string): Promise<NovelProgress | undefined> {
    const rs = await this.db.querySql(`SELECT p.id, p.conversation_id, p.story_id, p.source_id, p.section_start, p.allowed_end, p.title, p.reference_mode
      FROM conversation_source_progress p JOIN conversations c ON c.id = p.conversation_id AND c.story_id = p.story_id AND c.deleted_at = 0 WHERE c.id = ?`, [conversationId])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const p = new NovelProgress(); p.id = rs.getLong(0); p.conversationId = rs.getString(1); p.storyId = rs.getString(2)
      p.sourceId = rs.getString(3); p.start = rs.getLong(4); p.end = rs.getLong(5); p.title = rs.getString(6); p.wholeBook = rs.getString(7) === 'worldbook'; return p
    } finally { rs.close() }
  }

  async set(conversationId: string, sourceId: string, sectionStart: number): Promise<void> {
    const baseline = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    const memory = new NarrativeMemoryStore(this.db)
    const packet = new OrdinaryContextPacket()
    try {
      packet.token = await memory.readToken(baseline, conversationId)
      packet.token.evidenceVersion = await memory.evidenceVersion(baseline, packet.token.storyId)
      await baseline.commit()
    } catch (error) { await this.fail(baseline, error) }
    const storyId = packet.token.storyId
    const section = (await this.sections(storyId, sourceId)).find((item: NovelSection) => item.start === sectionStart)
    if (section === undefined) { throw new Error('请选择有效的章节或原文片段') }
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await memory.checkToken(tx, packet.token)
      const current = await tx.querySql('SELECT id FROM conversations WHERE id = ? AND story_id = ? AND deleted_at = 0', [conversationId, storyId])
      try { if (!current.goToFirstRow()) { throw new Error('会话归属已变化，请重新选择') } } finally { current.close() }
      await tx.execute('INSERT OR REPLACE INTO conversation_source_progress(conversation_id, story_id, source_id, section_start, allowed_end, title) VALUES (?, ?, ?, ?, ?, ?)',
        [conversationId, storyId, sourceId, section.start, section.end, section.title])
      await tx.commit()
    } catch (error) { await this.fail(tx, error) }
  }

  /** 全书仅作可检索背景，不把结局当作当前场景。 */
  async setWholeBook(conversationId: string, sourceId: string): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await new NarrativeMemoryStore(this.db).readToken(tx, conversationId)
      await bindWholeBookIn(tx, conversationId, token.storyId, sourceId)
      await tx.commit()
    } catch (error) { await this.fail(tx, error) }
  }

  async capture(conversationId: string, userMessage: string): Promise<OrdinaryContextPacket> {
    const packet = new OrdinaryContextPacket()
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const memory = new NarrativeMemoryStore(this.db)
      packet.token = await memory.readToken(tx, conversationId)
      packet.token.evidenceVersion = await memory.evidenceVersion(tx, packet.token.storyId)
      packet.castContext = await new ConversationCastStore(this.db).contextIn(tx, conversationId)
      const config = await tx.querySql('SELECT setup, perspective, opening, director_epoch FROM conversations WHERE id = ? AND deleted_at = 0', [conversationId])
      try {
        if (!config.goToFirstRow()) { throw new Error('会话配置不可用') }
        packet.setup = config.getString(0)
        const perspective = config.getString(1); packet.perspective = perspective === 'first' ? 'first' : perspective === 'second' ? 'second' : 'third'
        // 旧存档保留原始字段供记忆来源校验，生成时不再绑定玩家身份。
        packet.opening = config.getString(2)
        packet.directorEpoch = config.getLong(3)
      } finally { config.close() }
      const input = await tx.querySql(`SELECT m.id, m.content, v.revision FROM messages m JOIN narrative_message_versions v ON v.message_id = m.id AND v.conversation_id = m.conversation_id AND v.is_current = 1
        WHERE m.conversation_id = ? AND m.role = 'user' AND m.is_error = 0 ORDER BY m.id DESC LIMIT 1`, [conversationId])
      try {
        if (!input.goToFirstRow() || input.getString(1).trim() !== userMessage.trim()) { throw new Error('检索输入与当前用户消息不一致，请重试') }
        packet.inputMessageId = input.getLong(0); packet.inputRevision = input.getLong(2)
      } finally { input.close() }
      const history = await readOrdinaryHistorySnapshot(tx, conversationId)
      packet.history = history.messages
      packet.historyVersions = history.versions
      await tx.commit()
    } catch (error) { await this.fail(tx, error) }
    packet.progress = await this.get(conversationId)
    const count = await this.db.querySql("SELECT COUNT(*) FROM rag_passages WHERE story_id = ? AND source_kind = 'novel'", [packet.token.storyId])
    let hasNovel = false
    try { hasNovel = count.goToFirstRow() && count.getLong(0) > 0 } finally { count.close() }
    const blocks = await this.db.querySql('SELECT COUNT(*) FROM import_evidence_blocks WHERE story_id = ?', [packet.token.storyId])
    try { hasNovel = hasNovel || (blocks.goToFirstRow() && blocks.getLong(0) > 0) } finally { blocks.close() }
    const chunks = await this.db.querySql('SELECT COUNT(*) FROM story_chunks WHERE story_id = ?', [packet.token.storyId])
    try { hasNovel = hasNovel || (chunks.goToFirstRow() && chunks.getLong(0) > 0) } finally { chunks.close() }
    if (hasNovel && packet.progress === undefined) { throw new Error('请先在 AI 配置 → 原文进度中选择起始章节，避免混入全书后期资料') }
    if (packet.progress !== undefined && !await this.complete(packet.progress.sourceId, packet.token.storyId)) { throw new Error('所选原文索引未完成或已失效，请核对导入记录') }
    const frameTx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await new NarrativeMemoryStore(this.db).checkToken(frameTx, packet.token)
      packet.timeline = await new NarrativeTimelineStore(this.db).compileIn(frameTx, packet.token, packet.progress)
      packet.memoryQuery = userMessage
      packet.automatic = await new AutomaticNarrativeMemory(this.db).compileIn(frameTx, packet.token, userMessage, null, true, true, false, true)
      // 只恢复未被后续编辑触及的历史前缀。消息回退可跨 epoch；配置变化、前缀编辑与删除仍使其失效。
      const previous=await frameTx.querySql(`SELECT r.turn_plan_json,r.input_message_id,r.reply_message_id,r.passages_json FROM ordinary_context_runs r
        JOIN messages reply ON reply.id=r.reply_message_id AND reply.conversation_id=r.conversation_id AND reply.is_error=0
        JOIN narrative_message_versions v ON v.message_id=r.input_message_id AND v.conversation_id=r.conversation_id AND v.revision=r.input_revision AND v.is_current=1
        WHERE r.conversation_id=? AND r.reply_message_id < ? AND r.director_branch_id=? AND r.director_cast=?
        AND r.source_id=? AND r.progress_id=? AND r.evidence_version=? AND r.turn_plan_json!=''
        AND NOT EXISTS(SELECT 1 FROM narrative_events e WHERE e.conversation_id=r.conversation_id AND e.version>r.branch_version
          AND ((e.action IN('edit','retract') AND e.message_id<=r.reply_message_id) OR e.action IN('configure','move','hide','restore')))
        AND (r.director_epoch=? OR EXISTS(SELECT 1 FROM narrative_events e WHERE e.conversation_id=r.conversation_id
          AND e.version>r.branch_version AND e.action IN('edit','retract')))
        ORDER BY r.reply_message_id DESC,r.id DESC LIMIT 24`,[conversationId,packet.inputMessageId,packet.token.branchId,packet.castContext,packet.progress?.sourceId ?? '',packet.progress?.id ?? 0,packet.token.evidenceVersion ?? -1,packet.directorEpoch])
      try {if(previous.goToFirstRow()){do{
        const turn=JSON.parse(previous.getString(0)) as WorldbookTurn
        if(packet.previousWorldTurn===null){packet.previousWorldTurn=turn}
        if(packet.previousWorldSourceAnchor===undefined && (turn.task==='story' || turn.task==='auto') && turn.version==='worldbook-select-v1'){
          const originals=JSON.parse(previous.getString(3)) as RagPassage[]
          packet.previousWorldSourceAnchor=turn.passageIds.map((id)=>originals.find((item)=>item.id===id && item.sourceKind==='novel')).find((item)=>item!==undefined)
        }
        packet.worldTasks.push({messageId:previous.getLong(1),task:turn.task as WorldTask},{messageId:previous.getLong(2),task:turn.task as WorldTask})
      }while(previous.goToNextRow())}}finally{previous.close()}
      await frameTx.commit()
    } catch (error) { await this.fail(frameTx, error) }
    return packet
  }

  async record(packet: OrdinaryContextPacket, passagesJson: string): Promise<void> {
    // Capture caller data before the first asynchronous boundary.
    const snapshot = JSON.parse(JSON.stringify(packet)) as OrdinaryContextPacket
    const selected=JSON.parse(passagesJson) as RagPassage[]
    const runId = await this.recordSnapshot(snapshot, passagesJson)
    packet.runId = runId
    packet.selectedPassages=selected
  }

  private async recordSnapshot(packet: OrdinaryContextPacket, passagesJson: string): Promise<number> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await new NarrativeMemoryStore(this.db).checkToken(tx, packet.token)
      const history = await readOrdinaryHistorySnapshot(tx, packet.token.conversationId)
      if (JSON.stringify(history.messages) !== JSON.stringify(packet.history) ||
        JSON.stringify(history.versions) !== JSON.stringify(packet.historyVersions)) { throw new Error('近期正文递送快照已变化或不匹配') }
      const notice = ordinaryHistoryNotice(history.versions)
      if (packet.worldTurn===null && notice.length > 0 && !packet.context.includes(notice)) { throw new Error('实际递送资料缺少近期正文核验状态') }
      const input = await tx.querySql(`SELECT v.message_id FROM narrative_message_versions v JOIN messages m ON m.id = v.message_id AND m.conversation_id = v.conversation_id
        JOIN conversations c ON c.id=v.conversation_id
        WHERE v.conversation_id = ? AND v.message_id = ? AND v.revision = ? AND v.is_current = 1 AND m.role = 'user' AND m.is_error = 0
        AND (?=0 OR c.director_epoch=?)`,
        [packet.token.conversationId, packet.inputMessageId, packet.inputRevision,packet.worldTurn===null ? 0 : 1,packet.directorEpoch])
      try { if (!input.goToFirstRow()) { throw new Error('原文递送输入版本不一致') } } finally { input.close() }
      const p = packet.progress
      if (p !== undefined) {
        const saved = await tx.querySql(`SELECT id FROM conversation_source_progress WHERE id = ? AND conversation_id = ? AND story_id = ? AND source_id = ? AND section_start = ? AND allowed_end = ? AND title = ? AND reference_mode = ?`,
          [p.id, packet.token.conversationId, packet.token.storyId, p.sourceId, p.start, p.end, p.title, p.wholeBook ? 'worldbook' : 'chapter'])
        try { if (!saved.goToFirstRow()) { throw new Error('原文进度快照已变化或不匹配') } } finally { saved.close() }
      }
      const timeline = await new NarrativeTimelineStore(this.db).compileIn(tx, packet.token, p)
      if (JSON.stringify(timeline) !== JSON.stringify(packet.timeline)) { throw new Error('事件锚点与数据库编译快照不一致') }
      if (packet.worldTurn===null && timeline !== null && !packet.context.includes(timeline.context)) { throw new Error('实际递送资料缺少已确认的事件依据') }
      const automatic = await new AutomaticNarrativeMemory(this.db).compileIn(tx, packet.token, packet.memoryQuery, null, true, true, false, true)
      const cast = await new ConversationCastStore(this.db).contextIn(tx, packet.token.conversationId)
      if (cast !== packet.castContext || ((packet.worldTurn===null || packet.worldTurn.task==='story' || packet.worldTurn.task==='auto') && cast.length > 0 && !packet.context.includes(cast))) { throw new Error('人物卡递送与当前关联不一致') }
      if (JSON.stringify(automatic) !== JSON.stringify(packet.automatic) || (packet.worldTurn===null &&
        (!packet.context.includes(automatic.current) || !packet.context.includes(automatic.advance)))) {
        throw new Error('双通道实际递送与自动记忆快照不一致')
      }
      const id = await tx.insert('ordinary_context_runs', {
        conversation_id: packet.token.conversationId, story_id: packet.token.storyId, branch_version: packet.token.version,
        head_message_id: packet.token.headMessageId, progress_id: p?.id ?? 0, source_id: p?.sourceId ?? '',
        input_message_id: packet.inputMessageId, input_revision: packet.inputRevision,
        section_start: p?.start ?? null, allowed_end: p?.end ?? null, evidence_version: packet.token.evidenceVersion,
        context: packet.context, passages_json: passagesJson, timeline_json: JSON.stringify(packet.timeline), automatic_json: JSON.stringify(packet.automatic),
        history_json: JSON.stringify(history), created_at: Date.now()
        , turn_plan_json: packet.worldTurn === null ? '' : JSON.stringify(packet.worldTurn), director_epoch: packet.directorEpoch, director_branch_id: packet.token.branchId,
        director_cast: packet.castContext, director_story_time: packet.token.storyTime
      })
      await tx.commit(); return id
    } catch (error) { return this.fail(tx, error) }
  }

  private async fail(tx: relationalStore.Transaction, error: Object): Promise<never> {
    const message = error instanceof Error ? error.message : String(error)
    try { await tx.rollback() } catch (rollbackError) { throw new Error(`${message}；回滚失败：${String(rollbackError)}`) }
    throw new Error(message)
  }
}
