import { relationalStore } from '@kit.ArkData'
import { PlotCheckpoint, PlotMainline, PlotPacingSettings, PlotProgress } from '../model/PlotPacing'

export async function ensurePlotPacingSchema(db: relationalStore.RdbStore): Promise<void> {
  await db.executeSql(`CREATE TABLE IF NOT EXISTS conversation_plot_pacing (
    conversation_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL, seed INTEGER NOT NULL, after_message_id INTEGER NOT NULL)`)
  await db.executeSql(`CREATE TABLE IF NOT EXISTS plot_pacing_checkpoints (
    conversation_id TEXT NOT NULL, input_id INTEGER NOT NULL, reply_id INTEGER NOT NULL,
    event_id INTEGER NOT NULL, pattern INTEGER NOT NULL, progress TEXT NOT NULL, origin TEXT NOT NULL, evidence TEXT NOT NULL,
    arc_id INTEGER NOT NULL DEFAULT 0, arc_template INTEGER NOT NULL DEFAULT 0, arc_stage INTEGER NOT NULL DEFAULT 0,
    arc_anchor TEXT NOT NULL DEFAULT '', arc_previous_result TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (conversation_id, reply_id), UNIQUE (conversation_id, input_id))`)
  const fields = ["arc_id INTEGER NOT NULL DEFAULT 0", "arc_template INTEGER NOT NULL DEFAULT 0", "arc_stage INTEGER NOT NULL DEFAULT 0",
    "arc_anchor TEXT NOT NULL DEFAULT ''", "arc_previous_result TEXT NOT NULL DEFAULT ''"]
  const columns = new Set<string>()
  const schema = await db.querySql('PRAGMA table_info(plot_pacing_checkpoints)')
  try {
    if (schema.goToFirstRow()) {
      do { columns.add(schema.getString(1)) } while (schema.goToNextRow())
    }
  } finally { schema.close() }
  for (const field of fields) {
    if (!columns.has(field.split(' ')[0])) { await db.executeSql(`ALTER TABLE plot_pacing_checkpoints ADD COLUMN ${field}`) }
  }
  await db.executeSql(`CREATE INDEX IF NOT EXISTS plot_mainline_lookup ON plot_pacing_checkpoints(conversation_id,reply_id) WHERE arc_id>0`)
  for (const action of ['INSERT', 'UPDATE']) {
    await db.executeSql(`CREATE TRIGGER IF NOT EXISTS conversation_plot_pacing_guard_${action.toLowerCase()}
      BEFORE ${action} ON conversation_plot_pacing BEGIN
      SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM conversations WHERE id=NEW.conversation_id AND deleted_at=0)
        THEN RAISE(ABORT,'plot pacing owner unavailable') END; END`)
  }
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS conversation_plot_pacing_remove AFTER DELETE ON conversations BEGIN
    DELETE FROM conversation_plot_pacing WHERE conversation_id=OLD.id;
    DELETE FROM plot_pacing_checkpoints WHERE conversation_id=OLD.id; END`)
  for (const operation of ['DELETE', 'UPDATE OF content']) {
    const name = operation === 'DELETE' ? 'delete' : 'edit'
    const changed = operation === 'DELETE' ? '' : 'WHEN OLD.content<>NEW.content'
    await db.executeSql(`CREATE TRIGGER IF NOT EXISTS plot_pacing_message_${name} AFTER ${operation} ON messages ${changed} BEGIN
      DELETE FROM plot_pacing_checkpoints WHERE conversation_id=OLD.conversation_id AND reply_id>=OLD.id; END`)
  }
}

export async function savePlotCheckpoint(tx: relationalStore.Transaction, conversationId: string, replyId: number,
  checkpoint: PlotCheckpoint): Promise<void> {
  await tx.execute(`INSERT OR IGNORE INTO plot_pacing_checkpoints
    (conversation_id,input_id,reply_id,event_id,pattern,progress,origin,evidence,arc_id,arc_template,arc_stage,arc_anchor,arc_previous_result)
    SELECT ?,?,?,?,?,?,?,?,?,?,?,?,? WHERE EXISTS(SELECT 1 FROM conversation_plot_pacing WHERE conversation_id=? AND enabled=1)
    AND EXISTS(SELECT 1 FROM messages WHERE id=? AND conversation_id=? AND role='user' AND is_error=0)`,
    [conversationId,checkpoint.inputId,replyId,checkpoint.eventId,checkpoint.pattern,checkpoint.progress,checkpoint.origin,
      checkpoint.evidence,checkpoint.mainline?.id ?? 0,checkpoint.mainline?.template ?? 0,checkpoint.mainline?.stage ?? 0,
      checkpoint.mainline?.anchor ?? '',checkpoint.mainline?.previousResult ?? '',conversationId,checkpoint.inputId,conversationId])
}

export class PlotPacingStore {
  private readonly db: relationalStore.RdbStore

  constructor(db: relationalStore.RdbStore) { this.db = db }

  async get(conversationId: string): Promise<PlotPacingSettings> {
    const rows = await this.db.querySql(`SELECT enabled,seed,after_message_id FROM conversation_plot_pacing
      WHERE conversation_id=?`, [conversationId])
    const settings = new PlotPacingSettings()
    try {
      if (rows.goToFirstRow()) {
        settings.enabled = rows.getLong(0) !== 0
        settings.seed = rows.getLong(1)
        settings.afterMessageId = rows.getLong(2)
      }
      return settings
    } finally { rows.close() }
  }

  async recent(conversationId: string): Promise<PlotCheckpoint[]> {
    const columns = 'input_id,reply_id,event_id,pattern,progress,origin,evidence,arc_id,arc_template,arc_stage,arc_anchor,arc_previous_result'
    const rows = await this.db.querySql(`SELECT ${columns} FROM plot_pacing_checkpoints WHERE conversation_id=? ORDER BY reply_id DESC LIMIT 12`,
      [conversationId])
    const result: PlotCheckpoint[] = []
    try {
      if (rows.goToFirstRow()) {
        do { result.push(this.readPoint(rows)) } while (rows.goToNextRow())
      }
    } finally { rows.close() }
    // A long diversion may outlive the recent checkpoint window.
    if (result.length === 12 && !result.some((point: PlotCheckpoint): boolean => point.mainline !== undefined)) {
      const main = await this.db.querySql(`SELECT ${columns} FROM plot_pacing_checkpoints WHERE conversation_id=? AND arc_id>0 ORDER BY reply_id DESC LIMIT 1`,
        [conversationId])
      try { if (main.goToFirstRow()) { result.push(this.readPoint(main)) } }
      finally { main.close() }
    }
    return result
  }

  private readPoint(row: relationalStore.ResultSet): PlotCheckpoint {
    const point = new PlotCheckpoint()
    point.inputId = row.getLong(0); point.replyId = row.getLong(1); point.eventId = row.getLong(2)
    point.pattern = row.getLong(3); point.progress = row.getString(4) as PlotProgress
    point.origin = row.getString(5); point.evidence = row.getString(6)
    if (row.getLong(7) > 0) { point.mainline = new PlotMainline(row.getLong(7), row.getLong(8), row.getLong(9), row.getString(10), row.getString(11)) }
    return point
  }

  async save(conversationId: string, enabled: boolean, seed: number): Promise<void> {
    // Changing the seed changes future draws. It cannot rewrite a saved event.
    await this.db.executeSql(`INSERT INTO conversation_plot_pacing(conversation_id,enabled,seed,after_message_id)
      VALUES (?,?,?,(SELECT COALESCE(MAX(id),0) FROM messages WHERE conversation_id=? AND is_error=0))
      ON CONFLICT(conversation_id) DO UPDATE SET enabled=excluded.enabled,seed=excluded.seed,after_message_id=excluded.after_message_id
      WHERE conversation_plot_pacing.enabled<>excluded.enabled OR conversation_plot_pacing.seed<>excluded.seed`,
      [conversationId, enabled ? 1 : 0, seed, conversationId])
  }
}
