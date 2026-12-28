import { relationalStore } from '@kit.ArkData'

/** 三个 repository 使用同一结构，避免初始化顺序造成 schema 差异。 */
export async function ensureImportEvidenceSchema(database: relationalStore.RdbStore): Promise<void> {
  await database.executeSql(
    'CREATE TABLE IF NOT EXISTS import_object_candidates (story_id TEXT NOT NULL, source_id TEXT NOT NULL, object_type TEXT NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, name TEXT NOT NULL, basis TEXT NOT NULL, object_id INTEGER, mention_id INTEGER, is_deleted INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(story_id, source_id, object_type, start_offset, end_offset))')
  await database.executeSql(
    'CREATE TABLE IF NOT EXISTS import_evidence_blocks (story_id TEXT NOT NULL, source_id TEXT NOT NULL, block_index INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, digest TEXT NOT NULL, is_complete INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(story_id, source_id, block_index))')
  await database.executeSql('CREATE INDEX IF NOT EXISTS idx_import_candidate_object ON import_object_candidates(story_id, object_id)')
}

export async function completeImportBlocks(database: relationalStore.RdbStore|relationalStore.Transaction, storyId: string, sourceId: string): Promise<boolean> {
  const rows = await database.querySql(
    'SELECT block_index, start_offset, end_offset, is_complete FROM import_evidence_blocks WHERE story_id = ? AND source_id = ? ORDER BY block_index',
    [storyId, sourceId])
  try {
    if (!rows.goToFirstRow()) { return false }
    let expectedIndex = 0
    let coveredEnd = 0
    do {
      if (rows.getLong(0) !== expectedIndex || rows.getLong(1) < 0 || rows.getLong(1) > coveredEnd ||
        rows.getLong(2) < coveredEnd || rows.getLong(3) !== 1) { return false }
      expectedIndex++
      coveredEnd = rows.getLong(2)
    } while (rows.goToNextRow())
    return true
  } finally { rows.close() }
}
