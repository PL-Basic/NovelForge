import { relationalStore } from '@kit.ArkData'
import { ContextAssistantSettings, ContextAssistantRun, ContextSelectionInput, ContextObjectOption, ContextSelection, validateContextAssistantSettings } from '../model/ContextAssistant'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'
import { MessageDependency } from '../model/NarrativeFact'
import { plotRootIn } from './NarrativePlotBranch'

export async function ensureContextAssistantSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await tx.execute(`CREATE TABLE IF NOT EXISTS context_assistant_settings(id INTEGER PRIMARY KEY CHECK(id=1),settings_json TEXT NOT NULL)`)
    await tx.execute(`INSERT OR IGNORE INTO context_assistant_settings(id,settings_json) VALUES(1,?)`, [JSON.stringify(new ContextAssistantSettings())])
    const oldWait=await tx.querySql('SELECT settings_json FROM context_assistant_settings WHERE id=1')
    try{if(oldWait.goToFirstRow()){
      const settings=JSON.parse(oldWait.getString(0)) as ContextAssistantSettings
      if(settings.waitPolicyVersion===undefined){
        if(settings.timeoutSeconds===30){settings.timeoutSeconds=0}
        settings.waitPolicyVersion=1;settings.revision++
        await tx.execute('UPDATE context_assistant_settings SET settings_json=? WHERE id=1',[JSON.stringify(settings)])
      }
    }}finally{oldWait.close()}
    await tx.execute(`CREATE TABLE IF NOT EXISTS context_assistant_runs(id INTEGER PRIMARY KEY AUTOINCREMENT,conversation_id TEXT NOT NULL,
      input_id INTEGER NOT NULL,input_revision INTEGER NOT NULL,branch_id TEXT NOT NULL,branch_version INTEGER NOT NULL,evidence_version INTEGER,
      settings_revision INTEGER NOT NULL,status TEXT NOT NULL,model TEXT NOT NULL,created_at INTEGER NOT NULL,day_key TEXT NOT NULL,
      milliseconds INTEGER NOT NULL DEFAULT 0,input_chars INTEGER NOT NULL,output_chars INTEGER NOT NULL DEFAULT 0,
      selection_json TEXT NOT NULL DEFAULT '',note TEXT NOT NULL DEFAULT '')`)
    const columns=await tx.querySql('PRAGMA table_info(context_assistant_runs)');let hasParent=false
    try{if(columns.goToFirstRow()){do{if(columns.getString(1)==='parent_run_id'){hasParent=true}}while(columns.goToNextRow())}}finally{columns.close()}
    if(!hasParent){await tx.execute('ALTER TABLE context_assistant_runs ADD COLUMN parent_run_id INTEGER NOT NULL DEFAULT 0')}
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_context_assistant_parent ON context_assistant_runs(parent_run_id,id)')
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_context_assistant_day ON context_assistant_runs(day_key,status)')
    await tx.execute('CREATE INDEX IF NOT EXISTS idx_context_assistant_input ON context_assistant_runs(conversation_id,input_id,input_revision,branch_version,settings_revision)')
    await tx.execute('CREATE TABLE IF NOT EXISTS context_assistant_daily(day_key TEXT PRIMARY KEY,requests INTEGER NOT NULL)')
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS context_assistant_conversation_delete AFTER DELETE ON conversations BEGIN
      DELETE FROM context_assistant_runs WHERE conversation_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_auto_retract AFTER UPDATE OF status ON auto_memory_turns WHEN NEW.status!='active'
      BEGIN UPDATE narrative_plot_nodes SET status='retracted' WHERE origin='automatic' AND reference_id=OLD.id; END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS plot_auto_delete AFTER DELETE ON auto_memory_turns
      BEGIN UPDATE narrative_plot_nodes SET status='retracted' WHERE origin='automatic' AND reference_id=OLD.id; END`)
    await tx.commit()
  } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : '资料助手初始化失败') }
}

/** Settings contain only a saved connection ID. Keys remain in the existing encrypted repository. */
export class ContextAssistantStore {
  private readonly db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }
  async settings(): Promise<ContextAssistantSettings> {
    const rows = await this.db.querySql('SELECT settings_json FROM context_assistant_settings WHERE id=1')
    try { if (!rows.goToFirstRow()) { throw new Error('资料助手尚未初始化') }; return validateContextAssistantSettings(JSON.parse(rows.getString(0)) as ContextAssistantSettings) }
    finally { rows.close() }
  }
  async saveSettings(value: ContextAssistantSettings): Promise<void> {
    const copy = validateContextAssistantSettings(value)
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const row = await tx.querySql('SELECT settings_json FROM context_assistant_settings WHERE id=1')
      try { if (!row.goToFirstRow()) { throw new Error('资料助手设置不可用') }; copy.revision = (JSON.parse(row.getString(0)) as ContextAssistantSettings).revision + 1 } finally { row.close() }
      await tx.execute('UPDATE context_assistant_settings SET settings_json=? WHERE id=1', [JSON.stringify(copy)]); await tx.commit()
    } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : '资料助手设置未能保存') }
  }
  async input(conversationId: string, question: string): Promise<ContextSelectionInput> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const memory = new NarrativeMemoryStore(this.db); const input = new ContextSelectionInput()
      input.token = await memory.readToken(tx, conversationId); input.token.evidenceVersion = await memory.evidenceVersion(tx, input.token.storyId)
      input.plotNode=await plotRootIn(tx,input.token)
      const scene = await tx.querySql("SELECT id FROM narrative_scenes WHERE conversation_id=? AND status='active' ORDER BY version DESC LIMIT 1", [conversationId])
      try { if (!scene.goToFirstRow()) { throw new Error('请先在 AI 分工中设置一次场景与角色，之后资料助手会自动选资料；不会把全书直接交给人物') }; input.sceneId = scene.getLong(0) } finally { scene.close() }
      const latest = await tx.querySql(`SELECT m.id,m.content,v.revision FROM messages m JOIN narrative_message_versions v ON v.message_id=m.id
        AND v.conversation_id=m.conversation_id AND v.is_current=1 WHERE m.conversation_id=? AND m.role='user' AND m.is_error=0 ORDER BY m.id DESC LIMIT 1`, [conversationId])
      try {
        if (!latest.goToFirstRow() || latest.getString(1).trim() !== question.trim()) { throw new Error('本轮用户发言已变化') }
        input.inputMessageId = latest.getLong(0); input.inputRevision = latest.getLong(2); input.question = question.slice(0, 6000)
      } finally { latest.close() }
      const history = await tx.querySql('SELECT content FROM messages WHERE conversation_id=? AND is_error=0 ORDER BY id DESC LIMIT 4', [conversationId])
      try { if (history.goToFirstRow()) { do { input.recent.unshift(history.getString(0).slice(0, 800)) } while (history.goToNextRow()) } } finally { history.close() }
      const terms = `${question.slice(0, 6000)}\n${input.recent.join('\n')}`
      const objects = await tx.querySql(`SELECT id,object_type,canonical_name,aliases FROM story_objects WHERE story_id=? AND is_confirmed=1 AND status='confirmed'
        AND NOT EXISTS(SELECT 1 FROM narrative_cast_identities private_owner WHERE private_owner.object_id=story_objects.id AND private_owner.conversation_id!=?)
        ORDER BY CASE WHEN INSTR(?,canonical_name)>0 THEN 0 WHEN id IN(SELECT object_id FROM narrative_scene_actors WHERE scene_id=?) THEN 1 ELSE 2 END,id LIMIT 64`, [input.token.storyId, conversationId, terms, input.sceneId])
      try { if (objects.goToFirstRow()) { do {
        const option = new ContextObjectOption(); option.id = objects.getLong(0); option.type = objects.getString(1)
        option.name = objects.getString(2).slice(0, 100); option.aliases = objects.getString(3).slice(0, 100); input.objects.push(option)
      } while (objects.goToNextRow()) } } finally { objects.close() }
      await tx.commit(); return input
    } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : '资料助手输入未能读取') }
  }
  /** Reserve before network I/O; failed/cancelled/unknown attempts count conservatively. No write transaction spans the network. */
  async reserve(input: ContextSelectionInput, settings: ContextAssistantSettings, model: string, inputChars: number, parentRunId: number = 0): Promise<number> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await new NarrativeMemoryStore(this.db).checkToken(tx, input.token)
      const current = await tx.querySql('SELECT settings_json FROM context_assistant_settings WHERE id=1')
      try { if (!current.goToFirstRow()) { throw new Error('资料助手设置不可用') }; const saved = JSON.parse(current.getString(0)) as ContextAssistantSettings
        if (!saved.enabled || saved.revision !== settings.revision) { throw new Error('资料助手设置已变化') } } finally { current.close() }
      const day = this.dayKey(); const count = await tx.querySql('SELECT requests FROM context_assistant_daily WHERE day_key=?', [day])
      try { if (count.goToFirstRow() && count.getLong(0) >= settings.dailyLimit) { throw new Error('资料助手已达到今日调用上限') } } finally { count.close() }
      if(parentRunId===0){
        const duplicate = await tx.querySql(`SELECT id FROM context_assistant_runs WHERE conversation_id=? AND input_id=? AND input_revision=?
          AND branch_version=? AND settings_revision=? AND status IN('pending','completed') LIMIT 1`, [input.token.conversationId,input.inputMessageId,input.inputRevision,input.token.version,settings.revision])
        try { if (duplicate.goToFirstRow()) { throw new Error('本轮资料判断已有请求在处理，未重复调用') } } finally { duplicate.close() }
      }else{
        if(!Number.isSafeInteger(parentRunId) || parentRunId<1 || !settings.fallbackProfileId){throw new Error('备用资料请求缺少主请求')}
        const parent=await tx.querySql(`SELECT id FROM context_assistant_runs WHERE id=? AND parent_run_id=0 AND status='pending'
          AND conversation_id=? AND input_id=? AND input_revision=? AND branch_id=? AND branch_version=? AND evidence_version IS ? AND settings_revision=?
          AND NOT EXISTS(SELECT 1 FROM context_assistant_runs child WHERE child.parent_run_id=?)`,
          [parentRunId,input.token.conversationId,input.inputMessageId,input.inputRevision,input.token.branchId,input.token.version,input.token.evidenceVersion,settings.revision,parentRunId])
        try{if(!parent.goToFirstRow()){throw new Error('主请求已变化或已切换过备用，未重复调用')}}finally{parent.close()}
      }
      const id = await tx.insert('context_assistant_runs', { conversation_id: input.token.conversationId,input_id: input.inputMessageId,
        input_revision: input.inputRevision,branch_id: input.token.branchId,branch_version: input.token.version,evidence_version: input.token.evidenceVersion,
        settings_revision: settings.revision,status:'pending',model:model,created_at:Date.now(),day_key:day,input_chars:inputChars,parent_run_id:parentRunId })
      await tx.execute('INSERT OR IGNORE INTO context_assistant_daily(day_key,requests) VALUES(?,0)', [day])
      await tx.execute('UPDATE context_assistant_daily SET requests=requests+1 WHERE day_key=?', [day])
      await tx.commit(); return id
    } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : '资料助手请求未能预留') }
  }
  async finish(id: number, input: ContextSelectionInput, selection: ContextSelection | undefined, elapsed: number, outputChars: number, note: string, raw: string = ''): Promise<void> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      if (selection !== undefined) {
        await new NarrativeMemoryStore(this.db).checkToken(tx, input.token)
        const current=await tx.querySql(`SELECT s.settings_json FROM context_assistant_settings s JOIN context_assistant_runs r ON r.id=? WHERE s.id=1`,[id])
        try{if(!current.goToFirstRow()){throw new Error('资料判断记录已删除')}
          const saved=JSON.parse(current.getString(0)) as ContextAssistantSettings
          const run=await tx.querySql('SELECT settings_revision,status FROM context_assistant_runs WHERE id=?',[id])
          try{if(!run.goToFirstRow() || !saved.enabled || saved.revision!==run.getLong(0) || run.getString(1)!=='pending'){throw new Error('资料助手设置或请求状态已变化')}}finally{run.close()}
        }finally{current.close()}
      }
      await tx.execute(`UPDATE context_assistant_runs SET status=?,milliseconds=?,output_chars=?,selection_json=?,note=? WHERE id=? AND status='pending'`,
        [selection === undefined ? 'failed' : 'completed',elapsed,outputChars,selection === undefined ? raw : JSON.stringify(selection),note,id])
      await tx.commit()
    } catch (error) { await tx.rollback(); throw new Error(error instanceof Error ? error.message : '资料助手结果未能保存') }
  }
  async cached(input: ContextSelectionInput, settings: ContextAssistantSettings): Promise<ContextSelection | undefined> {
    const row = await this.db.querySql(`SELECT selection_json FROM context_assistant_runs WHERE conversation_id=? AND input_id=? AND input_revision=?
      AND branch_id=? AND branch_version=? AND evidence_version=? AND settings_revision=? AND status='completed' ORDER BY id DESC LIMIT 1`,
      [input.token.conversationId,input.inputMessageId,input.inputRevision,input.token.branchId,input.token.version,input.token.evidenceVersion ?? -1,settings.revision])
    try { return row.goToFirstRow() ? JSON.parse(row.getString(0)) as ContextSelection : undefined } finally { row.close() }
  }
  async assertSelection(tx: relationalStore.Transaction, selection: ContextSelection, conversationId: string): Promise<void> {
    if (selection.conversationId !== conversationId) { throw new Error('资料选择不属于当前会话') }
    const dependency = new MessageDependency(selection.inputMessageId, selection.inputRevision)
    const token=await new NarrativeMemoryStore(this.db).readToken(tx,conversationId)
    const scene=await tx.querySql("SELECT id FROM narrative_scenes WHERE conversation_id=? AND status='active' ORDER BY version DESC LIMIT 1",[conversationId])
    try{if(!scene.goToFirstRow() || scene.getLong(0)!==selection.sceneId || token.storyTime!==selection.storyTime){throw new Error('资料选择对应的场景或时点已变化')}}finally{scene.close()}
    if (await new NarrativeMemoryStore(this.db).checkDependency(tx,conversationId,dependency) !== 'user') { throw new Error('资料选择来源已失效') }
    const latest = await tx.querySql(`SELECT b.branch_id,(SELECT MAX(id) FROM messages WHERE conversation_id=? AND role='user' AND is_error=0),v.version
      FROM narrative_branches b LEFT JOIN narrative_story_versions v ON v.story_id=b.story_id WHERE b.conversation_id=?`, [conversationId,conversationId])
    try { if (!latest.goToFirstRow() || latest.getString(0) !== selection.branchId || latest.getLong(1) !== selection.inputMessageId ||
      (selection.evidenceVersion !== null && latest.getLong(2) !== selection.evidenceVersion)) { throw new Error('资料选择来源、分支或原文已变化') } } finally { latest.close() }
  }
  async recent(): Promise<ContextAssistantRun[]> {
    const row = await this.db.querySql(`SELECT id,status,model,created_at,milliseconds,input_chars,output_chars,selection_json,note,parent_run_id FROM context_assistant_runs ORDER BY id DESC LIMIT 20`)
    const values: ContextAssistantRun[] = []
    try { if (row.goToFirstRow()) { do {
      const value = new ContextAssistantRun(); value.id = row.getLong(0); value.status = row.getString(1); value.model = row.getString(2)
      value.createdAt = row.getLong(3); value.milliseconds = row.getLong(4); value.inputChars = row.getLong(5); value.outputChars = row.getLong(6)
      value.selection = row.getString(7); value.note = row.getString(8);value.parentRunId=row.getLong(9); values.push(value)
    } while (row.goToNextRow()) } } finally { row.close() }
    return values
  }
  async todayCount(): Promise<number> {
    const row = await this.db.querySql('SELECT requests FROM context_assistant_daily WHERE day_key=?', [this.dayKey()])
    try { return row.goToFirstRow() ? row.getLong(0) : 0 } finally { row.close() }
  }
  async clearStalled(): Promise<void> {
    // Explicit recovery only. Never reissue a request whose provider-side outcome is unknown.
    await this.db.executeSql(`UPDATE context_assistant_runs SET status='failed',note='用户清理中断记录；调用额度不返还，未自动重试'
      WHERE status='pending' AND created_at<?`,[Date.now()-120000])
  }
  private dayKey(): string { const now = new Date(); return `${now.getFullYear()}-${now.getMonth()+1}-${now.getDate()}` }
}
