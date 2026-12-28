import { relationalStore } from '@kit.ArkData'

export async function ensureMemoryEditorialSchema(db: relationalStore.RdbStore): Promise<void> {
  await db.executeSql(`CREATE TABLE IF NOT EXISTS memory_manual_edits(id INTEGER PRIMARY KEY AUTOINCREMENT,
    scope TEXT NOT NULL,owner TEXT NOT NULL,source TEXT NOT NULL,record_id INTEGER NOT NULL,
    before_json TEXT NOT NULL,after_json TEXT NOT NULL,created_at INTEGER NOT NULL,undone INTEGER NOT NULL DEFAULT 0)`)
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_memory_manual_scope ON memory_manual_edits(scope,owner,source,record_id,id)')
}
