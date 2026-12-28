import { relationalStore } from '@kit.ArkData'

/** 必须在 NarrativeMemorySchema 的迁移事务内执行。 */
export async function ensureNarrativeSceneSchema(tx: relationalStore.Transaction): Promise<void> {
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_scenes (
    id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, request_key TEXT NOT NULL,
    version INTEGER NOT NULL, story_time INTEGER, location_id INTEGER, user_id INTEGER, focus_id INTEGER,
    pending_action TEXT NOT NULL, source_message_id INTEGER, source_revision INTEGER, causal_head INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'active', UNIQUE(conversation_id, request_key))`)
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_scene_actors (
    scene_id INTEGER NOT NULL, object_id INTEGER NOT NULL, slot_index INTEGER NOT NULL DEFAULT -1,
    PRIMARY KEY(scene_id, object_id))`)
  await tx.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_scene_slots ON narrative_scene_actors(scene_id, slot_index) WHERE slot_index >= 0')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_knowledge (
    id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, request_key TEXT NOT NULL,
    fact_id INTEGER NOT NULL, knower_id INTEGER NOT NULL, acquired_at INTEGER, mode TEXT NOT NULL,
    source_message_id INTEGER NOT NULL, source_revision INTEGER NOT NULL, evidence_start INTEGER NOT NULL,
    evidence_end INTEGER NOT NULL, quote TEXT NOT NULL, causal_head INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'active', UNIQUE(conversation_id, request_key))`)
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_message_audience (
    conversation_id TEXT NOT NULL, message_id INTEGER NOT NULL, revision INTEGER NOT NULL,
    knower_id INTEGER NOT NULL, causal_head INTEGER NOT NULL, acquired_at INTEGER, status TEXT NOT NULL DEFAULT 'active',
    PRIMARY KEY(message_id, revision, knower_id))`)
  const columns = await tx.querySql('PRAGMA table_info(narrative_message_audience)')
  let hasAcquired = false
  try { if (columns.goToFirstRow()) { do { if (columns.getString(1) === 'acquired_at') { hasAcquired = true } } while (columns.goToNextRow()) } } finally { columns.close() }
  if (!hasAcquired) { await tx.execute('ALTER TABLE narrative_message_audience ADD COLUMN acquired_at INTEGER') }
  await tx.execute('CREATE TABLE IF NOT EXISTS narrative_story_versions (story_id TEXT PRIMARY KEY, version INTEGER NOT NULL DEFAULT 0)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_scene_conversation ON narrative_scenes(conversation_id, status, version)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_message_audience_conversation ON narrative_message_audience(conversation_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_knowledge_fact ON narrative_knowledge(fact_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_knowledge_actor ON narrative_knowledge(conversation_id, knower_id, status, fact_id)')
  await tx.execute(`CREATE TABLE IF NOT EXISTS narrative_context_runs (id INTEGER PRIMARY KEY AUTOINCREMENT,
    conversation_id TEXT NOT NULL, branch_version INTEGER NOT NULL, scene_id INTEGER NOT NULL, actor_id INTEGER,
    fact_ids TEXT NOT NULL, belief_ids TEXT NOT NULL, grant_ids TEXT NOT NULL, message_ids TEXT NOT NULL,
    context TEXT NOT NULL, created_at INTEGER NOT NULL, evidence_version INTEGER NOT NULL DEFAULT 0)`)
  const auditColumns = await tx.querySql('PRAGMA table_info(narrative_context_runs)')
  let hasAutomatic = false
  let hasEvidenceVersion = false; let hasNarrationScope = false; let hasStateFrame = false
  let hasInputMessage = false; let hasInputRevision = false; let hasInputUser = false; let hasUserHistory = false
  try { if (auditColumns.goToFirstRow()) { do {
    if (auditColumns.getString(1) === 'automatic_json') { hasAutomatic = true }
    if (auditColumns.getString(1) === 'evidence_version') { hasEvidenceVersion = true }
    if (auditColumns.getString(1) === 'narration_scope') { hasNarrationScope = true }
    if (auditColumns.getString(1) === 'state_frame') { hasStateFrame = true }
    if (auditColumns.getString(1) === 'input_message_id') { hasInputMessage = true }
    if (auditColumns.getString(1) === 'input_revision') { hasInputRevision = true }
    if (auditColumns.getString(1) === 'input_user_id') { hasInputUser = true }
    if (auditColumns.getString(1) === 'user_history') { hasUserHistory = true }
  } while (auditColumns.goToNextRow()) } } finally { auditColumns.close() }
  if (!hasAutomatic) { await tx.execute("ALTER TABLE narrative_context_runs ADD COLUMN automatic_json TEXT NOT NULL DEFAULT ''") }
  if (!hasEvidenceVersion) { await tx.execute('ALTER TABLE narrative_context_runs ADD COLUMN evidence_version INTEGER NOT NULL DEFAULT 0') }
  if (!hasNarrationScope) { await tx.execute("ALTER TABLE narrative_context_runs ADD COLUMN narration_scope TEXT NOT NULL DEFAULT ''") }
  if (!hasStateFrame) { await tx.execute("ALTER TABLE narrative_context_runs ADD COLUMN state_frame TEXT NOT NULL DEFAULT ''") }
  if (!hasInputMessage) { await tx.execute('ALTER TABLE narrative_context_runs ADD COLUMN input_message_id INTEGER') }
  if (!hasInputRevision) { await tx.execute('ALTER TABLE narrative_context_runs ADD COLUMN input_revision INTEGER') }
  if (!hasInputUser) { await tx.execute('ALTER TABLE narrative_context_runs ADD COLUMN input_user_id INTEGER') }
  if (!hasUserHistory) { await tx.execute("ALTER TABLE narrative_context_runs ADD COLUMN user_history TEXT NOT NULL DEFAULT ''") }
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_context_input_source ON narrative_context_runs(conversation_id, input_message_id, input_revision, id)')
  for (const name of ['scene_message_update', 'scene_message_delete', 'scene_conversation_move', 'scene_conversation_delete', 'scene_object_change', 'scene_object_delete', 'scene_fact_retract', 'scene_fact_delete', 'scene_fact_edit', 'scene_agent_change', 'scene_agent_delete', 'scene_agent_insert', 'scene_corpus_insert', 'scene_corpus_update', 'scene_corpus_delete']) { await tx.execute(`DROP TRIGGER IF EXISTS ${name}`) }
  for (const operation of ['INSERT', 'UPDATE', 'DELETE']) {
    const row = operation === 'DELETE' ? 'OLD' : 'NEW'
    await tx.execute(`CREATE TRIGGER scene_corpus_${operation.toLowerCase()} AFTER ${operation} ON narrative_facts BEGIN
      INSERT OR IGNORE INTO narrative_story_versions(story_id, version) VALUES(${row}.story_id, 0);
      UPDATE narrative_story_versions SET version = version + 1 WHERE story_id = ${row}.story_id;
    END`)
  }
  const invalidate = `
    UPDATE narrative_scenes SET status = 'retracted' WHERE conversation_id = OLD.conversation_id AND (source_message_id = OLD.id OR causal_head >= OLD.id);
    UPDATE narrative_knowledge SET status = 'retracted' WHERE conversation_id = OLD.conversation_id AND (source_message_id = OLD.id OR causal_head >= OLD.id);
    UPDATE narrative_message_audience SET status = 'retracted' WHERE conversation_id = OLD.conversation_id AND (message_id = OLD.id OR causal_head >= OLD.id);`
  await tx.execute(`CREATE TRIGGER scene_message_update AFTER UPDATE OF content, timestamp, is_error ON messages WHEN OLD.content != NEW.content OR OLD.timestamp != NEW.timestamp OR OLD.is_error != NEW.is_error BEGIN ${invalidate} END`)
  await tx.execute(`CREATE TRIGGER scene_message_delete AFTER DELETE ON messages BEGIN ${invalidate} END`)
  await tx.execute(`CREATE TRIGGER scene_conversation_move AFTER UPDATE OF story_id ON conversations WHEN OLD.story_id != NEW.story_id BEGIN
    UPDATE narrative_scenes SET status = 'retracted' WHERE conversation_id = OLD.id;
    UPDATE narrative_knowledge SET status = 'retracted' WHERE conversation_id = OLD.id;
    UPDATE narrative_message_audience SET status = 'retracted' WHERE conversation_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER scene_conversation_delete AFTER DELETE ON conversations BEGIN
    DELETE FROM narrative_scene_actors WHERE scene_id IN (SELECT id FROM narrative_scenes WHERE conversation_id = OLD.id);
    DELETE FROM narrative_scenes WHERE conversation_id = OLD.id;
    DELETE FROM narrative_knowledge WHERE conversation_id = OLD.id;
    DELETE FROM narrative_message_audience WHERE conversation_id = OLD.id;
    DELETE FROM narrative_context_runs WHERE conversation_id = OLD.id;
  END`)
  const objectInvalidation = `
    UPDATE narrative_scenes SET status = 'retracted' WHERE location_id = OLD.id OR user_id = OLD.id OR focus_id = OLD.id OR id IN (SELECT scene_id FROM narrative_scene_actors WHERE object_id = OLD.id);
    UPDATE narrative_knowledge SET status = 'retracted' WHERE knower_id = OLD.id;
    UPDATE narrative_message_audience SET status = 'retracted' WHERE knower_id = OLD.id;
    UPDATE narrative_branches SET version = version + 1 WHERE story_id = OLD.story_id;`
  await tx.execute(`CREATE TRIGGER scene_object_change AFTER UPDATE OF canonical_name, object_type, is_confirmed, status ON story_objects WHEN OLD.canonical_name != NEW.canonical_name OR OLD.object_type != NEW.object_type OR OLD.is_confirmed != NEW.is_confirmed OR OLD.status != NEW.status BEGIN ${objectInvalidation} END`)
  await tx.execute(`CREATE TRIGGER scene_object_delete AFTER DELETE ON story_objects BEGIN ${objectInvalidation} END`)
  await tx.execute(`CREATE TRIGGER scene_fact_retract AFTER UPDATE OF status, confirmed ON narrative_facts WHEN NEW.status != 'active' OR NEW.confirmed != 1 BEGIN
    UPDATE narrative_knowledge SET status = 'retracted' WHERE fact_id = OLD.id;
    UPDATE narrative_branches SET version = version + 1 WHERE conversation_id IN (SELECT conversation_id FROM narrative_scenes) AND story_id = OLD.story_id;
  END`)
  await tx.execute(`CREATE TRIGGER scene_fact_delete AFTER DELETE ON narrative_facts BEGIN
    UPDATE narrative_knowledge SET status = 'retracted' WHERE fact_id = OLD.id;
    UPDATE narrative_branches SET version = version + 1 WHERE conversation_id IN (SELECT conversation_id FROM narrative_scenes) AND story_id = OLD.story_id;
  END`)
  // 对事实的修订不表示原知情者自动得知修订后的信息。
  await tx.execute(`CREATE TRIGGER scene_fact_edit AFTER UPDATE OF subject_id, predicate, value, object_id, kind, knower_id,
    valid_from, valid_to, story_id, conversation_id, chunk_id, evidence_message_id, evidence_start, evidence_end, quote ON narrative_facts BEGIN
    UPDATE narrative_knowledge SET status = 'retracted' WHERE fact_id = OLD.id;
  END`)
  // 改模型/角色配置使运行中的请求过期；原绑定需用户重新核对。
  for (const op of ['INSERT', 'UPDATE', 'DELETE']) {
    const row = op === 'INSERT' ? 'NEW' : 'OLD'
    const suffix = op === 'UPDATE' ? 'change' : op.toLowerCase()
    await tx.execute(`CREATE TRIGGER scene_agent_${suffix} AFTER ${op} ON conversation_ai_agents BEGIN
      UPDATE narrative_scenes SET status = 'retracted' WHERE conversation_id = ${row}.conversation_id;
      UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = ${row}.conversation_id;
    END`)
  }
}
