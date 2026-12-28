import { relationalStore } from '@kit.ArkData'

/** 人物库可先于会话页打开；已有完整旧库时也必须先完成范围修复。 */
export async function ensureCharacterLibraryIsolation(db:relationalStore.RdbStore):Promise<void>{
  const tables=await db.querySql("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name IN ('conversations','narrative_branches','conversation_character_links','world_cards')")
  let ready=false;try{tables.goToFirstRow();ready=tables.getLong(0)===4}finally{tables.close()}
  if(!ready){return}
  const tx=await db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
  try{await ensureConversationLocalCast(tx);await tx.commit()}
  catch(error){await tx.rollback();throw new Error(error instanceof Error?error.message:String(error))}
}

/** 会话私有人物资料，与用户的可复用人物库分表；不会向其他背景传播。 */
export async function ensureConversationLocalCast(tx: relationalStore.Transaction): Promise<void> {
  const columns=await tx.querySql('PRAGMA table_info(global_characters)')
  let hasSource=false
  try{if(columns.goToFirstRow()){do{if(columns.getString(1)==='source_json'){hasSource=true}}while(columns.goToNextRow())}}finally{columns.close()}
  if(!hasSource){await tx.execute("ALTER TABLE global_characters ADD COLUMN source_json TEXT NOT NULL DEFAULT ''")}
  await tx.execute(`CREATE TABLE IF NOT EXISTS conversation_local_cast (
    id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, card_id INTEGER NOT NULL,
    data_json TEXT NOT NULL, UNIQUE(conversation_id,card_id))`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS local_cast_owner BEFORE INSERT ON conversation_local_cast BEGIN
    SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM conversations WHERE id=NEW.conversation_id AND deleted_at=0)
      THEN RAISE(ABORT,'local cast owner unavailable') END; END`)
  await tx.execute(`CREATE TRIGGER IF NOT EXISTS local_cast_remove AFTER DELETE ON conversations BEGIN
    DELETE FROM conversation_local_cast WHERE conversation_id=OLD.id; END`)
  for (const action of ['INSERT', 'UPDATE', 'DELETE']) {
    const row = action === 'DELETE' ? 'OLD' : 'NEW'
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS local_cast_${action.toLowerCase()} AFTER ${action} ON conversation_local_cast BEGIN
      UPDATE narrative_branches SET version=version+1 WHERE conversation_id=${row}.conversation_id; END`)
  }
}
