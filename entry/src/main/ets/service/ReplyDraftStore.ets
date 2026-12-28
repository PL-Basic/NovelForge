import { relationalStore } from '@kit.ArkData'
import { ReplyDraft, ReplyDraftArchive, copyReplyDrafts } from '../model/ReplyDraft'
import { proseTextHash } from '../model/ProseEditCore'

export async function ensureReplyDraftSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await tx.execute(`CREATE TABLE IF NOT EXISTS reply_generation_drafts (
      conversation_id TEXT NOT NULL, message_id INTEGER NOT NULL, ordinal INTEGER NOT NULL CHECK(ordinal IN (1,2)),
      generated_revision INTEGER NOT NULL CHECK(generated_revision=1), generated_hash TEXT NOT NULL,
      draft_count INTEGER NOT NULL CHECK(draft_count IN (1,2)),
      draft_json TEXT NOT NULL, draft_hash TEXT NOT NULL, PRIMARY KEY(conversation_id,message_id,ordinal))`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS reply_draft_message_delete AFTER DELETE ON messages BEGIN
      DELETE FROM reply_generation_drafts WHERE conversation_id=OLD.conversation_id AND message_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS reply_draft_conversation_delete AFTER DELETE ON conversations BEGIN
      DELETE FROM reply_generation_drafts WHERE conversation_id=OLD.id; END`)
    await tx.commit()
  } catch (error) { await rollback(tx, error) }
}
async function rollback(tx: relationalStore.Transaction, error: Object): Promise<never> {
  try { await tx.rollback() } catch (failure) { throw new Error(`原稿事务回滚失败：${String(failure)}`) }
  throw new Error(error instanceof Error ? error.message : String(error))
}

/** Called inside the same transaction that inserts the reviewed assistant message. */
export async function writeReplyDrafts(tx: relationalStore.Transaction, conversationId: string, messageId: number,
  generatedText: string, drafts: ReplyDraft[], reviewedBodies: string[]): Promise<void> {
  const copied = copyReplyDrafts(drafts)
  if (copied.length === 0 || copied.length !== reviewedBodies.length ||
    copied.some((draft: ReplyDraft, index: number) => draft.content !== reviewedBodies[index])) {
    throw new Error('模型原稿与实际生成核验记录不一致')
  }
  const generatedHash = await proseTextHash(generatedText)
  for (let index = 0; index < copied.length; index++) {
    const json = JSON.stringify(copied[index])
    await tx.insert('reply_generation_drafts', { conversation_id: conversationId, message_id: messageId,
      ordinal: index + 1, generated_revision: 1, generated_hash: generatedHash, draft_count: copied.length,
      draft_json: json, draft_hash: await proseTextHash(json) })
  }
}

interface DraftRow { ordinal: number; revision: number; generatedHash: string; json: string; hash: string; count: number }
export class ReplyDraftStore {
  private readonly db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }

  /** A read transaction keeps message versions and all draft rows from different moments from mixing. */
  async read(conversationId: string, messageId: number): Promise<ReplyDraftArchive | undefined> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const rs = await tx.querySql(`SELECT m.content,current.revision,original.content FROM messages m
        JOIN conversations c ON c.id=m.conversation_id AND c.deleted_at=0
        JOIN narrative_message_versions current ON current.message_id=m.id AND current.conversation_id=m.conversation_id
          AND current.is_current=1 AND current.content=m.content
        JOIN narrative_message_versions original ON original.message_id=m.id AND original.conversation_id=m.conversation_id AND original.revision=1
        WHERE m.conversation_id=? AND m.id=? AND m.role='assistant' AND m.is_error=0`, [conversationId,messageId])
      let currentText = ''; let currentRevision = 0; let generatedText = ''
      try {
        if (rs.goToFirstRow()) { currentText = rs.getString(0); currentRevision = rs.getLong(1); generatedText = rs.getString(2) }
      } finally { rs.close() }
      if (currentRevision === 0) { await tx.commit(); return undefined }
      const stored = await tx.querySql(`SELECT ordinal,generated_revision,generated_hash,draft_json,draft_hash,draft_count
        FROM reply_generation_drafts WHERE conversation_id=? AND message_id=? ORDER BY ordinal`, [conversationId,messageId])
      const rows: DraftRow[] = []
      try {
        if (stored.goToFirstRow()) { do {
          rows.push({ ordinal: stored.getLong(0), revision: stored.getLong(1), generatedHash: stored.getString(2), json: stored.getString(3), hash: stored.getString(4), count: stored.getLong(5) })
        } while (stored.goToNextRow()) }
      } finally { stored.close() }
      if (rows.length === 0) { await tx.commit(); return undefined }
      const generatedHash = await proseTextHash(generatedText); const drafts: ReplyDraft[] = []
      for (let index = 0; index < rows.length; index++) {
        const row = rows[index]
        if (row.ordinal !== index + 1 || row.count !== rows.length || row.revision !== 1 || row.generatedHash !== generatedHash || await proseTextHash(row.json) !== row.hash) {
          throw new Error('生成原稿校验失败，未展示可能不完整的记录')
        }
        const draft = copyReplyDrafts([JSON.parse(row.json) as ReplyDraft])[0]
        if (JSON.stringify(draft) !== row.json) { throw new Error('生成原稿字段不符合归档格式') }
        drafts.push(draft)
      }
      const checked = copyReplyDrafts(drafts)
      await tx.commit()
      return { conversationId, messageId, generatedRevision: 1, currentRevision, generatedText, currentText, drafts: checked }
    } catch (error) { return rollback(tx, error) }
  }
}
