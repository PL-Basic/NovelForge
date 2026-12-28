import { relationalStore } from '@kit.ArkData'
import { CivitaiPreset, validateCivitaiPreset, CivitaiResult, validateCivitaiSubmission, civitaiQuery } from './CivitaiProtocol'

export class CivitaiJob {
  id: string = ''
  workflowId: string = ''
  state: string = 'submitting'
  request: string = ''
  tokenScope: string = ''
  prompt: string = ''
  model: string = ''
  style: string = ''
  storyId: string = ''
  estimated: number = -1
  actual: number = -1
  imageId: number = 0
  error: string = ''
  createdAt: number = 0
}

/** No tokens or expiring image URLs are stored in this independent RDB. */
export class CivitaiStore {
  private readonly context: Context
  private readonly name: string
  private db: relationalStore.RdbStore | undefined
  private opening: Promise<void> | undefined
  constructor(context: Context, name: string = 'civitai.db') {
    if (!/^[a-zA-Z0-9_-]+\.db$/.test(name)) { throw new Error('Civitai 数据库名称无效') }
    this.context = context; this.name = name
  }
  private async database(): Promise<relationalStore.RdbStore> {
    if (this.opening) { await this.opening }
    if (!this.db) { this.opening = this.open(); try { await this.opening } finally { this.opening = undefined } }
    return this.db!
  }
  private async open(): Promise<void> {
    const db = await relationalStore.getRdbStore(this.context, { name: this.name, securityLevel: relationalStore.SecurityLevel.S1 })
    try {
      await db.executeSql('CREATE TABLE IF NOT EXISTS civitai_presets (id TEXT PRIMARY KEY, data TEXT NOT NULL)')
      await db.executeSql(`CREATE TABLE IF NOT EXISTS civitai_jobs (
        id TEXT PRIMARY KEY, workflow_id TEXT NOT NULL DEFAULT '', state TEXT NOT NULL,
        request TEXT NOT NULL, token_scope TEXT NOT NULL, prompt TEXT NOT NULL, model TEXT NOT NULL,
        style TEXT NOT NULL, story_id TEXT NOT NULL, estimated INTEGER NOT NULL, actual INTEGER NOT NULL DEFAULT -1,
        image_id INTEGER NOT NULL DEFAULT 0, error TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL)`)
      const illustration = new CivitaiPreset()
      const realistic = new CivitaiPreset(); realistic.id = 'realistic'; realistic.title = '写实摄影'
      realistic.prefix = 'photograph, natural lighting, realistic textures'; realistic.width = 1024; realistic.height = 1024
      for (const p of [illustration, realistic]) { await db.executeSql('INSERT OR IGNORE INTO civitai_presets(id,data) VALUES (?,?)', [p.id, JSON.stringify(p)]) }
      this.db = db
    } catch (error) { await db.close(); throw new Error(error instanceof Error ? error.message : 'Civitai 数据库初始化失败') }
  }
  async preset(id: string): Promise<CivitaiPreset> {
    const rs = await (await this.database()).querySql('SELECT data FROM civitai_presets WHERE id=?', [id])
    try {
      if (!rs.goToFirstRow()) { throw new Error('画风预设不存在') }
      const value = JSON.parse(rs.getString(0)) as CivitaiPreset
      validateCivitaiPreset(value, true); if (value.id !== id) { throw new Error('画风预设身份不一致') }; return value
    } finally { rs.close() }
  }
  async savePreset(preset: CivitaiPreset): Promise<void> {
    validateCivitaiPreset(preset, true)
    const changed = await (await this.database()).update({ data: JSON.stringify(preset) }, new relationalStore.RdbPredicates('civitai_presets').equalTo('id', preset.id))
    if (changed !== 1) { throw new Error('画风预设不存在') }
  }
  async create(job: CivitaiJob): Promise<void> {
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(job.id) || !/^[A-Za-z0-9+/]{43}=$/.test(job.tokenScope) || !Number.isSafeInteger(job.estimated) || job.estimated < 0) { throw new Error('本地任务数据无效') }
    validateCivitaiSubmission(job.request, job.id, job.prompt, job.model)
    await (await this.database()).insert('civitai_jobs', { id: job.id, state: 'submitting', request: job.request, token_scope: job.tokenScope,
      prompt: job.prompt, model: job.model, style: job.style, story_id: job.storyId, estimated: job.estimated, created_at: Date.now() })
  }
  async get(id: string): Promise<CivitaiJob> {
    const rs = await (await this.database()).querySql('SELECT * FROM civitai_jobs WHERE id=?', [id])
    try { if (!rs.goToFirstRow()) { throw new Error('本地生图任务不存在') }; return this.row(rs) } finally { rs.close() }
  }
  async list(before: number = 0, beforeId: string = ''): Promise<CivitaiJob[]> {
    const rs = await (await this.database()).querySql('SELECT * FROM civitai_jobs WHERE (?=0 OR created_at<? OR (created_at=? AND id<?)) ORDER BY created_at DESC,id DESC LIMIT 20', [before, before, before, beforeId])
    const out: CivitaiJob[] = []
    try { if (rs.goToFirstRow()) { do { out.push(this.row(rs)) } while (rs.goToNextRow()) }; return out } finally { rs.close() }
  }
  async result(id: string, result: CivitaiResult): Promise<CivitaiJob> {
    civitaiQuery(result.id)
    if (['unassigned','preparing','scheduled','processing','succeeded','failed','expired','canceled'].indexOf(result.status) < 0 || !Number.isSafeInteger(result.cost) || result.cost < -1) { throw new Error('返回任务状态或费用无效') }
    await (await this.database()).executeSql(`UPDATE civitai_jobs SET workflow_id=?,state=?,actual=CASE WHEN ?<0 THEN actual ELSE ? END,error=''
      WHERE id=? AND state NOT IN ('saved','failed','expired','canceled') AND (state!='succeeded' OR ?='succeeded')
      AND (workflow_id='' OR workflow_id=?)`, [result.id, result.status, result.cost, result.cost, id, result.status, result.id])
    const row = await this.get(id)
    if (row.workflowId && row.workflowId !== result.id) { throw new Error('返回结果与本地任务不匹配') }; return row
  }
  async saved(id: string, imageId: number): Promise<void> {
    if (!Number.isSafeInteger(imageId) || imageId <= 0) { throw new Error('保存图片身份无效') }
    await (await this.database()).executeSql("UPDATE civitai_jobs SET state='saved',image_id=?,error='' WHERE id=? AND state='succeeded'", [imageId, id])
  }
  async error(id: string, message: string): Promise<void> {
    await (await this.database()).executeSql("UPDATE civitai_jobs SET error=? WHERE id=? AND state!='saved'", [message.substring(0, 400), id])
  }
  async remove(id: string): Promise<void> {
    const job = await this.get(id)
    if (['saved', 'failed', 'expired', 'canceled'].indexOf(job.state) < 0) { throw new Error('未结束任务需保留以确认提交结果或保存图片') }
    await (await this.database()).delete(new relationalStore.RdbPredicates('civitai_jobs').equalTo('id', id))
  }
  async close(): Promise<void> { if (this.opening) { await this.opening }; if (this.db) { await this.db.close(); this.db = undefined } }
  private row(rs: relationalStore.ResultSet): CivitaiJob {
    const j = new CivitaiJob()
    j.id = rs.getString(rs.getColumnIndex('id')); j.workflowId = rs.getString(rs.getColumnIndex('workflow_id'))
    j.state = rs.getString(rs.getColumnIndex('state')); j.request = rs.getString(rs.getColumnIndex('request'))
    j.tokenScope = rs.getString(rs.getColumnIndex('token_scope')); j.prompt = rs.getString(rs.getColumnIndex('prompt'))
    j.model = rs.getString(rs.getColumnIndex('model')); j.style = rs.getString(rs.getColumnIndex('style'))
    j.storyId = rs.getString(rs.getColumnIndex('story_id')); j.estimated = rs.getLong(rs.getColumnIndex('estimated'))
    j.actual = rs.getLong(rs.getColumnIndex('actual')); j.imageId = rs.getLong(rs.getColumnIndex('image_id'))
    j.error = rs.getString(rs.getColumnIndex('error')); j.createdAt = rs.getLong(rs.getColumnIndex('created_at')); return j
  }
}
