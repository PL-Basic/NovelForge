import { relationalStore } from '@kit.ArkData'
import { fileIo } from '@kit.CoreFileKit'
import { http } from '@kit.NetworkKit'
import { image } from '@kit.ImageKit'
import { util } from '@kit.ArkTS'
import { ImageLibraryItem, ImageLibrarySection, ImageSampleCategory } from '../model/ImageLibraryItem'
import { ImageOperation } from './ImageOperation'
import { ImageReference } from './ImageProtocol'
import { deleteAtomically } from './ResourceDeletion'

const MAX_IMAGE_BYTES: number = 20 * 1024 * 1024

/** 独立媒体RDB + 应用私有文件；不创建系统图库资源。移出列表保留被封面引用的文件。 */
export class ImageLibraryStore {
  private readonly context: Context
  private readonly name: string
  private db: relationalStore.RdbStore | undefined
  private opening: Promise<void> | undefined

  constructor(context: Context, name: string = 'image-library.db') {
    if (!/^[a-zA-Z0-9_-]+\.db$/.test(name)) { throw new Error('媒体数据库名称无效') }
    this.context = context; this.name = name
  }

  async init(): Promise<void> {
    if (this.opening !== undefined) { await this.opening; return }
    if (this.db !== undefined) { return }
    this.opening = this.open()
    try { await this.opening } finally { this.opening = undefined }
  }

  private async open(): Promise<void> {
    const db = await relationalStore.getRdbStore(this.context, { name: this.name, securityLevel: relationalStore.SecurityLevel.S1 })
    try {
      await db.executeSql(`CREATE TABLE IF NOT EXISTS image_assets (
        id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL CHECK(kind IN ('image','text')),
        title TEXT NOT NULL, uri TEXT NOT NULL DEFAULT '', prompt TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '', model TEXT NOT NULL DEFAULT '',
        generated INTEGER NOT NULL DEFAULT 0, sample INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)`)
      await db.executeSql('CREATE INDEX IF NOT EXISTS image_assets_lists ON image_assets(kind,generated,sample,id)')
      const columns = await db.querySql('PRAGMA table_info(image_assets)')
      let hasCategory = false
      try { if (columns.goToFirstRow()) { do { if (columns.getString(1) === 'category_id') { hasCategory = true } } while (columns.goToNextRow()) } } finally { columns.close() }
      if (!hasCategory) {
        try { await db.executeSql('ALTER TABLE image_assets ADD COLUMN category_id INTEGER NOT NULL DEFAULT 0') }
        catch (error) {
          // 另一个实例可能刚完成同一迁移，只接受确实已存在列的竞争结果。
          const retry = await db.querySql('PRAGMA table_info(image_assets)')
          let migrated = false
          try { if (retry.goToFirstRow()) { do { if (retry.getString(1) === 'category_id') { migrated = true } } while (retry.goToNextRow()) } } finally { retry.close() }
          if (!migrated) { throw new Error(error instanceof Error ? error.message : String(error)) }
        }
      }
      await db.executeSql('CREATE TABLE IF NOT EXISTS image_sample_categories (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL UNIQUE)')
      await db.executeSql('CREATE INDEX IF NOT EXISTS image_assets_category ON image_assets(category_id,kind,sample,id)')
      await db.executeSql("CREATE TRIGGER IF NOT EXISTS image_category_insert BEFORE INSERT ON image_assets WHEN NEW.category_id!=0 AND NOT EXISTS(SELECT 1 FROM image_sample_categories WHERE id=NEW.category_id) BEGIN SELECT RAISE(ABORT,'样本分类不存在'); END")
      await db.executeSql("CREATE TRIGGER IF NOT EXISTS image_category_update BEFORE UPDATE OF category_id ON image_assets WHEN NEW.category_id!=0 AND NOT EXISTS(SELECT 1 FROM image_sample_categories WHERE id=NEW.category_id) BEGIN SELECT RAISE(ABORT,'样本分类不存在'); END")
      await db.executeSql('CREATE TRIGGER IF NOT EXISTS image_category_delete AFTER DELETE ON image_sample_categories BEGIN UPDATE image_assets SET category_id=0 WHERE category_id=OLD.id; END')
      for (const column of ['source_job', 'generation_metadata']) {
        const rs = await db.querySql('PRAGMA table_info(image_assets)')
        let exists = false
        try { if (rs.goToFirstRow()) { do { if (rs.getString(1) === column) { exists = true } } while (rs.goToNextRow()) } } finally { rs.close() }
        if (!exists) {
          try { await db.executeSql(`ALTER TABLE image_assets ADD COLUMN ${column} TEXT NOT NULL DEFAULT ''`) }
          catch (error) {
            const check = await db.querySql('PRAGMA table_info(image_assets)'); let added = false
            try { if (check.goToFirstRow()) { do { if (check.getString(1) === column) { added = true } } while (check.goToNextRow()) } } finally { check.close() }
            if (!added) { throw new Error(error instanceof Error ? error.message : '媒体来源列迁移失败') }
          }
        }
      }
      await db.executeSql("CREATE UNIQUE INDEX IF NOT EXISTS image_assets_source_job ON image_assets(source_job) WHERE source_job!=''")
      this.db = db
    } catch (error) { await db.close(); throw new Error(error instanceof Error ? error.message : String(error)) }
  }

  async list(section: ImageLibrarySection, beforeId: number = 0, categoryId: number | undefined = undefined): Promise<ImageLibraryItem[]> {
    const db = await this.database()
    const filter = section === 'generated' ? "a.kind='image' AND a.generated=1" : section === 'image' ? "a.kind='image' AND a.sample=1" : "a.kind='text' AND a.sample=1"
    if (categoryId !== undefined) { this.categoryId(categoryId) }
    const category = categoryId ?? -1
    const rs = await db.querySql(`SELECT a.*,COALESCE(c.title,'未分类') AS category_name FROM image_assets a LEFT JOIN image_sample_categories c ON c.id=a.category_id WHERE ${filter} AND (?=0 OR a.id<?) AND (?=-1 OR a.category_id=?) ORDER BY a.id DESC LIMIT 20`, [beforeId, beforeId, category, category])
    const items: ImageLibraryItem[] = []
    try { if (rs.goToFirstRow()) { do { items.push(this.row(rs)) } while (rs.goToNextRow()) } } finally { rs.close() }
    return items
  }

  async get(id: number): Promise<ImageLibraryItem> {
    const rs = await (await this.database()).querySql("SELECT a.*,COALESCE(c.title,'未分类') AS category_name FROM image_assets a LEFT JOIN image_sample_categories c ON c.id=a.category_id WHERE a.id=? AND (a.generated=1 OR a.sample=1)", [id])
    try { if (!rs.goToFirstRow()) { throw new Error('资料已移出或不存在') }; return this.row(rs) } finally { rs.close() }
  }

  async saveGenerated(result: string, prompt: string, model: string, operation?: ImageOperation, onSaving?: () => void, sourceJob: string = '', metadata: string = ''): Promise<ImageLibraryItem> {
    operation?.check()
    const text = this.content(prompt)
    if (sourceJob && !/^civitai:[A-Za-z0-9_-]{1,128}$/.test(sourceJob)) { throw new Error('生成来源任务无效') }
    if (metadata.length > 50000) { throw new Error('生成参数记录过长') }
    if (!model.trim() || model.length > 200) { throw new Error('生图模型名称无效') }
    if (sourceJob) { const previous = await this.findBySourceJob(sourceJob); operation?.check(); if (previous) { return this.sameGeneration(previous, text, model.trim(), metadata) } }
    operation?.check()
    const bytes = await this.generatedBytes(result, operation)
    operation?.check()
    onSaving?.()
    try { return await this.saveImage(bytes, '生成图片', text, model.trim(), true, false, '', 0, sourceJob, metadata) }
    catch (error) {
      if (sourceJob) { const previous = await this.findBySourceJob(sourceJob); operation?.check(); if (previous) { return this.sameGeneration(previous, text, model.trim(), metadata) } }; throw new Error(error instanceof Error ? error.message : '媒体保存失败')
    }
  }

  private sameGeneration(item: ImageLibraryItem, prompt: string, model: string, metadata: string): ImageLibraryItem {
    if (item.prompt !== prompt || item.model !== model || item.generationMetadata !== metadata) { throw new Error('相同任务对应的生成参数不一致，已停止保存') }; return item
  }

  async findBySourceJob(sourceJob: string): Promise<ImageLibraryItem | undefined> {
    const rs = await (await this.database()).querySql("SELECT a.*,COALESCE(c.title,'未分类') AS category_name FROM image_assets a LEFT JOIN image_sample_categories c ON c.id=a.category_id WHERE a.source_job=?", [sourceJob])
    try { return rs.goToFirstRow() ? this.row(rs) : undefined } finally { rs.close() }
  }

  async reference(id: number): Promise<ImageReference> {
    const item = await this.get(id)
    if (!item.uri || !item.sample) { throw new Error('请从图片样本库选择参考图') }
    const file = await fileIo.open(item.uri, fileIo.OpenMode.READ_ONLY)
    try {
      const size = (await fileIo.stat(file.fd)).size
      if (size <= 0 || size > 4 * 1024 * 1024) { throw new Error('参考图需小于 4 MB，请选用较小的样本图片') }
      const bytes = new ArrayBuffer(size); let offset = 0
      while (offset < size) {
        const part = new ArrayBuffer(size - offset); const count = await fileIo.read(file.fd, part)
        if (count <= 0) { throw new Error('参考图未读取完整') }
        new Uint8Array(bytes).set(new Uint8Array(part, 0, count), offset); offset += count
      }
      const head = new Uint8Array(bytes)
      const mimeType = head[0] === 137 && head[1] === 80 && head[2] === 78 && head[3] === 71 ? 'image/png' :
        head[0] === 255 && head[1] === 216 && head[2] === 255 ? 'image/jpeg' :
        head[0] === 82 && head[1] === 73 && head[2] === 70 && head[3] === 70 && head[8] === 87 && head[9] === 69 && head[10] === 66 && head[11] === 80 ? 'image/webp' : ''
      if (!mimeType) { throw new Error('参考图只支持 PNG、JPEG 和 WebP') }
      return { mimeType, data: new util.Base64Helper().encodeToStringSync(head) }
    } finally { await fileIo.close(file.fd) }
  }

  async importSample(sourceUri: string, title: string, notes: string, categoryId: number = 0): Promise<ImageLibraryItem> {
    const name = this.title(title); const description = this.notes(notes)
    const file = await fileIo.open(sourceUri, fileIo.OpenMode.READ_ONLY)
    let bytes: ArrayBuffer
    try {
      const size = (await fileIo.stat(file.fd)).size
      if (size <= 0 || size > MAX_IMAGE_BYTES) { throw new Error('请选择20 MB以内的图片') }
      bytes = new ArrayBuffer(size); let offset = 0
      while (offset < size) {
        const part = new ArrayBuffer(size - offset); const count = await fileIo.read(file.fd, part)
        if (count <= 0) { throw new Error('图片未读取完整') }
        new Uint8Array(bytes).set(new Uint8Array(part, 0, count), offset); offset += count
      }
    } finally { await fileIo.close(file.fd) }
    return await this.saveImage(bytes, name, '', '', false, true, description, categoryId)
  }

  async promote(id: number, categoryId?: number): Promise<void> {
    const values: relationalStore.ValuesBucket = { sample: 1 }
    if (categoryId !== undefined) { this.categoryId(categoryId); values['category_id'] = categoryId }
    const changed = await (await this.database()).update(values, new relationalStore.RdbPredicates('image_assets').equalTo('id', id).equalTo('kind', 'image').equalTo('generated', 1))
    if (changed !== 1) { throw new Error('生成图片不存在或已移出') }
  }

  async saveText(title: string, text: string, id: number = 0, categoryId?: number): Promise<number> {
    const values: relationalStore.ValuesBucket = { title: this.title(title), prompt: this.content(text) }
    const db = await this.database()
    if (categoryId !== undefined) { this.categoryId(categoryId); values['category_id'] = categoryId }
    if (id > 0) {
      const changed = await db.update(values, new relationalStore.RdbPredicates('image_assets').equalTo('id', id).equalTo('kind', 'text').equalTo('sample', 1))
      if (changed !== 1) { throw new Error('文字样本已删除或不存在') }; return id
    }
    values['kind'] = 'text'; values['sample'] = 1; values['created_at'] = Date.now()
    return await db.insert('image_assets', values)
  }

  async editImage(id: number, title: string, notes: string, categoryId?: number): Promise<void> {
    const values: relationalStore.ValuesBucket = { title: this.title(title), notes: this.notes(notes) }
    if (categoryId !== undefined) { this.categoryId(categoryId); values['category_id'] = categoryId }
    const changed = await (await this.database()).update(values, new relationalStore.RdbPredicates('image_assets').equalTo('id', id).equalTo('kind', 'image').beginWrap().equalTo('generated', 1).or().equalTo('sample', 1).endWrap())
    if (changed !== 1) { throw new Error('图片已移出或不存在') }
  }

  async remove(id: number, section: ImageLibrarySection): Promise<void> {
    if (!Number.isSafeInteger(id) || id <= 0) { throw new Error('资料身份无效') }
    const db = await this.database()
    await deleteAtomically(`${this.context.filesDir}/${this.name}`, db, async (tx) => {
    const predicates = new relationalStore.RdbPredicates('image_assets').equalTo('id', id)
    let count = 0
    if (section === 'text') {
      count = await tx.delete(predicates.equalTo('kind', 'text').equalTo('sample', 1))
    } else {
      const field = section === 'generated' ? 'generated' : 'sample'
      const values: relationalStore.ValuesBucket = {}; values[field] = 0
      count = await tx.update(values, predicates.equalTo('kind', 'image').equalTo(field, 1))
    }
    if (count === 0) {
      // A stale/repeated delete already reached its goal. A wrong-kind request still fails.
      const current = await tx.querySql('SELECT kind FROM image_assets WHERE id=?', [id])
      try {
        if (current.goToFirstRow() && current.getString(0) !== (section === 'text' ? 'text' : 'image')) {
          throw new Error('资料类型与当前列表不符，请刷新后重试')
        }
      } finally { current.close() }
    }
    })
    // 不删除私有图片文件：故事封面可能继续引用；样本成员资格与生成记录互不影响。
  }

  async close(): Promise<void> {
    if (this.opening !== undefined) { await this.opening }
    const db = this.db; this.db = undefined
    if (db !== undefined) { await db.close() }
  }

  async categories(): Promise<ImageSampleCategory[]> {
    const rs = await (await this.database()).querySql('SELECT id,title FROM image_sample_categories ORDER BY id')
    const items: ImageSampleCategory[] = []
    try { if (rs.goToFirstRow()) { do { const category = new ImageSampleCategory(); category.id = rs.getLong(0); category.title = rs.getString(1); items.push(category) } while (rs.goToNextRow()) } } finally { rs.close() }
    return items
  }

  async saveCategory(title: string, id: number = 0): Promise<number> {
    this.categoryId(id)
    const name = this.title(title)
    if (name === '未分类' || name === '全部分类') { throw new Error('请使用其他分类名称') }
    const db = await this.database()
    const values: relationalStore.ValuesBucket = { title: name }
    if (id > 0) {
      const changed = await db.update(values, new relationalStore.RdbPredicates('image_sample_categories').equalTo('id', id))
      if (changed !== 1) { throw new Error('分类已删除或不存在') }; return id
    }
    return await db.insert('image_sample_categories', values)
  }

  async deleteCategory(id: number): Promise<void> {
    this.categoryId(id)
    if (id === 0) { throw new Error('不能删除未分类') }
    await deleteAtomically(`${this.context.filesDir}/${this.name}`, await this.database(), async (tx) => {
      await tx.delete(new relationalStore.RdbPredicates('image_sample_categories').equalTo('id', id))
    })
  }

  private categoryId(id: number): void { if (!Number.isSafeInteger(id) || id < 0) { throw new Error('分类身份无效') } }

  private async database(): Promise<relationalStore.RdbStore> { await this.init(); return this.db! }
  private title(value: string): string { if (!value.trim() || value.trim().length > 100) { throw new Error('名称需为1～100字') }; return value.trim() }
  private content(value: string): string { if (!value.trim() || value.length > 16000) { throw new Error('文字描述需为1～16000字') }; return value.trim() }
  private notes(value: string): string { if (value.length > 16000) { throw new Error('备注不能超过16000字') }; return value }

  private row(rs: relationalStore.ResultSet): ImageLibraryItem {
    const item = new ImageLibraryItem()
    item.id = rs.getLong(rs.getColumnIndex('id')); item.title = rs.getString(rs.getColumnIndex('title'))
    item.uri = rs.getString(rs.getColumnIndex('uri')); item.prompt = rs.getString(rs.getColumnIndex('prompt'))
    item.notes = rs.getString(rs.getColumnIndex('notes')); item.model = rs.getString(rs.getColumnIndex('model'))
    item.generated = rs.getLong(rs.getColumnIndex('generated')) === 1; item.sample = rs.getLong(rs.getColumnIndex('sample')) === 1
    item.createdAt = rs.getLong(rs.getColumnIndex('created_at'))
    item.sourceJob = rs.getString(rs.getColumnIndex('source_job')); item.generationMetadata = rs.getString(rs.getColumnIndex('generation_metadata'))
    item.categoryId = rs.getLong(rs.getColumnIndex('category_id')); item.categoryName = rs.getString(rs.getColumnIndex('category_name')); return item
  }

  private async generatedBytes(result: string, operation?: ImageOperation): Promise<ArrayBuffer> {
    operation?.check()
    if (result.startsWith('data:')) {
      const match = /^data:image\/(png|jpeg|webp);base64,([A-Za-z0-9+/=\r\n]+)$/.exec(result)
      if (match === null || match[2].length > Math.ceil(MAX_IMAGE_BYTES / 3) * 4 + 4) { throw new Error('图片数据格式或大小无效') }
      const bytes = new util.Base64Helper().decodeSync(match[2]); return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength)
    }
    if (!/^https:\/\/[^\s]+$/i.test(result)) { throw new Error('图片地址必须为HTTPS') }
    const request = http.createHttp()
    try {
      // 下载图片不携带生图Key，避免向图片存储服务泄露凭证。
      const pending = request.request(result, { method: http.RequestMethod.GET, expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 15000, readTimeout: 60000, maxLimit: MAX_IMAGE_BYTES })
      const response = operation === undefined ? await pending : await operation.wait(pending)
      if (response.responseCode < 200 || response.responseCode >= 300 || !(response.result instanceof ArrayBuffer)) { throw new Error(`图片下载失败（HTTP ${response.responseCode}）`) }
      return response.result
    } catch (error) {
      operation?.check()
      if (error instanceof Error && /^图片下载失败（HTTP \d{3}）$/.test(error.message)) { throw error }
      throw new Error('图片下载失败，请重试保存；无需重新调用生图 API')
    } finally { request.destroy() }
  }

  private async saveImage(bytes: ArrayBuffer, title: string, prompt: string, model: string, generated: boolean, sample: boolean, notes: string = '', categoryId: number = 0, sourceJob: string = '', metadata: string = ''): Promise<ImageLibraryItem> {
    this.categoryId(categoryId)
    if (bytes.byteLength === 0 || bytes.byteLength > MAX_IMAGE_BYTES) { throw new Error('图片为空或超过20 MB') }
    const source = image.createImageSource(bytes)
    try {
      const info = await source.getImageInfo()
      if (info.size.width <= 0 || info.size.height <= 0 || info.size.width * info.size.height > 40000000) { throw new Error('图片尺寸过大或无效') }
    } finally { await source.release() }
    const db = await this.database()
    const category = categoryId === 0 ? undefined : (await this.categories()).find((item: ImageSampleCategory) => item.id === categoryId)
    if (categoryId > 0 && category === undefined) { throw new Error('样本分类不存在') }
    const directory = `${this.context.filesDir}/${this.name.replace('.db', '')}-images`
    try { await fileIo.mkdir(directory) } catch (error) { if (!await fileIo.access(directory)) { throw new Error(error instanceof Error ? error.message : String(error)) } }
    const path = `${directory}/${util.generateRandomUUID()}.img`
    try {
      const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE)
      try {
        let offset = 0
        while (offset < bytes.byteLength) { const count = await fileIo.write(file.fd, bytes.slice(offset)); if (count <= 0) { throw new Error('图片文件未保存完整') }; offset += count }
      } finally { await fileIo.close(file.fd) }
      const values: relationalStore.ValuesBucket = { kind: 'image', title: title, uri: path, prompt: prompt, model: model, notes: notes, generated: generated ? 1 : 0, sample: sample ? 1 : 0, category_id: categoryId, created_at: Date.now(), source_job: sourceJob, generation_metadata: metadata }
      const id = await db.insert('image_assets', values)
      const item = new ImageLibraryItem(); item.id = id; item.title = title; item.uri = path; item.prompt = prompt
      item.model = model; item.notes = notes; item.generated = generated; item.sample = sample; item.createdAt = values['created_at'] as number
      item.categoryId = categoryId; item.categoryName = category?.title ?? '未分类'
      item.sourceJob = sourceJob; item.generationMetadata = metadata
      // The insert is the commit point. A later display/read failure must never
      // unlink an already committed image and leave a dangling RDB asset.
      return item
    } catch (error) {
      try { if (await fileIo.access(path)) { await fileIo.unlink(path) } } catch (_) { console.error('媒体保存失败后的文件清理失败') }
      throw new Error(error instanceof Error ? error.message : String(error))
    }
  }
}
