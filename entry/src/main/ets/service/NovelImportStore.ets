import { relationalStore } from '@kit.ArkData'
import { canTransitionImportStatus, NovelImportStatus, NovelImportTask } from '../model/NovelImportTask'

export async function ensureNovelImportSchema(db: relationalStore.RdbStore): Promise<void> {
  await db.executeSql(
    'CREATE TABLE IF NOT EXISTS novel_import_tasks (id TEXT PRIMARY KEY, story_id TEXT NOT NULL, file_name TEXT NOT NULL, source_uri TEXT NOT NULL, status TEXT NOT NULL, total_chunks INTEGER NOT NULL DEFAULT 0, processed_chunks INTEGER NOT NULL DEFAULT 0, current_chunk INTEGER NOT NULL DEFAULT 0, error_message TEXT NOT NULL DEFAULT \'\', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
  )
  await db.executeSql('CREATE INDEX IF NOT EXISTS idx_import_story ON novel_import_tasks(story_id, status)')
  await db.executeSql('CREATE TABLE IF NOT EXISTS hidden_import_history (task_id TEXT PRIMARY KEY)')
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS restore_running_import AFTER UPDATE OF status ON novel_import_tasks
    WHEN NEW.status IN ('queued','processing','paused') BEGIN DELETE FROM hidden_import_history WHERE task_id=NEW.id; END`)
  await db.executeSql(`CREATE TRIGGER IF NOT EXISTS remove_import_history AFTER DELETE ON novel_import_tasks
    BEGIN DELETE FROM hidden_import_history WHERE task_id=OLD.id; END`)
}

/** 保存小说导入任务和分块检查点，支持应用重启后继续处理。 */
export class NovelImportStore {
  private readonly context: Context
  private readonly storeName: string
  private database: relationalStore.RdbStore | undefined

  constructor(context: Context, storeName: string = 'novelforge.db') {
    if (!/^[a-zA-Z0-9_-]+\.db$/.test(storeName)) { throw new Error('数据库名称无效') }
    this.context = context
    this.storeName = storeName
  }

  async init(): Promise<void> {
    if (this.database !== undefined) {
      return
    }
    const config: relationalStore.StoreConfig = {
      name: this.storeName,
      securityLevel: relationalStore.SecurityLevel.S1
    }
    this.database = await relationalStore.getRdbStore(this.context, config)
    await ensureNovelImportSchema(this.database)
  }

  async createTask(storyId: string, fileName: string, sourceUri: string): Promise<NovelImportTask> {
    const database = await this.getDatabase()
    const now = Date.now()
    const id = `import-${now}-${Math.floor(Math.random() * 1000000)}`
    await database.insert('novel_import_tasks', {
      id: id,
      story_id: storyId,
      file_name: fileName,
      source_uri: sourceUri,
      status: 'queued',
      total_chunks: 0,
      processed_chunks: 0,
      current_chunk: 0,
      error_message: '',
      created_at: now,
      updated_at: now
    })
    return new NovelImportTask(id, storyId, fileName, sourceUri, 'queued', 0, 0, 0, '', now, now)
  }

  async listTasks(includeHidden: boolean = false): Promise<NovelImportTask[]> {
    const database = await this.getDatabase()
    const filter = includeHidden ? '' : 'WHERE NOT EXISTS (SELECT 1 FROM hidden_import_history WHERE task_id=t.id)'
    const resultSet = await database.querySql(`SELECT ${this.columns().join(',')} FROM novel_import_tasks t ${filter} ORDER BY updated_at DESC`)
    const result: NovelImportTask[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(this.readTask(resultSet))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async updateProgress(taskId: string, totalChunks: number, processedChunks: number, currentChunk: number): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('novel_import_tasks')
    predicates.equalTo('id', taskId)
    // 使用带状态条件的单条 UPDATE，避免“读取状态”和“写入检查点”之间
    // 被暂停/取消插入竞态，导致用户状态重新变回 processing。
    predicates.notEqualTo('status', 'paused')
    predicates.notEqualTo('status', 'cancelled')
    predicates.notEqualTo('status', 'completed')
    predicates.notEqualTo('status', 'failed')
    await database.update({
      status: 'processing',
      total_chunks: Math.max(0, totalChunks),
      processed_chunks: Math.max(0, processedChunks),
      current_chunk: Math.max(0, currentChunk),
      updated_at: Date.now()
    }, predicates)
  }

  async updateStatus(taskId: string, status: NovelImportStatus, errorMessage: string = ''): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('novel_import_tasks')
    predicates.equalTo('id', taskId)
    const current = await database.query(predicates, ['status'])
    let currentStatus: NovelImportStatus | undefined
    try {
      if (current.goToFirstRow()) {
        currentStatus = this.toStatus(current.getString(0))
      }
    } finally {
      current.close()
    }
    if (currentStatus === undefined || !canTransitionImportStatus(currentStatus, status)) {
      return
    }
    await database.update({
      status: status,
      error_message: errorMessage,
      updated_at: Date.now()
    }, predicates)
  }

  /** 只有任务仍在运行时才能标记完成，避免覆盖用户的暂停/取消操作。 */
  async completeTask(taskId: string): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('novel_import_tasks')
    predicates.equalTo('id', taskId)
    predicates.notEqualTo('status', 'paused')
    predicates.notEqualTo('status', 'cancelled')
    predicates.notEqualTo('status', 'completed')
    predicates.notEqualTo('status', 'failed')
    await database.update({ status: 'completed', error_message: '', updated_at: Date.now() }, predicates)
  }

  /** 任务已被暂停/取消时保留用户状态，不把它误报为失败。 */
  async failTask(taskId: string, errorMessage: string): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('novel_import_tasks')
    predicates.equalTo('id', taskId)
    predicates.notEqualTo('status', 'paused')
    predicates.notEqualTo('status', 'cancelled')
    predicates.notEqualTo('status', 'completed')
    await database.update({ status: 'failed', error_message: errorMessage, updated_at: Date.now() }, predicates)
  }

  async pauseTask(taskId: string): Promise<void> {
    await this.updateStatus(taskId, 'paused')
  }

  async cancelTask(taskId: string): Promise<void> {
    await this.updateStatus(taskId, 'cancelled')
  }

  /** 历史只控制可见性，原作、检查点及重新索引所需的私有文件属于故事。 */
  async deleteTask(taskId: string): Promise<void> {
    const db = await this.getDatabase()
    await db.executeSql(`INSERT OR IGNORE INTO hidden_import_history(task_id)
      SELECT id FROM novel_import_tasks WHERE id=? AND status IN ('completed','failed','cancelled')`, [taskId])
    const rs = await db.querySql('SELECT 1 FROM hidden_import_history WHERE task_id=?', [taskId])
    try { if (!rs.goToFirstRow()) { throw new Error('记录不存在或导入尚未结束') } } finally { rs.close() }
  }

  async restoreHistory(storyId: string): Promise<void> {
    const db = await this.getDatabase()
    await db.executeSql('DELETE FROM hidden_import_history WHERE task_id IN (SELECT id FROM novel_import_tasks WHERE story_id=?)', [storyId])
  }

  async resumeTask(taskId: string): Promise<void> {
    await this.updateStatus(taskId, 'queued')
  }

  async getTask(taskId: string): Promise<NovelImportTask | undefined> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('novel_import_tasks')
    predicates.equalTo('id', taskId)
    const resultSet = await database.query(predicates, this.columns())
    try {
      if (!resultSet.goToFirstRow()) {
        return undefined
      }
      return this.readTask(resultSet)
    } finally {
      resultSet.close()
    }
  }

  private columns(): string[] {
    return ['id', 'story_id', 'file_name', 'source_uri', 'status', 'total_chunks', 'processed_chunks', 'current_chunk', 'error_message', 'created_at', 'updated_at']
  }

  private readTask(resultSet: relationalStore.ResultSet): NovelImportTask {
    const status = this.toStatus(resultSet.getString(4))
    return new NovelImportTask(
      resultSet.getString(0),
      resultSet.getString(1),
      resultSet.getString(2),
      resultSet.getString(3),
      status,
      resultSet.getLong(5),
      resultSet.getLong(6),
      resultSet.getLong(7),
      resultSet.getString(8),
      resultSet.getLong(9),
      resultSet.getLong(10)
    )
  }

  private toStatus(rawStatus: string): NovelImportStatus {
    return rawStatus === 'processing' || rawStatus === 'paused' || rawStatus === 'cancelled' || rawStatus === 'completed' || rawStatus === 'failed' ? rawStatus : 'queued'
  }

  private async getDatabase(): Promise<relationalStore.RdbStore> {
    await this.init()
    if (this.database === undefined) {
      throw new Error('小说导入任务数据库初始化失败')
    }
    return this.database
  }

  async close(): Promise<void> {
    const database = this.database
    this.database = undefined
    if (database !== undefined) { await database.close() }
  }
}
