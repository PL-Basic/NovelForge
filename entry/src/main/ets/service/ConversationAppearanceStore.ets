import { relationalStore } from '@kit.ArkData'
import { ConversationAppearance } from '../model/ConversationAppearance'

export async function ensureConversationAppearanceSchema(db:relationalStore.RdbStore):Promise<void>{
  await db.executeSql(`CREATE TABLE IF NOT EXISTS conversation_appearance(
    conversation_id TEXT PRIMARY KEY,user_avatar TEXT NOT NULL DEFAULT '',assistant_avatar TEXT NOT NULL DEFAULT '',
    background_image TEXT NOT NULL DEFAULT '',background_color TEXT NOT NULL DEFAULT '',bubble_transparency INTEGER NOT NULL DEFAULT 0)`)
  await db.executeSql('CREATE TABLE IF NOT EXISTS conversation_appearance_migrations(name TEXT PRIMARY KEY)')
  for(const action of ['INSERT','UPDATE']){
    await db.executeSql(`CREATE TRIGGER IF NOT EXISTS conversation_appearance_guard_${action.toLowerCase()} BEFORE ${action} ON conversation_appearance BEGIN
      SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM conversations WHERE id=NEW.conversation_id AND deleted_at=0)
        THEN RAISE(ABORT,'appearance owner unavailable') END; END`)
  }
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS conversation_appearance_remove AFTER DELETE ON conversations BEGIN
    DELETE FROM conversation_appearance WHERE conversation_id=OLD.id; END`)
}

function appearanceValues(value:ConversationAppearance):Array<string|number>{
  if(![value.userAvatar,value.assistantAvatar,value.backgroundImage,value.backgroundColor].every((s)=>typeof s==='string')||
    (value.backgroundColor!==''&&!/^#[0-9a-fA-F]{6}$/.test(value.backgroundColor))||
    !Number.isInteger(value.bubbleTransparency)||value.bubbleTransparency<0||value.bubbleTransparency>100){throw new Error('会话外观设置无效')}
  return [value.userAvatar,value.assistantAvatar,value.backgroundImage,value.backgroundColor,value.bubbleTransparency]
}

/** One owner per row. Missing settings mean defaults, never another session/global image. */
export class ConversationAppearanceStore {
  private readonly db:relationalStore.RdbStore
  constructor(db:relationalStore.RdbStore){this.db=db}
  async get(conversationId:string):Promise<ConversationAppearance>{
    const rows=await this.db.querySql(`SELECT a.user_avatar,a.assistant_avatar,a.background_image,a.background_color,a.bubble_transparency
      FROM conversations c LEFT JOIN conversation_appearance a ON a.conversation_id=c.id WHERE c.id=? AND c.deleted_at=0`,[conversationId])
    try{
      if(!rows.goToFirstRow()){throw new Error('会话不存在或已删除')}
      const result=new ConversationAppearance()
      if(!rows.isColumnNull(0)){
        result.userAvatar=rows.getString(0);result.assistantAvatar=rows.getString(1);result.backgroundImage=rows.getString(2)
        result.backgroundColor=rows.getString(3);result.bubbleTransparency=rows.getLong(4)
      }
      return result
    }finally{rows.close()}
  }
  async save(conversationId:string,value:ConversationAppearance):Promise<void>{
    const values:Array<string|number>=[conversationId,...appearanceValues(value)]
    // The owner guard and this single write are atomic, including deletion races.
    await this.db.executeSql(`INSERT OR REPLACE INTO conversation_appearance
      (conversation_id,user_avatar,assistant_avatar,background_image,background_color,bubble_transparency) VALUES (?,?,?,?,?,?)`,values)
  }
  /** Snapshot old global settings once for existing owners. Future sessions start empty. */
  async migrateLegacy(value:ConversationAppearance):Promise<void>{
    const values=appearanceValues(value),tx=await this.db.createTransaction({transactionType:relationalStore.TransactionType.IMMEDIATE})
    try{
      const done=await tx.querySql("SELECT name FROM conversation_appearance_migrations WHERE name='global_to_sessions_v1'")
      let migrated=false;try{migrated=done.goToFirstRow()}finally{done.close()}
      if(!migrated){
        await tx.execute(`INSERT OR IGNORE INTO conversation_appearance
          (conversation_id,user_avatar,assistant_avatar,background_image,background_color,bubble_transparency)
          SELECT id,?,?,?,?,? FROM conversations WHERE deleted_at=0`,values)
        await tx.execute("INSERT INTO conversation_appearance_migrations(name) VALUES ('global_to_sessions_v1')")
      }
      await tx.commit()
    }catch(error){await tx.rollback();throw error as Error}
  }
}
