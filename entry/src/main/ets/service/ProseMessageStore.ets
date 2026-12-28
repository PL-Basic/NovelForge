import { relationalStore } from '@kit.ArkData'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { PROSE_EDITOR_VERSION, ProseEditResult, ProseProtectedSpan, proseTextHash } from '../model/ProseEditCore'
import { ProseRuleInput, ProseRuleSet, ProseRuleSession } from '../model/ProseRuleSession'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'
import { ProseToolsBinding, readProseToolsContext } from './ProseToolsConfig'

export interface ProseMessageTask { token: NarrativeBranchToken; messageId: number; revision: number; input: ProseRuleInput; tools?: ProseToolsBinding }
export interface ProseMessageReceipt {
  requestKey: string; kind: 'edit' | 'undo'; conversationId: string; messageId: number
  sourceRevision: number; revision: number; text: string; token: NarrativeBranchToken
}
export interface ProseMessageCommit { changed: boolean; receipt: ProseMessageReceipt | null }
interface EditRequest { kind: 'edit'; task: ProseMessageTask; selectedIds: string[] }
interface StoredBatch { request: string; result: string; receipt: ProseMessageReceipt; undoOf: string }
interface MessageVersion { text: string; revision: number; timestamp: number }

export async function ensureProseEditSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await tx.execute(`CREATE TABLE IF NOT EXISTS prose_edit_batches (
      conversation_id TEXT NOT NULL, request_key TEXT NOT NULL, message_id INTEGER NOT NULL,
      kind TEXT NOT NULL CHECK(kind IN ('edit','undo')), undo_of TEXT NOT NULL DEFAULT '',
      source_revision INTEGER NOT NULL, output_revision INTEGER NOT NULL,
      source_hash TEXT NOT NULL, output_hash TEXT NOT NULL, request_json TEXT NOT NULL, request_hash TEXT NOT NULL,
      result_json TEXT NOT NULL, receipt_json TEXT NOT NULL, origin TEXT NOT NULL DEFAULT 'existing-message-version',
      created_at INTEGER NOT NULL, PRIMARY KEY(conversation_id,request_key))`)
    await tx.execute("CREATE UNIQUE INDEX IF NOT EXISTS prose_edit_one_undo ON prose_edit_batches(conversation_id,undo_of) WHERE kind='undo'")
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS prose_edit_message_delete AFTER DELETE ON messages BEGIN
      DELETE FROM prose_edit_batches WHERE conversation_id=OLD.conversation_id AND message_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS prose_edit_conversation_delete AFTER DELETE ON conversations BEGIN
      DELETE FROM prose_edit_batches WHERE conversation_id=OLD.id; END`)
    await tx.commit()
  } catch (error) { await fail(tx, error) }
}

async function fail(tx: relationalStore.Transaction, error: Object): Promise<never> {
  const message = error instanceof Error ? error.message : String(error)
  try { await tx.rollback() } catch (rollbackError) { throw new Error(`${message}；正文事务回滚失败：${String(rollbackError)}`) }
  throw new Error(message)
}
function keyValid(key: string): boolean { return typeof key === 'string' && /^[A-Za-z0-9_.-]{1,80}$/.test(key) }
function contextId(token: NarrativeBranchToken): string {
  return `branch:${token.branchId}:${token.version}:evidence:${token.evidenceVersion}`
}

/** Transactional experimental editing of existing assistant messages. Production rendering is a separate step. */
export class ProseMessageStore {
  private readonly db: relationalStore.RdbStore
  private readonly memory: NarrativeMemoryStore
  constructor(db: relationalStore.RdbStore) { this.db = db; this.memory = new NarrativeMemoryStore(db) }

  async captureForTools(conversationId: string, messageId: number): Promise<ProseMessageTask> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx, conversationId)
      token.evidenceVersion = await this.memory.evidenceVersion(tx, token.storyId)
      const row = await this.message(tx, conversationId, messageId)
      if (row.text.length > 200000) { throw new Error('正文超过整理上限，未生成部分预览') }
      const context = await readProseToolsContext(tx, conversationId, token.storyId, messageId, row.text)
      const ruleSet = context.config.ruleSet
      const input: ProseRuleInput = { text: row.text, ruleSet, protectedSpans: context.spans, binding: {
        conversationId, branchVersion: token.version, draftId: `message:${messageId}:revision:${row.revision}`,
        sourceHash: await proseTextHash(row.text), contextSnapshotId: contextId(token), styleVersion: context.binding.styleHash,
        ruleSetVersion: ruleSet.version, editorVersion: PROSE_EDITOR_VERSION } }
      await new ProseRuleSession(input).preview()
      await tx.commit()
      return { token, messageId, revision: row.revision, input, tools: context.binding }
    } catch (error) { return fail(tx, error) }
  }

  /** Only the last still-current edit is offered; undo itself rechecks its complete archive. */
  async currentUndo(conversationId: string, messageId: number): Promise<ProseMessageReceipt | null> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx, conversationId)
      const current = await this.message(tx, conversationId, messageId)
      const rows = await tx.querySql(`SELECT request_key FROM prose_edit_batches b WHERE conversation_id=? AND message_id=?
        AND kind='edit' AND output_revision=? AND NOT EXISTS(SELECT 1 FROM prose_edit_batches u
          WHERE u.conversation_id=b.conversation_id AND u.kind='undo' AND u.undo_of=b.request_key)`, [conversationId,messageId,current.revision])
      let key = ''
      try { if (rows.goToFirstRow()) { key = rows.getString(0) } } finally { rows.close() }
      const batch = key ? await this.batch(tx, conversationId, key) : undefined
      if (batch === undefined) { await tx.commit(); return null }
      // A later user turn changes the branch; it must never silently undo its premise.
      const valid = batch.receipt.text === current.text && batch.receipt.token.version === token.version &&
        batch.receipt.token.branchId === token.branchId && batch.receipt.token.storyId === token.storyId &&
        batch.receipt.token.headMessageId === token.headMessageId && batch.receipt.token.storyTime === token.storyTime &&
        batch.receipt.token.evidenceVersion === await this.memory.evidenceVersion(tx, token.storyId)
      await tx.commit(); return valid ? batch.receipt : null
    } catch (error) { return fail(tx, error) }
  }

  async capture(conversationId: string, messageId: number, rules: ProseRuleSet, styleVersion: string,
    protections: ProseProtectedSpan[] = []): Promise<ProseMessageTask> {
    const ruleSet = JSON.parse(JSON.stringify(rules)) as ProseRuleSet
    const spans = JSON.parse(JSON.stringify(protections)) as ProseProtectedSpan[]
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const token = await this.memory.readToken(tx, conversationId)
      token.evidenceVersion = await this.memory.evidenceVersion(tx, token.storyId)
      const row = await this.message(tx, conversationId, messageId)
      const input: ProseRuleInput = { text: row.text, ruleSet, protectedSpans: spans, binding: {
        conversationId, branchVersion: token.version, draftId: `message:${messageId}:revision:${row.revision}`,
        sourceHash: await proseTextHash(row.text), contextSnapshotId: contextId(token), styleVersion,
        ruleSetVersion: ruleSet.version, editorVersion: PROSE_EDITOR_VERSION } }
      // Validate the entire snapshot before returning a task; no revision is allocated here.
      await new ProseRuleSession(input).preview()
      await tx.commit()
      return { token, messageId, revision: row.revision, input }
    } catch (error) { return fail(tx, error) }
  }

  async commit(task: ProseMessageTask, selectedIds: string[], requestKey: string): Promise<ProseMessageCommit> {
    const captured = JSON.parse(JSON.stringify(task)) as ProseMessageTask
    const ids = selectedIds.slice().sort()
    if (!keyValid(requestKey) || !Number.isSafeInteger(captured.messageId) || captured.messageId <= 0 ||
      !Number.isSafeInteger(captured.revision) || captured.revision <= 0 || captured.token.evidenceVersion === null ||
      captured.input.binding.conversationId !== captured.token.conversationId || captured.input.binding.branchVersion !== captured.token.version ||
      captured.input.binding.draftId !== `message:${captured.messageId}:revision:${captured.revision}` ||
      captured.input.binding.contextSnapshotId !== contextId(captured.token)) { throw new Error('prose_store_invalid_task') }
    const request: EditRequest = { kind: 'edit', task: captured, selectedIds: ids }
    const requestJson = JSON.stringify(request)
    const result = await new ProseRuleSession(captured.input).accept(ids, captured.input.binding)
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const prior = await this.batch(tx, captured.token.conversationId, requestKey)
      if (prior !== undefined) { return await this.retry(tx, prior, requestJson) }
      await this.memory.checkToken(tx, captured.token)
      const current = await this.message(tx, captured.token.conversationId, captured.messageId)
      if (current.revision !== captured.revision || current.text !== result.originalText) { throw new Error('prose_store_source_changed') }
      if (captured.tools !== undefined) {
        const context = await readProseToolsContext(tx, captured.token.conversationId, captured.token.storyId, captured.messageId, current.text)
        if (JSON.stringify(context.binding) !== JSON.stringify(captured.tools) ||
          JSON.stringify(context.config.ruleSet) !== JSON.stringify(captured.input.ruleSet) ||
          JSON.stringify(context.spans) !== JSON.stringify(captured.input.protectedSpans) ||
          captured.input.binding.styleVersion !== context.binding.styleHash) { throw new Error('规则、写作方案或保护资料已更新，请重新预览') }
      }
      if (result.applied.length === 0) { await tx.commit(); return { changed: false, receipt: null } }
      const receipt = await this.write(tx, captured.token, captured.messageId, current, result.finalText, requestKey, 'edit')
      await this.archive(tx, receipt, current.text, requestJson, result, '')
      await tx.commit()
      return { changed: true, receipt }
    } catch (error) { return fail(tx, error) }
  }

  async undo(conversationId: string, editKey: string, currentToken: NarrativeBranchToken, revision: number,
    requestKey: string): Promise<ProseMessageCommit> {
    const token = JSON.parse(JSON.stringify(currentToken)) as NarrativeBranchToken
    if (!keyValid(editKey) || !keyValid(requestKey) || token.conversationId !== conversationId ||
      token.evidenceVersion === null || !Number.isSafeInteger(revision) || revision <= 0) { throw new Error('prose_store_invalid_undo') }
    const requestJson = JSON.stringify({ kind: 'undo', conversationId, editKey, token, revision })
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const prior = await this.batch(tx, conversationId, requestKey)
      if (prior !== undefined) { return await this.retry(tx, prior, requestJson) }
      const original = await this.batch(tx, conversationId, editKey)
      if (original === undefined || original.receipt.kind !== 'edit') { throw new Error('prose_store_missing_edit') }
      const used = await tx.querySql("SELECT request_key FROM prose_edit_batches WHERE conversation_id=? AND kind='undo' AND undo_of=?", [conversationId, editKey])
      try { if (used.goToFirstRow()) { throw new Error('prose_store_already_undone') } } finally { used.close() }
      await this.memory.checkToken(tx, token)
      await this.memory.checkToken(tx, original.receipt.token)
      const current = await this.message(tx, conversationId, original.receipt.messageId)
      if (current.revision !== revision || revision !== original.receipt.revision || current.text !== original.receipt.text) {
        throw new Error('prose_store_output_changed')
      }
      const request = JSON.parse(original.request) as EditRequest
      const session = new ProseRuleSession(request.task.input)
      const result = await session.accept(request.selectedIds, request.task.input.binding)
      if (JSON.stringify(result) !== original.result) { throw new Error('prose_store_archive_changed') }
      const restored = await session.undo(request.selectedIds, current.text, request.task.input.binding)
      const receipt = await this.write(tx, token, original.receipt.messageId, current, restored, requestKey, 'undo')
      await this.archive(tx, receipt, current.text, requestJson, result, editKey)
      await tx.commit()
      return { changed: true, receipt }
    } catch (error) { return fail(tx, error) }
  }

  private async message(tx: relationalStore.Transaction, conversationId: string, messageId: number): Promise<MessageVersion> {
    const rs = await tx.querySql(`SELECT m.content,v.revision,m.timestamp FROM messages m
      JOIN narrative_message_versions v ON v.message_id=m.id AND v.conversation_id=m.conversation_id AND v.is_current=1
      JOIN conversations c ON c.id=m.conversation_id
      WHERE m.conversation_id=? AND m.id=? AND m.role='assistant' AND m.is_error=0 AND c.deleted_at=0 AND m.content=v.content`,
      [conversationId, messageId])
    try {
      if (!rs.goToFirstRow()) { throw new Error('prose_store_message_unavailable') }
      return { text: rs.getString(0), revision: rs.getLong(1), timestamp: rs.getLong(2) }
    } finally { rs.close() }
  }

  private async batch(tx: relationalStore.Transaction, conversationId: string, requestKey: string): Promise<StoredBatch | undefined> {
    const rs = await tx.querySql(`SELECT request_json,result_json,receipt_json,undo_of,message_id,kind,source_revision,output_revision,
      source_hash,output_hash,request_hash FROM prose_edit_batches WHERE conversation_id=? AND request_key=?`, [conversationId, requestKey])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const receipt = JSON.parse(rs.getString(2)) as ProseMessageReceipt
      const result = JSON.parse(rs.getString(1)) as ProseEditResult
      if (receipt.conversationId !== conversationId || receipt.requestKey !== requestKey || receipt.token.conversationId !== conversationId ||
        receipt.messageId !== rs.getLong(4) || receipt.kind !== rs.getString(5) || receipt.sourceRevision !== rs.getLong(6) ||
        receipt.revision !== rs.getLong(7) || await proseTextHash(rs.getString(0)) !== rs.getString(10) ||
        typeof receipt.text !== 'string' || await proseTextHash(receipt.text) !== rs.getString(9) ||
        result.binding.conversationId !== conversationId || await proseTextHash(result.originalText) !== result.binding.sourceHash ||
        await proseTextHash(result.finalText) !== result.finalHash ||
        (receipt.kind === 'edit' ? result.originalText : result.finalText) === undefined ||
        (receipt.kind === 'edit' ? result.binding.sourceHash : result.finalHash) !== rs.getString(8) ||
        (receipt.kind === 'edit' ? result.finalText : result.originalText) !== receipt.text) { throw new Error('prose_store_archive_changed') }
      return { request: rs.getString(0), result: rs.getString(1), receipt, undoOf: rs.getString(3) }
    } finally { rs.close() }
  }

  private async retry(tx: relationalStore.Transaction, prior: StoredBatch, requestJson: string): Promise<ProseMessageCommit> {
    if (prior.request !== requestJson) { throw new Error('prose_store_key_reused') }
    await this.memory.checkToken(tx, prior.receipt.token)
    const current = await this.message(tx, prior.receipt.conversationId, prior.receipt.messageId)
    if (current.revision !== prior.receipt.revision || current.text !== prior.receipt.text) { throw new Error('prose_store_retry_stale') }
    await tx.commit()
    return { changed: true, receipt: prior.receipt }
  }

  private async write(tx: relationalStore.Transaction, token: NarrativeBranchToken, messageId: number, current: MessageVersion,
    text: string, requestKey: string, kind: 'edit' | 'undo'): Promise<ProseMessageReceipt> {
    await tx.execute('UPDATE messages SET content=?, timestamp=? WHERE conversation_id=? AND id=?',
      [text, Math.max(Date.now(), current.timestamp + 1), token.conversationId, messageId])
    const saved = await this.message(tx, token.conversationId, messageId)
    if (saved.text !== text || saved.revision !== current.revision + 1) { throw new Error('prose_store_write_mismatch') }
    // User edits remain eligible for memory; clear any legacy review flag.
    await tx.execute('DELETE FROM prose_memory_blocks WHERE conversation_id=? AND message_id=?', [token.conversationId, messageId])
    await tx.execute('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE conversation_id=? AND message_id=?)', [token.conversationId, messageId])
    await tx.execute('DELETE FROM rag_passages WHERE conversation_id=? AND message_id=?', [token.conversationId, messageId])
    const outputToken = await this.memory.readToken(tx, token.conversationId)
    outputToken.evidenceVersion = await this.memory.evidenceVersion(tx, token.storyId)
    return { requestKey, kind, conversationId: token.conversationId, messageId, sourceRevision: current.revision,
      revision: saved.revision, text: saved.text, token: outputToken }
  }

  private async archive(tx: relationalStore.Transaction, receipt: ProseMessageReceipt, source: string,
    request: string, result: ProseEditResult, undoOf: string): Promise<void> {
    await tx.insert('prose_edit_batches', { conversation_id: receipt.conversationId, request_key: receipt.requestKey,
      message_id: receipt.messageId, kind: receipt.kind, undo_of: undoOf, source_revision: receipt.sourceRevision,
      output_revision: receipt.revision, source_hash: await proseTextHash(source), output_hash: await proseTextHash(receipt.text),
      request_json: request, request_hash: await proseTextHash(request), result_json: JSON.stringify(result), receipt_json: JSON.stringify(receipt),
      origin: 'existing-message-version', created_at: Date.now() })
  }
}
