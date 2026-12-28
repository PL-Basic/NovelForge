import { relationalStore } from '@kit.ArkData'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { NovelProgress } from '../model/NovelProgress'
import { TimelineAxis, TimelineEvidence, TimelineEventDraft, TimelineEvent, TimelineEdge, TimelineFrame, timelineLayers } from '../model/NarrativeTimeline'
import { EventBoundState, EventStateFrame, NarrativeEventOrder, projectEventStates } from './EventStateProjection'
import { NarrativeEventStateDraft, NarrativeEventStateRecord } from '../model/NarrativeEventState'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'

export async function ensureNarrativeTimelineSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await tx.execute('CREATE TABLE IF NOT EXISTS narrative_timeline_axes (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, story_id TEXT NOT NULL, label TEXT NOT NULL, UNIQUE(conversation_id,label))')
    const evidence = "evidence_kind TEXT NOT NULL, source_id TEXT NOT NULL, chunk_id INTEGER NOT NULL, message_id INTEGER NOT NULL, revision INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, quote TEXT NOT NULL, causal_head INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'active'"
    await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_timeline_events (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, story_id TEXT NOT NULL, axis_id INTEGER NOT NULL, request_key TEXT NOT NULL, title TEXT NOT NULL, ${evidence}, UNIQUE(conversation_id,request_key))`)
    await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_timeline_edges (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, story_id TEXT NOT NULL, axis_id INTEGER NOT NULL, before_id INTEGER NOT NULL, after_id INTEGER NOT NULL, ${evidence})`)
    await tx.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_timeline_active_pair ON narrative_timeline_edges(conversation_id,before_id,after_id) WHERE status=\'active\'')
    await tx.execute("CREATE TABLE IF NOT EXISTS narrative_timeline_cursor (conversation_id TEXT PRIMARY KEY, story_id TEXT NOT NULL, event_id INTEGER NOT NULL, causal_head INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'active')")
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_timeline_events_scope ON narrative_timeline_events(conversation_id,axis_id,status,id)')
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_timeline_edges_scope ON narrative_timeline_edges(conversation_id,axis_id,status,id)')
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_timeline_original_window ON story_chunks(story_id,source_id,start_offset,id)')
    await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_event_states (
      id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, story_id TEXT NOT NULL,
      request_key TEXT NOT NULL, axis_id INTEGER NOT NULL, object_id INTEGER NOT NULL,
      attribute TEXT NOT NULL, value TEXT NOT NULL, start_event_id INTEGER NOT NULL, end_event_id INTEGER,
      ${evidence}, UNIQUE(conversation_id,request_key), CHECK(status IN ('active','needs_review','retracted')))`)
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_event_states_scope ON narrative_event_states(conversation_id,axis_id,object_id,status,id)')
    for (const op of ['INSERT', 'UPDATE', 'DELETE']) {
      const row = op === 'DELETE' ? 'OLD' : 'NEW'
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_${op.toLowerCase()} AFTER ${op} ON narrative_event_states BEGIN UPDATE narrative_branches SET version=version+1 WHERE conversation_id=${row}.conversation_id; END`)
    }
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_immutable BEFORE UPDATE ON narrative_event_states WHEN
      NEW.id!=OLD.id OR NEW.conversation_id!=OLD.conversation_id OR NEW.story_id!=OLD.story_id OR NEW.request_key!=OLD.request_key OR
      NEW.axis_id!=OLD.axis_id OR NEW.object_id!=OLD.object_id OR NEW.attribute!=OLD.attribute OR NEW.value!=OLD.value OR
      NEW.start_event_id!=OLD.start_event_id OR NEW.end_event_id IS NOT OLD.end_event_id OR
      NEW.evidence_kind!=OLD.evidence_kind OR NEW.source_id!=OLD.source_id OR NEW.chunk_id!=OLD.chunk_id OR NEW.message_id!=OLD.message_id OR
      NEW.revision!=OLD.revision OR NEW.start_offset!=OLD.start_offset OR NEW.end_offset!=OLD.end_offset OR NEW.quote!=OLD.quote OR NEW.causal_head!=OLD.causal_head OR
      (NEW.status!=OLD.status AND NOT ((OLD.status='active' AND NEW.status IN ('needs_review','retracted')) OR (OLD.status='needs_review' AND NEW.status='retracted')))
      BEGIN SELECT RAISE(ABORT,'event state evidence immutable'); END`)
    const staleStates = `UPDATE narrative_event_states SET status='needs_review' WHERE status='active' AND conversation_id=OLD.conversation_id AND (message_id=OLD.id OR causal_head>=OLD.id);`
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_message_update AFTER UPDATE OF content,timestamp,is_error ON messages WHEN OLD.content!=NEW.content OR OLD.timestamp!=NEW.timestamp OR OLD.is_error!=NEW.is_error BEGIN ${staleStates} END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_message_delete AFTER DELETE ON messages BEGIN ${staleStates} END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_chunk_delete AFTER DELETE ON story_chunks BEGIN UPDATE narrative_event_states SET status='needs_review' WHERE status='active' AND story_id=OLD.story_id AND chunk_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_object_delete AFTER DELETE ON story_objects BEGIN UPDATE narrative_event_states SET status='needs_review' WHERE status='active' AND story_id=OLD.story_id AND object_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_object_change AFTER UPDATE OF story_id,object_type,is_confirmed ON story_objects WHEN NEW.story_id!=OLD.story_id OR NEW.object_type!=OLD.object_type OR NEW.is_confirmed!=1 BEGIN UPDATE narrative_event_states SET status='needs_review' WHERE status='active' AND story_id=OLD.story_id AND object_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_conversation_delete AFTER DELETE ON conversations BEGIN DELETE FROM narrative_event_states WHERE conversation_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS event_state_conversation_move AFTER UPDATE OF story_id ON conversations WHEN OLD.story_id!=NEW.story_id BEGIN DELETE FROM narrative_event_states WHERE conversation_id=OLD.id; END`)
    const columns = await tx.querySql('PRAGMA table_info(ordinary_context_runs)')
    let hasFrame = false
    try { if (columns.goToFirstRow()) { do { if (columns.getString(1) === 'timeline_json') { hasFrame = true } } while (columns.goToNextRow()) } } finally { columns.close() }
    if (!hasFrame) { await tx.execute("ALTER TABLE ordinary_context_runs ADD COLUMN timeline_json TEXT NOT NULL DEFAULT 'null'") }
    for (const table of ['axes', 'events', 'edges', 'cursor']) {
      for (const op of ['INSERT', 'UPDATE', 'DELETE']) {
        const row = op === 'DELETE' ? 'OLD' : 'NEW'
        await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_${table}_${op.toLowerCase()} AFTER ${op} ON narrative_timeline_${table} BEGIN UPDATE narrative_branches SET version=version+1 WHERE conversation_id=${row}.conversation_id; END`)
      }
    }
    for (const table of ['events', 'edges']) {
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_${table}_retract AFTER UPDATE OF status ON narrative_timeline_${table} WHEN OLD.status='active' AND NEW.status!='active' BEGIN UPDATE narrative_timeline_cursor SET status='retracted' WHERE conversation_id=OLD.conversation_id; END`)
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_${table}_delete_guard AFTER DELETE ON narrative_timeline_${table} BEGIN UPDATE narrative_timeline_cursor SET status='retracted' WHERE conversation_id=OLD.conversation_id; END`)
      const specific = table === 'events' ? 'NEW.title!=OLD.title OR NEW.request_key!=OLD.request_key' : 'NEW.before_id!=OLD.before_id OR NEW.after_id!=OLD.after_id'
      await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_${table}_immutable BEFORE UPDATE ON narrative_timeline_${table} WHEN NEW.id!=OLD.id OR NEW.conversation_id!=OLD.conversation_id OR NEW.story_id!=OLD.story_id OR NEW.axis_id!=OLD.axis_id OR ${specific} OR NEW.evidence_kind!=OLD.evidence_kind OR NEW.source_id!=OLD.source_id OR NEW.chunk_id!=OLD.chunk_id OR NEW.message_id!=OLD.message_id OR NEW.revision!=OLD.revision OR NEW.start_offset!=OLD.start_offset OR NEW.end_offset!=OLD.end_offset OR NEW.quote!=OLD.quote OR NEW.causal_head!=OLD.causal_head BEGIN SELECT RAISE(ABORT,'timeline evidence immutable'); END`)
    }
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_axis_immutable BEFORE UPDATE ON narrative_timeline_axes BEGIN SELECT RAISE(ABORT,'timeline axis immutable'); END`)
    const invalidate = `UPDATE narrative_timeline_events SET status='retracted' WHERE conversation_id=OLD.conversation_id AND (message_id=OLD.id OR causal_head>=OLD.id);
      UPDATE narrative_timeline_edges SET status='retracted' WHERE conversation_id=OLD.conversation_id AND (message_id=OLD.id OR causal_head>=OLD.id);
      UPDATE narrative_timeline_cursor SET status='retracted' WHERE conversation_id=OLD.conversation_id AND causal_head>=OLD.id;`
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_message_update AFTER UPDATE OF content,timestamp,is_error ON messages WHEN OLD.content!=NEW.content OR OLD.timestamp!=NEW.timestamp OR OLD.is_error!=NEW.is_error BEGIN ${invalidate} END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_message_delete AFTER DELETE ON messages BEGIN ${invalidate} END`)
    const clear = `DELETE FROM narrative_timeline_cursor WHERE conversation_id=OLD.id; DELETE FROM narrative_timeline_edges WHERE conversation_id=OLD.id; DELETE FROM narrative_timeline_events WHERE conversation_id=OLD.id; DELETE FROM narrative_timeline_axes WHERE conversation_id=OLD.id;`
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_conversation_delete AFTER DELETE ON conversations BEGIN ${clear} END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_conversation_move AFTER UPDATE OF story_id ON conversations WHEN OLD.story_id!=NEW.story_id BEGIN ${clear} END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS timeline_source_chunk_delete AFTER DELETE ON story_chunks BEGIN
      UPDATE narrative_timeline_events SET status='retracted' WHERE story_id=OLD.story_id AND chunk_id=OLD.id;
      UPDATE narrative_timeline_edges SET status='retracted' WHERE story_id=OLD.story_id AND chunk_id=OLD.id;
      INSERT OR IGNORE INTO narrative_story_versions(story_id,version) VALUES(OLD.story_id,0);
      UPDATE narrative_story_versions SET version=version+1 WHERE story_id=OLD.story_id;
    END`)
    await tx.commit()
  } catch (error) { await rollback(tx, error) }
}

async function rollback(tx: relationalStore.Transaction, error: Object): Promise<void> {
  const message = error instanceof Error ? error.message : String(error)
  try { await tx.rollback() } catch (e) { throw new Error(`${message}；事件事务回滚失败：${String(e)}`) }
  throw new Error(message)
}

/** 明确确认的事件/关系，不按词频、插入次序或原文先后推定时间。 */
export class NarrativeTimelineStore {
  private readonly db: relationalStore.RdbStore
  private readonly memory: NarrativeMemoryStore
  constructor(db: relationalStore.RdbStore) { this.db = db; this.memory = new NarrativeMemoryStore(db) }

  async axes(conversationId: string): Promise<TimelineAxis[]> {
    const rs = await this.db.querySql('SELECT a.id,a.label FROM narrative_timeline_axes a JOIN conversations c ON c.id=a.conversation_id AND c.story_id=a.story_id WHERE a.conversation_id=? AND c.deleted_at=0 ORDER BY a.id', [conversationId])
    const result: TimelineAxis[] = []
    try { if (rs.goToFirstRow()) { do { const a = new TimelineAxis(); a.id = rs.getLong(0); a.label = rs.getString(1); result.push(a) } while (rs.goToNextRow()) } } finally { rs.close() }
    return result
  }

  async createAxis(token: NarrativeBranchToken, label: string): Promise<number> {
    if (!label.trim() || label.trim().length > 80) { throw new Error('请填写不超过80字的时间线名称') }
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token)
      await tx.execute('INSERT OR IGNORE INTO narrative_timeline_axes(conversation_id,story_id,label) VALUES(?,?,?)', [token.conversationId, token.storyId, label.trim()])
      const rs = await tx.querySql('SELECT id FROM narrative_timeline_axes WHERE conversation_id=? AND story_id=? AND label=?', [token.conversationId, token.storyId, label.trim()])
      let id = 0
      try { if (rs.goToFirstRow()) { id = rs.getLong(0) } } finally { rs.close() }
      await tx.commit(); return id
    } catch (error) { await rollback(tx, error); return 0 }
  }

  async saveEvent(token: NarrativeBranchToken, draft: TimelineEventDraft): Promise<number> {
    if (!draft.title.trim() || draft.title.length > 120 || !draft.requestKey.trim() || draft.requestKey.length > 160) { throw new Error('事件名称或保存标识无效') }
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token)
      await this.axis(tx, token, draft.axisId)
      await this.validateEvidence(tx, token, draft.evidence)
      const existing = await tx.querySql('SELECT * FROM narrative_timeline_events WHERE conversation_id=? AND request_key=?', [token.conversationId, draft.requestKey])
      let id = 0
      try {
        if (existing.goToFirstRow()) {
          const event = this.event(existing)
          if (event.status !== 'active' || event.axisId !== draft.axisId || event.title !== draft.title.trim() || JSON.stringify(event.evidence) !== JSON.stringify(draft.evidence)) { throw new Error('重复保存的事件内容不一致，请重新核对') }
          id = event.id
        }
      } finally { existing.close() }
      if (id === 0) {
        const all = await this.eventsIn(tx, token, draft.axisId)
        if (all.length >= 512) { throw new Error('本时间线事件超出当前预算，请分开时间线') }
        const values = this.values(token, draft.evidence)
        values['axis_id'] = draft.axisId; values['title'] = draft.title.trim(); values['request_key'] = draft.requestKey
        id = await tx.insert('narrative_timeline_events', values)
      }
      await tx.commit(); return id
    } catch (error) { await rollback(tx, error); return 0 }
  }

  async events(conversationId: string, axisId: number): Promise<TimelineEvent[]> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx, conversationId)
      await this.axis(tx, token, axisId)
      const result = await this.eventsIn(tx, token, axisId)
      await tx.commit(); return result
    } catch (error) { await rollback(tx, error); return [] }
  }

  async link(token: NarrativeBranchToken, beforeId: number, afterId: number, evidence: TimelineEvidence): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token)
      const before = await this.readEvent(tx, token, beforeId); const after = await this.readEvent(tx, token, afterId)
      if (before.axisId !== after.axisId) { throw new Error('不同时间线不能直接推定先后，请保留各自锚点') }
      await this.validateEvidence(tx, token, before.evidence); await this.validateEvidence(tx, token, after.evidence)
      await this.validateEvidence(tx, token, evidence)
      const edges = await this.edgesIn(tx, token, before.axisId)
      const existing = edges.find((e: TimelineEdge) => e.beforeId === beforeId && e.afterId === afterId)
      if (existing !== undefined && JSON.stringify(existing.evidence) !== JSON.stringify(evidence)) { throw new Error('这条关系已有不同出处，请先撤销再重新确认') }
      if (existing === undefined) {
        const added = new TimelineEdge(); added.beforeId = beforeId; added.afterId = afterId; added.evidence = evidence
        timelineLayers((await this.eventsIn(tx, token, before.axisId)).map((e: TimelineEvent) => e.id), [...edges, added])
        const values = this.values(token, evidence); values['axis_id'] = before.axisId; values['before_id'] = beforeId; values['after_id'] = afterId
        await tx.insert('narrative_timeline_edges', values)
      }
      await tx.commit()
    } catch (error) { await rollback(tx, error) }
  }

  async edges(conversationId: string, axisId: number): Promise<TimelineEdge[]> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try { const token = await this.memory.readToken(tx, conversationId); await this.axis(tx, token, axisId); const result = await this.edgesIn(tx, token, axisId); await tx.commit(); return result }
    catch (error) { await rollback(tx, error); return [] }
  }

  async unlink(token: NarrativeBranchToken, edgeId: number): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token)
      const rs = await tx.querySql("SELECT id FROM narrative_timeline_edges WHERE id=? AND conversation_id=? AND story_id=? AND status='active'", [edgeId, token.conversationId, token.storyId])
      try { if (!rs.goToFirstRow()) { throw new Error('先后关系不存在或不属于本会话') } } finally { rs.close() }
      await tx.execute("UPDATE narrative_timeline_edges SET status='retracted' WHERE id=?", [edgeId]); await tx.commit()
    } catch (error) { await rollback(tx, error) }
  }

  async select(token: NarrativeBranchToken, eventId: number): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token)
      const event = await this.readEvent(tx, token, eventId)
      await this.validateEvidence(tx, token, event.evidence)
      await tx.execute('INSERT OR REPLACE INTO narrative_timeline_cursor(conversation_id,story_id,event_id,causal_head) VALUES(?,?,?,?)', [token.conversationId, token.storyId, eventId, token.headMessageId])
      const progress = await this.readProgress(tx, token)
      if (event.evidence.kind === 'novel' && progress === undefined) { throw new Error('请先设置原文进度，再选择小说事件') }
      await this.compileIn(tx, token, progress)
      await tx.commit()
    } catch (error) { await rollback(tx, error) }
  }

  async clear(token: NarrativeBranchToken): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try { await this.memory.checkToken(tx, token); await tx.execute('DELETE FROM narrative_timeline_cursor WHERE conversation_id=?', [token.conversationId]); await tx.commit() }
    catch (error) { await rollback(tx, error) }
  }

  async retract(token: NarrativeBranchToken, eventId: number): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token); await this.readEvent(tx, token, eventId)
      await tx.execute("UPDATE narrative_timeline_events SET status='retracted' WHERE id=? AND conversation_id=?", [eventId, token.conversationId])
      await tx.execute("UPDATE narrative_timeline_edges SET status='retracted' WHERE conversation_id=? AND (before_id=? OR after_id=?)", [token.conversationId, eventId, eventId])
      // 不静默清空当前锚点；下次编译明确要求重新选择或清除。
      await tx.commit()
    } catch (error) { await rollback(tx, error) }
  }

  /** 普通请求在其快照事务中调用；版本核对和后续record检查共同保护并发。 */
  async compileIn(tx: relationalStore.Transaction, token: NarrativeBranchToken, progress?: NovelProgress): Promise<TimelineFrame | null> {
    const cursor = await tx.querySql('SELECT event_id,status FROM narrative_timeline_cursor WHERE conversation_id=? AND story_id=?', [token.conversationId, token.storyId])
    let id = 0
    try {
      if (!cursor.goToFirstRow()) { return null }
      if (cursor.getString(1) !== 'active') { throw new Error('当前事件因编辑或回退失效，请在事件时间线中重新选择') }
      id = cursor.getLong(0)
    } finally { cursor.close() }
    const current = await this.readEvent(tx, token, id)
    const axis = await this.axis(tx, token, current.axisId)
    const events = await this.eventsIn(tx, token, axis.id)
    const edges = await this.edgesIn(tx, token, axis.id)
    const order = new NarrativeEventOrder(axis.id, events.map((e: TimelineEvent) => e.id), edges)
    const layers = order.layers()
    const ancestors = new Set<number>(events.filter((e: TimelineEvent) => order.relation(e.id, id) === 'before' || e.id === id).map((e: TimelineEvent) => e.id))
    if (ancestors.size > 24) { throw new Error('当前事件前置依据超出24项预算，请先整理事件图；不会静默丢弃') }
    const frame = new TimelineFrame(); frame.axis = axis; frame.current = current
    for (const layer of layers) {
      for (const eventId of layer) {
        if (eventId === id || !ancestors.has(eventId)) { continue }
        const event = events.find((e: TimelineEvent) => e.id === eventId)
        if (event !== undefined) { frame.predecessors.push(event) }
      }
    }
    frame.edges = edges.filter((e: TimelineEdge) => ancestors.has(e.beforeId) && ancestors.has(e.afterId))
    if (progress === undefined && [...frame.predecessors, current].some((event: TimelineEvent) => event.evidence.kind === 'novel')) { throw new Error('小说事件依据需要明确原文进度，不能读取全书替代') }
    const verifiedSources = new Set<string>()
    for (const event of [...frame.predecessors, current]) { await this.validateEvidence(tx, token, event.evidence, progress, verifiedSources) }
    for (const edge of frame.edges) { await this.validateEvidence(tx, token, edge.evidence, progress, verifiedSources) }
    frame.context = `BEGIN_EVENT_ANCHOR\n时间线身份=${axis.id}；名称=${JSON.stringify(axis.label)}；当前事件=${id}。这是经确认的事件锚点，不从章节、消息日期换算成天数。当前事件的引用证明背景，人物是否知情仍须独立授权；不要将整个引文所有动作当作当前已发生。\n`
    for (const event of [...frame.predecessors, current]) {
      frame.context += `事件=${event.id}；标签=${event.id === id ? '当前锚点' : '已确认先于当前锚点'}；名称=${JSON.stringify(event.title)}；依据=${JSON.stringify(event.evidence)}\n`
    }
    frame.context += `明确先于关系=${JSON.stringify(frame.edges.map((e: TimelineEdge): string => `${e.beforeId}->${e.afterId}`))}。没有关系路径的事件相对先后未知；上面的展示次序不是额外的时间关系。事件锚点不是能力/形态变化的自动确认，也不授予其他人物全部记忆。\nEND_EVENT_ANCHOR`
    if (frame.context.length > 16000) { throw new Error('事件依据超出上下文预算，请缩小证据；不会截断出处') }
    return frame
  }

  async frame(conversationId: string, progress?: NovelProgress): Promise<TimelineFrame | null> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx, conversationId)
      const saved = await this.readProgress(tx, token)
      if (progress !== undefined && JSON.stringify(progress) !== JSON.stringify(saved)) { throw new Error('原文进度已变化，请重新加载事件依据') }
      const result = await this.compileIn(tx, token, saved); await tx.commit(); return result
    }
    catch (error) { await rollback(tx, error); return null }
  }

  /** 分页原文证据窗口，UI只读取已选章节，不一次加载全书。 */
  async sourceWindow(progress: NovelProgress, afterStart: number = -1, afterId: number = 0): Promise<TimelineEvidence[]> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
    const token = await this.memory.readToken(tx, progress.conversationId)
    const saved = await this.readProgress(tx, token)
    if (JSON.stringify(progress) !== JSON.stringify(saved)) { throw new Error('原文进度已变化，请重新加载片段') }
    const rs = await tx.querySql(`SELECT id,start_offset,end_offset,text FROM story_chunks WHERE story_id=? AND source_id=? AND start_offset>=? AND end_offset<=? AND (start_offset>? OR (start_offset=? AND id>?)) ORDER BY start_offset,id LIMIT 16`,
      [progress.storyId, progress.sourceId, progress.start, progress.end, afterStart, afterStart, afterId])
    const result: TimelineEvidence[] = []
    try { if (rs.goToFirstRow()) { do { const e = new TimelineEvidence(); e.sourceId = progress.sourceId; e.chunkId = rs.getLong(0); e.start = rs.getLong(1); e.end = rs.getLong(2); e.quote = rs.getString(3); result.push(e) } while (rs.goToNextRow()) } } finally { rs.close() }
    await tx.commit(); return result
    } catch (error) { await rollback(tx, error); return [] }
  }

  private async validateEvidence(tx: relationalStore.Transaction, token: NarrativeBranchToken, e: TimelineEvidence, progress?: NovelProgress, verifiedSources?: Set<string>): Promise<void> {
    if (!Number.isSafeInteger(e.start) || !Number.isSafeInteger(e.end) || e.start < 0 || e.end <= e.start || !e.quote || e.quote.length > 4000 || e.end - e.start !== e.quote.length) { throw new Error('事件证据范围无效') }
    let text = ''; let offset = 0
    if (e.kind === 'novel') {
      if (!Number.isSafeInteger(e.chunkId) || e.chunkId <= 0 || !e.sourceId || e.messageId !== 0 || e.revision !== 0) { throw new Error('小说证据身份无效') }
      if (progress !== undefined && (progress.storyId !== token.storyId || progress.conversationId !== token.conversationId || e.sourceId !== progress.sourceId || e.end > progress.end)) { throw new Error('事件依据超出当前原文进度或来自其他来源') }
      // 仅在同一个编译事务内复用完整性结果；每条精确引文仍单独核对。
      if (verifiedSources === undefined || !verifiedSources.has(e.sourceId)) {
      const blocks = await tx.querySql('SELECT block_index,start_offset,end_offset,is_complete FROM import_evidence_blocks WHERE story_id=? AND source_id=? ORDER BY block_index', [token.storyId, e.sourceId])
      let expected = 0; let covered = 0
      try {
        if (!blocks.goToFirstRow()) { throw new Error('原文事件的来源分块缺失') }
        do {
          if (blocks.getLong(0) !== expected || blocks.getLong(1) < 0 || blocks.getLong(1) > covered || blocks.getLong(2) < covered || blocks.getLong(3) !== 1) { throw new Error('原文事件的来源分块未完整确认') }
          expected++; covered = blocks.getLong(2)
        } while (blocks.goToNextRow())
      } finally { blocks.close() }
      verifiedSources?.add(e.sourceId)
      }
      const rs = await tx.querySql(`SELECT c.text,c.start_offset FROM story_chunks c WHERE c.id=? AND c.story_id=? AND c.source_id=? AND EXISTS(SELECT 1 FROM rag_import_versions v WHERE v.story_id=c.story_id AND v.source_id=c.source_id AND v.version>=3) AND EXISTS(SELECT 1 FROM import_evidence_blocks b WHERE b.story_id=c.story_id AND b.source_id=c.source_id AND b.is_complete=1 AND b.start_offset<=? AND b.end_offset>=?)`, [e.chunkId, token.storyId, e.sourceId, e.start, e.end])
      try { if (!rs.goToFirstRow()) { throw new Error('小说事件来源已失效或未完成') }; text = rs.getString(0); offset = rs.getLong(1) } finally { rs.close() }
    } else if (e.kind === 'user') {
      if (!Number.isSafeInteger(e.messageId) || e.messageId <= 0 || !Number.isSafeInteger(e.revision) || e.revision <= 0 || e.chunkId !== 0 || e.sourceId !== '') { throw new Error('用户证据身份无效') }
      const rs = await tx.querySql(`SELECT m.content FROM messages m JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id WHERE m.id=? AND m.conversation_id=? AND m.role='user' AND m.is_error=0 AND v.revision=? AND v.is_current=1`, [e.messageId, token.conversationId, e.revision])
      try { if (!rs.goToFirstRow()) { throw new Error('用户事件依据已编辑、删除或不属于本会话') }; text = rs.getString(0) } finally { rs.close() }
    } else { throw new Error('事件证据只接受小说原文或本会话用户消息') }
    if (e.start < offset || e.end > offset + text.length || text.substring(e.start - offset, e.end - offset) !== e.quote) { throw new Error('事件依据与原文不一致') }
  }

  private async readProgress(tx: relationalStore.Transaction, token: NarrativeBranchToken): Promise<NovelProgress | undefined> {
    const rs = await tx.querySql('SELECT * FROM conversation_source_progress WHERE conversation_id=? AND story_id=?', [token.conversationId, token.storyId])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const p = new NovelProgress(); p.id = rs.getLong(rs.getColumnIndex('id')); p.conversationId = token.conversationId; p.storyId = token.storyId
      p.sourceId = rs.getString(rs.getColumnIndex('source_id')); p.start = rs.getLong(rs.getColumnIndex('section_start')); p.end = rs.getLong(rs.getColumnIndex('allowed_end')); p.title = rs.getString(rs.getColumnIndex('title')); return p
    } finally { rs.close() }
  }

  private async axis(tx: relationalStore.Transaction, token: NarrativeBranchToken, id: number): Promise<TimelineAxis> {
    const rs = await tx.querySql('SELECT id,label FROM narrative_timeline_axes WHERE id=? AND conversation_id=? AND story_id=?', [id, token.conversationId, token.storyId])
    try { if (!rs.goToFirstRow()) { throw new Error('时间线不属于当前会话') }; const a = new TimelineAxis(); a.id = rs.getLong(0); a.label = rs.getString(1); return a } finally { rs.close() }
  }
  private async readEvent(tx: relationalStore.Transaction, token: NarrativeBranchToken, id: number): Promise<TimelineEvent> {
    const rs = await tx.querySql("SELECT * FROM narrative_timeline_events WHERE id=? AND conversation_id=? AND story_id=? AND status='active'", [id, token.conversationId, token.storyId])
    try { if (!rs.goToFirstRow()) { throw new Error('事件不存在或已失效，请重新选择当前事件') }; return this.event(rs) } finally { rs.close() }
  }
  private async eventsIn(tx: relationalStore.Transaction, token: NarrativeBranchToken, axisId: number): Promise<TimelineEvent[]> {
    const rs = await tx.querySql("SELECT * FROM narrative_timeline_events WHERE conversation_id=? AND story_id=? AND axis_id=? AND status='active' ORDER BY id LIMIT 513", [token.conversationId, token.storyId, axisId])
    const result: TimelineEvent[] = []
    try { if (rs.goToFirstRow()) { do { result.push(this.event(rs)) } while (rs.goToNextRow()) } } finally { rs.close() }
    if (result.length > 512) { throw new Error('事件图超过预算，不能截断编译') }; return result
  }
  private async edgesIn(tx: relationalStore.Transaction, token: NarrativeBranchToken, axisId: number): Promise<TimelineEdge[]> {
    const rs = await tx.querySql(`SELECT e.* FROM narrative_timeline_edges e JOIN narrative_timeline_events a ON a.id=e.before_id AND a.conversation_id=e.conversation_id AND a.axis_id=e.axis_id AND a.status='active' JOIN narrative_timeline_events b ON b.id=e.after_id AND b.conversation_id=e.conversation_id AND b.axis_id=e.axis_id AND b.status='active' WHERE e.conversation_id=? AND e.story_id=? AND e.axis_id=? AND e.status='active' ORDER BY e.id LIMIT 2049`, [token.conversationId, token.storyId, axisId])
    const result: TimelineEdge[] = []
    try { if (rs.goToFirstRow()) { do { const e = new TimelineEdge(); e.id = rs.getLong(rs.getColumnIndex('id')); e.beforeId = rs.getLong(rs.getColumnIndex('before_id')); e.afterId = rs.getLong(rs.getColumnIndex('after_id')); e.evidence = this.evidence(rs); result.push(e) } while (rs.goToNextRow()) } } finally { rs.close() }
    if (result.length > 2048) { throw new Error('事件关系超过预算，不能截断编译') }; return result
  }
  private event(rs: relationalStore.ResultSet): TimelineEvent {
    const e = new TimelineEvent(); e.id = rs.getLong(rs.getColumnIndex('id')); e.axisId = rs.getLong(rs.getColumnIndex('axis_id'))
    e.title = rs.getString(rs.getColumnIndex('title')); e.requestKey = rs.getString(rs.getColumnIndex('request_key')); e.status = rs.getString(rs.getColumnIndex('status')); e.evidence = this.evidence(rs); return e
  }
  private evidence(rs: relationalStore.ResultSet): TimelineEvidence {
    const e = new TimelineEvidence(); e.kind = rs.getString(rs.getColumnIndex('evidence_kind')) as 'novel' | 'user'; e.sourceId = rs.getString(rs.getColumnIndex('source_id')); e.chunkId = rs.getLong(rs.getColumnIndex('chunk_id'))
    e.messageId = rs.getLong(rs.getColumnIndex('message_id')); e.revision = rs.getLong(rs.getColumnIndex('revision')); e.start = rs.getLong(rs.getColumnIndex('start_offset')); e.end = rs.getLong(rs.getColumnIndex('end_offset')); e.quote = rs.getString(rs.getColumnIndex('quote')); return e
  }
  private values(token: NarrativeBranchToken, e: TimelineEvidence): relationalStore.ValuesBucket {
    return { conversation_id: token.conversationId, story_id: token.storyId, evidence_kind: e.kind, source_id: e.sourceId, chunk_id: e.chunkId, message_id: e.messageId, revision: e.revision, start_offset: e.start, end_offset: e.end, quote: e.quote, causal_head: token.headMessageId }
  }

  /** 仅供明确确认/管理工具调用；机器候选不能直接升级为世界事实。 */
  async saveState(token: NarrativeBranchToken, draft: NarrativeEventStateDraft): Promise<number> {
    if (!draft.requestKey.trim() || draft.requestKey.length > 160 || draft.requestKey !== draft.requestKey.trim()) { throw new Error('状态保存标识无效') }
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx, token)
      await this.stateObject(tx, token, draft.objectId)
      const start = await this.readEvent(tx, token, draft.startEventId)
      if (start.axisId !== draft.axisId) { throw new Error('状态起始事件不属于所选时间轴') }
      await this.validateEvidence(tx, token, start.evidence)
      if (draft.endEventId !== null) {
        const end = await this.readEvent(tx, token, draft.endEventId)
        if (end.axisId !== draft.axisId) { throw new Error('状态结束事件不属于所选时间轴') }
        await this.validateEvidence(tx, token, end.evidence)
      }
      const order = new NarrativeEventOrder(draft.axisId, (await this.eventsIn(tx,token,draft.axisId)).map((item: TimelineEvent) => item.id), await this.edgesIn(tx,token,draft.axisId))
      projectEventStates(order, draft.startEventId, [this.boundState(draft, 1)])
      await this.validateEvidence(tx, token, draft.evidence)
      const existing = await tx.querySql('SELECT * FROM narrative_event_states WHERE conversation_id=? AND request_key=?', [token.conversationId, draft.requestKey])
      let id = 0
      try {
        if (existing.goToFirstRow()) {
          const saved = this.stateRow(existing)
          if (saved.status !== 'active' || this.stateSignature(saved) !== this.stateSignature(draft)) { throw new Error('状态保存标识已有不同或失效内容，请重新确认') }
          id = saved.id
        }
      } finally { existing.close() }
      if (id === 0) {
        const values = this.values(token, draft.evidence)
        values['request_key'] = draft.requestKey; values['axis_id'] = draft.axisId; values['object_id'] = draft.objectId
        values['attribute'] = draft.attribute; values['value'] = draft.value; values['start_event_id'] = draft.startEventId; values['end_event_id'] = draft.endEventId
        id = await tx.insert('narrative_event_states', values)
      }
      await tx.commit(); return id
    } catch (error) { await rollback(tx, error); return 0 }
  }

  /** 管理分页包含待核对/撤销记录，以便审阅来源；不代表向角色授予访问。 */
  async states(conversationId: string, axisId: number, beforeId: number = 0): Promise<NarrativeEventStateRecord[]> {
    if (!Number.isSafeInteger(beforeId) || beforeId < 0) { throw new Error('状态分页位置无效') }
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx,conversationId); await this.axis(tx,token,axisId)
      const rs = await tx.querySql('SELECT * FROM narrative_event_states WHERE conversation_id=? AND story_id=? AND axis_id=? AND (?=0 OR id<?) ORDER BY id DESC LIMIT 64', [conversationId,token.storyId,axisId,beforeId,beforeId])
      const records: NarrativeEventStateRecord[] = []
      try { if (rs.goToFirstRow()) { do { records.push(this.stateRow(rs)) } while (rs.goToNextRow()) } } finally { rs.close() }
      await tx.commit(); return records
    } catch (error) { await rollback(tx,error); return [] }
  }

  async retractState(token: NarrativeBranchToken, id: number): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.memory.checkToken(tx,token)
      const count = await tx.update({ status: 'retracted' }, new relationalStore.RdbPredicates('narrative_event_states').equalTo('id',id).equalTo('conversation_id',token.conversationId).equalTo('story_id',token.storyId).notEqualTo('status','retracted'))
      if (count !== 1) { throw new Error('状态已撤销或不属于本会话') }
      await tx.commit()
    } catch (error) { await rollback(tx,error) }
  }

  /** 管理/核对投影。尚未接生成递送，调用方仍须另外核对角色/叙述权限。 */
  async projectStates(conversationId: string, objectIds: number[]): Promise<EventStateFrame> {
    if (objectIds.length === 0 || objectIds.length > 16 || new Set(objectIds).size !== objectIds.length || objectIds.some((id: number) => !Number.isSafeInteger(id) || id <= 0)) { throw new Error('请选择1～16个独立对象') }
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx,conversationId)
      const frame = await this.compileIn(tx,token,await this.readProgress(tx,token))
      if (frame === null) { throw new Error('请先确认当前事件') }
      for (const id of objectIds) { await this.stateObject(tx,token,id) }
      const rs = await tx.querySql(`SELECT * FROM narrative_event_states WHERE conversation_id=? AND story_id=? AND axis_id=? AND status!='retracted' AND object_id IN (${objectIds.map(() => '?').join(',')}) ORDER BY id LIMIT 513`, [conversationId,token.storyId,frame.axis.id,...objectIds])
      const records: NarrativeEventStateRecord[] = []
      try { if (rs.goToFirstRow()) { do { records.push(this.stateRow(rs)) } while (rs.goToNextRow()) } } finally { rs.close() }
      if (records.length > 512) { throw new Error('相关对象状态超出512项预算，请整理；不会截断') }
      const verified = new Set<string>()
      for (const record of records) {
        if (record.status !== 'active') { throw new Error('对象状态依据已失效，请先核对或撤销') }
        await this.validateEvidence(tx,token,record.evidence,undefined,verified)
      }
      const order = new NarrativeEventOrder(frame.axis.id,(await this.eventsIn(tx,token,frame.axis.id)).map((item: TimelineEvent) => item.id),await this.edgesIn(tx,token,frame.axis.id))
      const result = projectEventStates(order,frame.current.id,records.map((item: NarrativeEventStateRecord) => this.boundState(item,item.id)))
      await tx.commit(); return result
    } catch (error) { await rollback(tx,error); return new EventStateFrame() }
  }

  private async stateObject(tx: relationalStore.Transaction, token: NarrativeBranchToken, id: number): Promise<void> {
    if (!Number.isSafeInteger(id) || id <= 0) { throw new Error('对象身份无效') }
    const rs = await tx.querySql(`SELECT id FROM story_objects WHERE id=? AND story_id=? AND is_confirmed=1
      AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities private_owner WHERE private_owner.object_id=story_objects.id AND private_owner.conversation_id!=?)`,[id,token.storyId,token.conversationId])
    try { if (!rs.goToFirstRow()) { throw new Error('对象未确认、不存在或不属于当前故事') } } finally { rs.close() }
  }
  private boundState(draft: NarrativeEventStateDraft, id: number): EventBoundState {
    const result = new EventBoundState(); result.id = id; result.axisId = draft.axisId; result.objectId = draft.objectId
    result.attribute = draft.attribute; result.value = draft.value; result.startEventId = draft.startEventId; result.endEventId = draft.endEventId; result.confirmed = true; return result
  }
  private stateSignature(draft: NarrativeEventStateDraft): string {
    return JSON.stringify([draft.axisId,draft.objectId,draft.attribute,draft.value,draft.startEventId,draft.endEventId,JSON.stringify(draft.evidence)])
  }
  private stateRow(rs: relationalStore.ResultSet): NarrativeEventStateRecord {
    const row = new NarrativeEventStateRecord(); row.id = rs.getLong(rs.getColumnIndex('id')); row.status = rs.getString(rs.getColumnIndex('status'))
    row.requestKey = rs.getString(rs.getColumnIndex('request_key')); row.axisId = rs.getLong(rs.getColumnIndex('axis_id')); row.objectId = rs.getLong(rs.getColumnIndex('object_id'))
    row.attribute = rs.getString(rs.getColumnIndex('attribute')); row.value = rs.getString(rs.getColumnIndex('value')); row.startEventId = rs.getLong(rs.getColumnIndex('start_event_id'))
    const end = rs.getColumnIndex('end_event_id'); row.endEventId = rs.isColumnNull(end) ? null : rs.getLong(end); row.evidence = this.evidence(rs); return row
  }
}
