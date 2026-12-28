import { relationalStore } from '@kit.ArkData'
import { AiCallRecord,AiCallContext,AiCallAudit,copyAiCallContext } from '../model/AiCallRecord'

export async function ensureAiCallSchema(db:relationalStore.RdbStore):Promise<void>{
  await db.executeSql(`CREATE TABLE IF NOT EXISTS ai_call_records(id TEXT PRIMARY KEY,conversation_id TEXT NOT NULL,
    story_id TEXT NOT NULL,source_id TEXT NOT NULL,started_at INTEGER NOT NULL,record_json TEXT NOT NULL,writing_style_id TEXT NOT NULL DEFAULT '')`)
  const columns=await db.querySql('PRAGMA table_info(ai_call_records)');let hasStyle=false
  try{if(columns.goToFirstRow()){do{if(columns.getString(1)==='writing_style_id'){hasStyle=true}}while(columns.goToNextRow())}}finally{columns.close()}
  if(!hasStyle){await db.executeSql("ALTER TABLE ai_call_records ADD COLUMN writing_style_id TEXT NOT NULL DEFAULT ''")}
  await db.executeSql('CREATE INDEX IF NOT EXISTS ai_calls_writing_style ON ai_call_records(writing_style_id,started_at DESC)')
  const library=await db.querySql("SELECT name FROM sqlite_master WHERE type='table' AND name='writing_style_library'");let hasLibrary=false
  try{hasLibrary=library.goToFirstRow()}finally{library.close()}
  if(hasLibrary){await db.executeSql(`CREATE TRIGGER IF NOT EXISTS ai_calls_delete_style AFTER DELETE ON writing_style_library BEGIN
    DELETE FROM ai_call_records WHERE writing_style_id=OLD.id; END`)}
  await db.executeSql('CREATE INDEX IF NOT EXISTS ai_calls_conversation ON ai_call_records(conversation_id,started_at DESC)')
  await db.executeSql('CREATE INDEX IF NOT EXISTS ai_calls_source ON ai_call_records(story_id,source_id,started_at DESC)')
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS ai_calls_delete_conversation AFTER DELETE ON conversations BEGIN
    DELETE FROM ai_call_records WHERE conversation_id=OLD.id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS ai_calls_soft_delete AFTER UPDATE OF deleted_at ON conversations WHEN NEW.deleted_at<>0 BEGIN
    DELETE FROM ai_call_records WHERE conversation_id=NEW.id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS ai_calls_delete_story AFTER DELETE ON stories BEGIN
    DELETE FROM ai_call_records WHERE story_id=OLD.id; END`)
}
class BoundAiCallAudit implements AiCallAudit {
  private readonly store:AiCallStore
  private readonly context:AiCallContext
  constructor(store:AiCallStore,context:AiCallContext){this.store=store;this.context=copyAiCallContext(context)}
  get replyInspectionConversation(): string { return this.context.conversationId }

  async record(value:AiCallRecord):Promise<void>{
    const extra=value.context.references
    value.context=copyAiCallContext(this.context)
    for(const ref of extra){if(!value.context.references.some((r)=>JSON.stringify(r)===JSON.stringify(ref))){value.context.references.push(ref)}}
    await this.store.save(value)
  }
}
export class AiCallStore {
  private readonly db:relationalStore.RdbStore
  constructor(db:relationalStore.RdbStore){this.db=db}
  bind(context:AiCallContext):AiCallAudit{return new BoundAiCallAudit(this,context)}
  async save(record:AiCallRecord):Promise<void>{
    const ctx=record.context
    const styleId=ctx.writingStyleId??''
    if(!record.id||(!ctx.conversationId&&!ctx.storyId&&!styleId)){throw new Error('调用记录缺少归属')}
    if(styleId&&(ctx.conversationId||ctx.storyId)){throw new Error('全局文风调用不能混用会话或背景归属')}
    // INSERT ... SELECT is atomic with owner validation: deleting a conversation cannot recreate its audit trail.
    const guard=styleId?'EXISTS(SELECT 1 FROM writing_style_library WHERE id=?)':ctx.conversationId?"EXISTS(SELECT 1 FROM conversations WHERE id=? AND story_id=? AND deleted_at=0)":
      "EXISTS(SELECT 1 FROM stories WHERE id=? AND deleted_at=0)"
    const owners:relationalStore.ValueType[]=styleId?[styleId]:ctx.conversationId?[ctx.conversationId,ctx.storyId]:[ctx.storyId]
    await this.db.executeSql(`INSERT OR REPLACE INTO ai_call_records(id,conversation_id,story_id,source_id,started_at,record_json,writing_style_id)
      SELECT ?,?,?,?,?,?,? WHERE ${guard}`,[record.id,ctx.conversationId,ctx.storyId,ctx.sourceId,record.startedAt,JSON.stringify(record),styleId,...owners])
  }
  async list(context:AiCallContext,before?:AiCallRecord):Promise<AiCallRecord[]>{
    const styleId=context.writingStyleId??''
    if(styleId&&(context.conversationId||context.storyId)){throw new Error('全局文风调用不能混用会话或背景归属')}
    if(!styleId&&!context.conversationId&&(!context.storyId||!context.sourceId)){throw new Error('请选择文风、会话或背景来源')}
    const owner=styleId?"writing_style_id=? AND EXISTS(SELECT 1 FROM writing_style_library WHERE id=?)":context.conversationId?"conversation_id=? AND EXISTS(SELECT 1 FROM conversations WHERE id=? AND deleted_at=0)":
      "conversation_id='' AND story_id=? AND source_id=? AND EXISTS(SELECT 1 FROM stories WHERE id=? AND deleted_at=0)"
    const args:relationalStore.ValueType[]=styleId?[styleId,styleId]:context.conversationId?[context.conversationId,context.conversationId]:[context.storyId,context.sourceId,context.storyId]
    if(before!==undefined){args.push(before.startedAt,before.startedAt,before.id)}
    const rs=await this.db.querySql(`SELECT record_json FROM ai_call_records WHERE ${owner}${before!==undefined?' AND (started_at<? OR (started_at=? AND id<?))':''} ORDER BY started_at DESC,id DESC LIMIT 100`,args)
    const rows:AiCallRecord[]=[]
    try{if(rs.goToFirstRow()){do{rows.push(JSON.parse(rs.getString(0)) as AiCallRecord)}while(rs.goToNextRow())}}finally{rs.close()}
    return rows
  }
}
