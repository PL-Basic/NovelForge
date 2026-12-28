import { relationalStore } from '@kit.ArkData'
import { ensureNarrativeSceneSchema } from './NarrativeSceneSchema'
import { ensurePlotBranchSchema } from './NarrativePlotBranch'

/** 由权威 messages 表触发维护，避免页面、协作和回退入口漏掉记忆失效。 */
export async function ensureNarrativeMemorySchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_branches (conversation_id TEXT PRIMARY KEY, branch_id TEXT NOT NULL UNIQUE, story_id TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 0)")
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_message_versions (message_id INTEGER NOT NULL, revision INTEGER NOT NULL, conversation_id TEXT NOT NULL, content TEXT NOT NULL, role TEXT NOT NULL, timestamp INTEGER NOT NULL, is_current INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(message_id, revision))")
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_events (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, version INTEGER NOT NULL, action TEXT NOT NULL, message_id INTEGER, created_at INTEGER NOT NULL)")
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_output_reviews (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, message_id INTEGER NOT NULL, message_revision INTEGER NOT NULL DEFAULT 1, branch_version INTEGER NOT NULL DEFAULT 0, scene_id INTEGER NOT NULL DEFAULT 0, accepted INTEGER NOT NULL DEFAULT 0, violations TEXT NOT NULL DEFAULT '[]', doubts TEXT NOT NULL DEFAULT '[]', source_fact_ids TEXT NOT NULL DEFAULT '[]', source_message_ids TEXT NOT NULL DEFAULT '[]', attempts TEXT NOT NULL DEFAULT '[]', warning TEXT NOT NULL DEFAULT '', revision_count INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, UNIQUE(conversation_id, message_id, message_revision))")
  await ensureColumn(tx, 'narrative_output_reviews', 'attempts', "TEXT NOT NULL DEFAULT '[]'")
  await ensureColumn(tx, 'narrative_output_reviews', 'warning', "TEXT NOT NULL DEFAULT ''")
  await ensureColumn(tx, 'narrative_output_reviews', 'request_count', 'INTEGER NOT NULL DEFAULT 0')
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_state_proposals (id INTEGER PRIMARY KEY AUTOINCREMENT, review_id INTEGER NOT NULL, conversation_id TEXT NOT NULL, subject_id INTEGER NOT NULL, predicate TEXT NOT NULL, value TEXT NOT NULL, valid_from INTEGER, valid_to INTEGER, status TEXT NOT NULL DEFAULT 'pending', created_at INTEGER NOT NULL)")
  await ensureColumn(tx, 'narrative_state_proposals', 'quote', "TEXT NOT NULL DEFAULT ''")
  await ensureColumn(tx, 'narrative_state_proposals', 'start_offset', 'INTEGER NOT NULL DEFAULT 0')
  await ensureColumn(tx, 'narrative_state_proposals', 'end_offset', 'INTEGER NOT NULL DEFAULT 0')
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_time_snapshots (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, version INTEGER NOT NULL, story_time INTEGER, message_id INTEGER NOT NULL, message_revision INTEGER NOT NULL, is_active INTEGER NOT NULL DEFAULT 1)")
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_play_checkpoints (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, branch_id TEXT NOT NULL, branch_version INTEGER NOT NULL, head_message_id INTEGER NOT NULL, input_message_id INTEGER, input_revision INTEGER, reply_message_id INTEGER NOT NULL, reply_revision INTEGER NOT NULL DEFAULT 1, story_time INTEGER, scene_id INTEGER, state_json TEXT NOT NULL DEFAULT '{}', created_at INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'active', UNIQUE(conversation_id, reply_message_id, reply_revision))")
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_facts (id INTEGER PRIMARY KEY AUTOINCREMENT, request_key TEXT NOT NULL, story_id TEXT NOT NULL, conversation_id TEXT NOT NULL DEFAULT '', branch_id TEXT NOT NULL DEFAULT '', created_version INTEGER NOT NULL DEFAULT 0, subject_id INTEGER NOT NULL, predicate TEXT NOT NULL, value TEXT NOT NULL, object_id INTEGER, kind TEXT NOT NULL CHECK(kind IN ('canon','override','branch','belief')), knower_id INTEGER, valid_from INTEGER, valid_to INTEGER, confirmed INTEGER NOT NULL DEFAULT 0, chunk_id INTEGER, evidence_start INTEGER NOT NULL, evidence_end INTEGER NOT NULL, quote TEXT NOT NULL, causal_head INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'active', UNIQUE(story_id, conversation_id, request_key))")
  await tx.execute("CREATE TABLE IF NOT EXISTS narrative_fact_dependencies (fact_id INTEGER NOT NULL, message_id INTEGER NOT NULL, revision INTEGER NOT NULL, PRIMARY KEY(fact_id, message_id))")
  await ensureColumn(tx, 'narrative_facts', 'evidence_message_id', 'INTEGER')
  await ensureColumn(tx, 'narrative_facts', 'canon_scope', "TEXT NOT NULL DEFAULT 'plot'")
  await ensureColumn(tx, 'narrative_time_snapshots', 'causal_head', 'INTEGER NOT NULL DEFAULT 0')
  await ensureNarrativeSceneSchema(tx)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_facts_scope ON narrative_facts(story_id, conversation_id, subject_id, status)')
  await tx.execute(`CREATE INDEX IF NOT EXISTS idx_narrative_state_projection ON narrative_facts(conversation_id,branch_id,subject_id,
    LOWER(TRIM(predicate)),valid_from,evidence_message_id,id) WHERE status='active' AND confirmed=1 AND kind IN('branch','override')`)
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_facts_conversation ON narrative_facts(conversation_id, status, causal_head)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_events_conversation ON narrative_events(conversation_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_events_dependency ON narrative_events(conversation_id,version,action,message_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_time_conversation ON narrative_time_snapshots(conversation_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_play_checkpoint_conversation ON narrative_play_checkpoints(conversation_id, status, id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_play_checkpoint_reply ON narrative_play_checkpoints(reply_message_id, reply_revision)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_proposals_conversation ON narrative_state_proposals(conversation_id)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_dependencies_message ON narrative_fact_dependencies(message_id, revision)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_versions_current ON narrative_message_versions(conversation_id, message_id, is_current)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_output_reviews_message ON narrative_output_reviews(conversation_id, message_id, message_revision)')
  await tx.execute('CREATE INDEX IF NOT EXISTS idx_narrative_state_proposals_review ON narrative_state_proposals(review_id, status)')
  await tx.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_narrative_current_message ON narrative_message_versions(message_id) WHERE is_current = 1')
  await tx.execute("INSERT OR IGNORE INTO narrative_branches(conversation_id, branch_id, story_id) SELECT id, 'conversation:' || id, story_id FROM conversations")
  // 原有消息只补存版本快照，不推断事实、不推断剧情时间。
  await tx.execute('INSERT OR IGNORE INTO narrative_message_versions(message_id, revision, conversation_id, content, role, timestamp) SELECT id, 1, conversation_id, content, role, timestamp FROM messages WHERE NOT EXISTS (SELECT 1 FROM narrative_message_versions v WHERE v.message_id = messages.id)')
  // 触发器替换与迁移同一事务提交，不给并发写入留下未保护窗口。
  for (const name of ['narrative_conversation_insert', 'narrative_message_guard', 'narrative_message_insert', 'narrative_message_update_guard', 'narrative_message_update', 'narrative_message_delete', 'narrative_conversation_move', 'narrative_conversation_hide', 'narrative_conversation_config', 'narrative_conversation_delete', 'narrative_object_guard', 'narrative_object_delete', 'narrative_chunk_guard', 'narrative_chunk_delete', 'narrative_story_delete']) {
    await tx.execute(`DROP TRIGGER IF EXISTS ${name}`)
  }
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_conversation_insert AFTER INSERT ON conversations BEGIN
    INSERT INTO narrative_branches(conversation_id, branch_id, story_id) VALUES(NEW.id, 'conversation:' || NEW.id, NEW.story_id);
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_message_guard BEFORE INSERT ON messages BEGIN
    SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM conversations WHERE id = NEW.conversation_id AND deleted_at = 0) THEN RAISE(ABORT, 'conversation unavailable') END;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_message_insert AFTER INSERT ON messages BEGIN
    INSERT INTO narrative_message_versions(message_id, revision, conversation_id, content, role, timestamp) VALUES(NEW.id, 1, NEW.conversation_id, NEW.content, NEW.role, NEW.timestamp);
    UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = NEW.conversation_id;
    INSERT INTO narrative_events(conversation_id, version, action, message_id, created_at) SELECT NEW.conversation_id, version, 'append', NEW.id, CAST(strftime('%s', 'now') AS INTEGER) * 1000 FROM narrative_branches WHERE conversation_id = NEW.conversation_id;
    UPDATE conversations SET message_count = (SELECT COUNT(*) FROM messages WHERE conversation_id = NEW.conversation_id), updated_at = NEW.timestamp WHERE id = NEW.conversation_id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_message_update_guard BEFORE UPDATE ON messages WHEN NEW.id != OLD.id OR NEW.conversation_id != OLD.conversation_id OR NEW.role != OLD.role BEGIN
    SELECT RAISE(ABORT, 'message ownership immutable');
  END`)
  const invalidation = (prefix: string): string => `
    UPDATE narrative_facts SET status = 'retracted' WHERE conversation_id = ${prefix}.conversation_id AND status = 'active' AND
      (causal_head >= ${prefix}.id OR id IN (SELECT fact_id FROM narrative_fact_dependencies WHERE message_id = ${prefix}.id));
    UPDATE narrative_time_snapshots SET is_active = 0 WHERE conversation_id = ${prefix}.conversation_id AND (message_id >= ${prefix}.id OR causal_head >= ${prefix}.id);
    UPDATE narrative_play_checkpoints SET status = 'retracted' WHERE conversation_id = ${prefix}.conversation_id AND status = 'active' AND
      (reply_message_id >= ${prefix}.id OR head_message_id >= ${prefix}.id);
    UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = ${prefix}.conversation_id;`
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_message_update AFTER UPDATE OF content, timestamp, is_error ON messages WHEN OLD.content != NEW.content OR OLD.timestamp != NEW.timestamp OR OLD.is_error != NEW.is_error BEGIN
    UPDATE narrative_message_versions SET is_current = 0 WHERE message_id = OLD.id;
    INSERT INTO narrative_message_versions(message_id, revision, conversation_id, content, role, timestamp) SELECT NEW.id, MAX(revision) + 1, NEW.conversation_id, NEW.content, NEW.role, NEW.timestamp FROM narrative_message_versions WHERE message_id = OLD.id;
    ${invalidation('OLD')}
    INSERT INTO narrative_events(conversation_id, version, action, message_id, created_at) SELECT OLD.conversation_id, version, 'edit', OLD.id, CAST(strftime('%s', 'now') AS INTEGER) * 1000 FROM narrative_branches WHERE conversation_id = OLD.conversation_id;
    DELETE FROM narrative_state_proposals WHERE review_id IN (SELECT id FROM narrative_output_reviews WHERE conversation_id = OLD.conversation_id AND message_id = OLD.id);
    DELETE FROM narrative_output_reviews WHERE conversation_id = OLD.conversation_id AND message_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_message_delete AFTER DELETE ON messages
    WHEN EXISTS(SELECT 1 FROM conversations WHERE id=OLD.conversation_id) BEGIN
    UPDATE narrative_message_versions SET is_current = 0 WHERE message_id = OLD.id;
    ${invalidation('OLD')}
    INSERT INTO narrative_events(conversation_id, version, action, message_id, created_at) SELECT OLD.conversation_id, version, 'retract', OLD.id, CAST(strftime('%s', 'now') AS INTEGER) * 1000 FROM narrative_branches WHERE conversation_id = OLD.conversation_id;
    UPDATE conversations SET message_count = (SELECT COUNT(*) FROM messages WHERE conversation_id = OLD.conversation_id) WHERE id = OLD.conversation_id;
    DELETE FROM narrative_state_proposals WHERE review_id IN (SELECT id FROM narrative_output_reviews WHERE conversation_id = OLD.conversation_id AND message_id = OLD.id);
    DELETE FROM narrative_output_reviews WHERE conversation_id = OLD.conversation_id AND message_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_conversation_move AFTER UPDATE OF story_id ON conversations WHEN NEW.story_id != OLD.story_id BEGIN
    UPDATE narrative_facts SET status = 'retracted' WHERE conversation_id = OLD.id;
    UPDATE narrative_time_snapshots SET is_active = 0 WHERE conversation_id = OLD.id;
    UPDATE narrative_branches SET story_id = NEW.story_id, version = version + 1 WHERE conversation_id = OLD.id;
    INSERT INTO narrative_events(conversation_id, version, action, created_at) SELECT OLD.id, version, 'move', CAST(strftime('%s', 'now') AS INTEGER) * 1000 FROM narrative_branches WHERE conversation_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_conversation_hide AFTER UPDATE OF deleted_at ON conversations WHEN NEW.deleted_at != OLD.deleted_at BEGIN
    UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = OLD.id;
    INSERT INTO narrative_events(conversation_id, version, action, created_at) SELECT OLD.id, version, CASE WHEN NEW.deleted_at = 0 THEN 'restore' ELSE 'hide' END, CAST(strftime('%s', 'now') AS INTEGER) * 1000 FROM narrative_branches WHERE conversation_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_conversation_config AFTER UPDATE OF setup, perspective, opening, persona_type, persona_character_id, persona_name ON conversations
    WHEN NEW.setup != OLD.setup OR NEW.perspective != OLD.perspective OR NEW.opening != OLD.opening OR NEW.persona_type != OLD.persona_type OR NEW.persona_character_id != OLD.persona_character_id OR NEW.persona_name != OLD.persona_name BEGIN
    UPDATE narrative_branches SET version = version + 1 WHERE conversation_id = OLD.id;
    INSERT INTO narrative_events(conversation_id, version, action, created_at) SELECT OLD.id, version, 'configure', CAST(strftime('%s', 'now') AS INTEGER) * 1000 FROM narrative_branches WHERE conversation_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_conversation_delete AFTER DELETE ON conversations BEGIN
    DELETE FROM narrative_fact_dependencies WHERE fact_id IN (SELECT id FROM narrative_facts WHERE conversation_id = OLD.id);
    DELETE FROM narrative_facts WHERE conversation_id = OLD.id;
    DELETE FROM narrative_time_snapshots WHERE conversation_id = OLD.id;
    DELETE FROM narrative_events WHERE conversation_id = OLD.id;
    DELETE FROM narrative_message_versions WHERE conversation_id = OLD.id;
    DELETE FROM narrative_branches WHERE conversation_id = OLD.id;
    DELETE FROM narrative_state_proposals WHERE conversation_id = OLD.id;
    DELETE FROM narrative_output_reviews WHERE conversation_id = OLD.id;
    DELETE FROM narrative_play_checkpoints WHERE conversation_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_object_delete AFTER DELETE ON story_objects BEGIN
    UPDATE narrative_facts SET status = 'retracted' WHERE story_id = OLD.story_id AND (subject_id = OLD.id OR object_id = OLD.id OR knower_id = OLD.id);
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_object_guard BEFORE UPDATE ON story_objects WHEN NEW.id != OLD.id OR NEW.story_id != OLD.story_id BEGIN
    SELECT RAISE(ABORT, 'object ownership immutable');
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_chunk_guard BEFORE UPDATE ON story_chunks WHEN NEW.id != OLD.id OR NEW.story_id != OLD.story_id OR NEW.source_id != OLD.source_id OR NEW.start_offset != OLD.start_offset OR NEW.end_offset != OLD.end_offset OR NEW.text != OLD.text BEGIN
    SELECT RAISE(ABORT, 'source evidence immutable');
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_chunk_delete AFTER DELETE ON story_chunks BEGIN
    UPDATE narrative_facts SET status = 'retracted' WHERE story_id = OLD.story_id AND chunk_id = OLD.id;
  END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS narrative_story_delete AFTER DELETE ON stories BEGIN
    DELETE FROM narrative_fact_dependencies WHERE fact_id IN (SELECT id FROM narrative_facts WHERE story_id = OLD.id);
    DELETE FROM narrative_facts WHERE story_id = OLD.id;
    DELETE FROM narrative_story_versions WHERE story_id = OLD.id;
  END`)
  await ensurePlotBranchSchema(tx)
  await tx.commit()
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    try { await tx.rollback() } catch (rollbackError) { throw new Error(`${message}；schema 回滚失败：${String(rollbackError)}`) }
    throw new Error(message)
  }
}

async function ensureColumn(tx: relationalStore.Transaction, table: string, column: string, declaration: string): Promise<void> {
  const rs = await tx.querySql(`PRAGMA table_info(${table})`)
  let exists = false
  try {
    if (rs.goToFirstRow()) {
      do { if (rs.getString(1) === column) { exists = true } } while (rs.goToNextRow())
    }
  } finally { rs.close() }
  if (!exists) { await tx.execute(`ALTER TABLE ${table} ADD COLUMN ${column} ${declaration}`) }
}
