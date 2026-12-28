import { relationalStore } from '@kit.ArkData'
import { BusinessError } from '@kit.BasicServicesKit'

const pendingDeletions: Map<string, Promise<void>> = new Map()

/** Leading child-key indexes also serve foreign-key checks when a parent is deleted. */
export async function ensureResourceDeletionIndexes(db: relationalStore.RdbStore): Promise<void> {
  for (const column of ['character_id', 'character_state_id', 'location_id', 'event_id']) {
    await db.executeSql(`CREATE INDEX IF NOT EXISTS idx_delete_timeline_${column} ON timeline(${column})`)
  }
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_delete_character_states_owner ON character_states(character_id)')
  for (const column of ['object_id', 'chunk_id']) {
    await db.executeSql(`CREATE INDEX IF NOT EXISTS idx_delete_mentions_${column} ON object_mentions(${column})`)
  }
  for (const column of ['subject_object_id', 'object_object_id', 'evidence_mention_id']) {
    await db.executeSql(`CREATE INDEX IF NOT EXISTS idx_delete_relations_${column} ON object_relations(${column})`)
  }
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_delete_object_states_owner ON object_states(object_id)')
}

/** Same-file deletes queue without blocking the UI. Only lock acquisition is retried. */
export async function deleteAtomically(scope: string, db: relationalStore.RdbStore,
  action: (tx: relationalStore.Transaction) => Promise<void>): Promise<void> {
  const previous = pendingDeletions.get(scope) ?? Promise.resolve()
  const pending = previous.catch(() => {}).then(async () => {
    const tx = await acquireDeletionTransaction(db)
    try { await action(tx); await tx.commit() }
    catch (error) {
      try { await tx.rollback() }
      catch (_) { throw new Error('删除未完成，且回滚未确认；请重新打开资料库检查后再操作') }
      throw error as Error
    }
  })
  pendingDeletions.set(scope, pending)
  try { await pending }
  finally { if (pendingDeletions.get(scope) === pending) { pendingDeletions.delete(scope) } }
}

async function acquireDeletionTransaction(db: relationalStore.RdbStore): Promise<relationalStore.Transaction> {
  for (let attempt = 0; ; attempt++) {
    try { return await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE }) }
    catch (error) {
      const code = (error as BusinessError).code
      if (attempt >= 3 || (code !== 14800015 && code !== 14800024 && code !== 14800025)) { throw error as Error }
      await new Promise<void>((resolve) => { setTimeout(resolve, 100 * (attempt + 1)) })
    }
  }
}

export function deletionFailureMessage(error: Object): string {
  const code = (error as BusinessError).code
  if (code === 14800015 || code === 14800024 || code === 14800025) { return '资料库正在处理其他操作，请稍后再试；本次删除未完成' }
  if (code === 14800029) { return '手机存储空间不足，删除未完成，请腾出空间后重试' }
  return `删除失败：${error instanceof Error ? error.message : String(error)}`
}
