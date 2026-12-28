import { relationalStore } from '@kit.ArkData'
import { KnowledgeLoopSettings,validateKnowledgeLoopSettings } from '../model/KnowledgeLoopSettings'
export async function ensureKnowledgeLoopSettingsSchema(db:relationalStore.RdbStore):Promise<void>{
  await db.executeSql('CREATE TABLE IF NOT EXISTS conversation_knowledge_settings(conversation_id TEXT PRIMARY KEY,settings_json TEXT NOT NULL)')
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS knowledge_settings_delete AFTER DELETE ON conversations BEGIN
    DELETE FROM conversation_knowledge_settings WHERE conversation_id=OLD.id; END`)
}
export class KnowledgeLoopSettingsStore {
  private readonly db:relationalStore.RdbStore
  constructor(db:relationalStore.RdbStore){this.db=db}
  async get(id:string):Promise<KnowledgeLoopSettings>{
    const rows=await this.db.querySql(`SELECT settings.settings_json FROM conversations c LEFT JOIN conversation_knowledge_settings settings ON settings.conversation_id=c.id
      WHERE c.id=? AND c.deleted_at=0`,[id])
    try{if(!rows.goToFirstRow()){throw new Error('会话不存在或已删除')}
      return rows.isColumnNull(0)?new KnowledgeLoopSettings():validateKnowledgeLoopSettings(JSON.parse(rows.getString(0)) as KnowledgeLoopSettings)
    }finally{rows.close()}
  }
  async save(id:string,value:KnowledgeLoopSettings):Promise<void>{
    const copy=validateKnowledgeLoopSettings(value)
    const tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{const owner=await tx.querySql('SELECT id FROM conversations WHERE id=? AND deleted_at=0',[id])
      try{if(!owner.goToFirstRow()){throw new Error('会话不存在或已删除')}}finally{owner.close()}
      await tx.execute('INSERT OR REPLACE INTO conversation_knowledge_settings(conversation_id,settings_json) VALUES(?,?)',[id,JSON.stringify(copy)])
      await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
}
