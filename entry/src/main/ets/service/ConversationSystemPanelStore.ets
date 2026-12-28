import { relationalStore } from '@kit.ArkData'

export async function ensureConversationSystemPanelSchema(db:relationalStore.RdbStore):Promise<void>{
  await db.executeSql('CREATE TABLE IF NOT EXISTS conversation_system_panels(conversation_id TEXT PRIMARY KEY,enabled INTEGER NOT NULL)')
  for(const action of ['INSERT','UPDATE']){
    await db.executeSql(`CREATE TRIGGER IF NOT EXISTS conversation_system_panels_guard_${action.toLowerCase()} BEFORE ${action} ON conversation_system_panels BEGIN
      SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM conversations WHERE id=NEW.conversation_id AND deleted_at=0)
        THEN RAISE(ABORT,'panel owner unavailable') END; END`)
  }
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS conversation_system_panels_remove AFTER DELETE ON conversations BEGIN
    DELETE FROM conversation_system_panels WHERE conversation_id=OLD.id; END`)
}

/** 独立会话开关，不与头像、背景或其他会话的设置相互覆盖。 */
export class ConversationSystemPanelStore {
  private readonly db:relationalStore.RdbStore
  constructor(db:relationalStore.RdbStore){this.db=db}
  async get(conversationId:string):Promise<boolean|undefined>{
    const rows=await this.db.querySql(`SELECT p.enabled FROM conversations c LEFT JOIN conversation_system_panels p ON p.conversation_id=c.id
      WHERE c.id=? AND c.deleted_at=0`,[conversationId])
    try{
      if(!rows.goToFirstRow()){throw new Error('会话不存在或已删除')}
      return rows.isColumnNull(0)?undefined:rows.getLong(0)!==0
    }finally{rows.close()}
  }
  async save(conversationId:string,enabled:boolean):Promise<void>{
    await this.db.executeSql('INSERT OR REPLACE INTO conversation_system_panels(conversation_id,enabled) VALUES (?,?)',[conversationId,enabled?1:0])
  }
}
