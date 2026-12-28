import { relationalStore } from '@kit.ArkData'
import { StoryExtraction } from '../model/StoryExtraction'
import { StoryMemory, StoryMemoryType } from '../model/StoryMemory'
import { CharacterState } from '../model/CharacterState'
import { StoryEntity, StoryEntityType } from '../model/StoryEntity'
import { VocabularyTerm } from '../model/VocabularyTerm'
import { GlobalCharacter } from '../model/GlobalCharacter'
import { WorldCard } from '../model/WorldCard'
import { StoryObject, StoryObjectType, StoryObjectEvidence } from '../model/StoryObject'
import { ObjectCandidate } from '../model/ObjectCandidate'
import { ensureImportEvidenceSchema, completeImportBlocks } from './ImportEvidenceSchema'
import { StoryEvidenceRepository } from './StoryEvidenceTools'
import { deleteAtomically, ensureResourceDeletionIndexes } from './ResourceDeletion'
import { ensureCharacterLibraryIsolation } from './ConversationLocalCast'

/** 故事实体的最小持久化入口，后续可替换为端侧模型输出。 */
export class StoryIndexStore implements StoryEvidenceRepository {
  private readonly context: Context
  private readonly storeName: string
  private database: relationalStore.RdbStore | undefined
  private initializing: Promise<void> | undefined

  constructor(context: Context, storeName: string = 'novelforge.db') {
    if (!/^[a-zA-Z0-9_-]+\.db$/.test(storeName)) { throw new Error('数据库名称无效') }
    this.context = context
    this.storeName = storeName
  }

  async init(): Promise<void> {
    if (this.initializing !== undefined) { await this.initializing; return }
    if (this.database !== undefined) { return }
    this.initializing = this.initializeDatabase()
    try { await this.initializing } finally { this.initializing = undefined }
  }

  private async initializeDatabase(): Promise<void> {
    const config: relationalStore.StoreConfig = {
      name: this.storeName,
      securityLevel: relationalStore.SecurityLevel.S1
    }
    this.database = await relationalStore.getRdbStore(this.context, config)
    try {
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS characters (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT \'\', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS locations (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT \'\', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT \'\', occurred_at INTEGER, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS character_states (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, character_id INTEGER NOT NULL, alias TEXT NOT NULL DEFAULT \'\', state_name TEXT NOT NULL DEFAULT \'\', description TEXT NOT NULL DEFAULT \'\', valid_from INTEGER NOT NULL DEFAULT 0, valid_to INTEGER NOT NULL DEFAULT 0, source_sequence INTEGER NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, FOREIGN KEY(character_id) REFERENCES characters(id))'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS timeline (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, character_id INTEGER, character_state_id INTEGER, location_id INTEGER, event_id INTEGER, sequence_no INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL DEFAULT \'\', created_at INTEGER NOT NULL, FOREIGN KEY(character_id) REFERENCES characters(id), FOREIGN KEY(character_state_id) REFERENCES character_states(id), FOREIGN KEY(location_id) REFERENCES locations(id), FOREIGN KEY(event_id) REFERENCES events(id))'
    )
    try {
      await this.database.executeSql('ALTER TABLE timeline ADD COLUMN character_state_id INTEGER')
    } catch (_) {
    }
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS context_cache (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, entity_type TEXT NOT NULL, entity_id INTEGER NOT NULL, summary TEXT NOT NULL, updated_at INTEGER NOT NULL, UNIQUE(story_id, entity_type, entity_id))'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS vocabulary_terms (id INTEGER PRIMARY KEY AUTOINCREMENT, category TEXT NOT NULL DEFAULT \'通用\', term TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, UNIQUE(category, term))'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS global_characters (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, aliases TEXT NOT NULL DEFAULT \'\', description TEXT NOT NULL DEFAULT \'\', personality TEXT NOT NULL DEFAULT \'\', background TEXT NOT NULL DEFAULT \'\', avatar_uri TEXT NOT NULL DEFAULT \'\', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS story_character_links (story_id TEXT NOT NULL, character_id INTEGER NOT NULL, role_label TEXT NOT NULL DEFAULT \'\', added_at INTEGER NOT NULL, PRIMARY KEY(story_id, character_id), FOREIGN KEY(character_id) REFERENCES global_characters(id))'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS story_objects (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, object_type TEXT NOT NULL, canonical_name TEXT NOT NULL, aliases TEXT NOT NULL DEFAULT \'\', summary TEXT NOT NULL DEFAULT \'\', status TEXT NOT NULL DEFAULT \'draft\', created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, is_confirmed INTEGER NOT NULL DEFAULT 0)'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS story_chunks (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, source_id TEXT NOT NULL, sequence_no INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, text TEXT NOT NULL, created_at INTEGER NOT NULL, UNIQUE(story_id, source_id, sequence_no, start_offset, end_offset))'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS object_mentions (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, object_id INTEGER NOT NULL, chunk_id INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, quote TEXT NOT NULL, confidence REAL NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, FOREIGN KEY(object_id) REFERENCES story_objects(id), FOREIGN KEY(chunk_id) REFERENCES story_chunks(id))'
    )
    await ensureImportEvidenceSchema(this.database)
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS object_relations (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, subject_object_id INTEGER NOT NULL, relation_type TEXT NOT NULL, object_object_id INTEGER NOT NULL, evidence_mention_id INTEGER NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, FOREIGN KEY(subject_object_id) REFERENCES story_objects(id), FOREIGN KEY(object_object_id) REFERENCES story_objects(id), FOREIGN KEY(evidence_mention_id) REFERENCES object_mentions(id))'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS object_states (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, object_id INTEGER NOT NULL, state_name TEXT NOT NULL DEFAULT \'\', description TEXT NOT NULL DEFAULT \'\', valid_from INTEGER NOT NULL DEFAULT 0, valid_to INTEGER NOT NULL DEFAULT 0, source_sequence INTEGER NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, FOREIGN KEY(object_id) REFERENCES story_objects(id))'
    )
    try {
      await this.database.executeSql("ALTER TABLE global_characters ADD COLUMN source_json TEXT NOT NULL DEFAULT ''")
    } catch (_) {
      // 兼容已添加导入原始资料列的数据库。
    }
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_characters_story_name ON characters(story_id, name)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_locations_story_name ON locations(story_id, name)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_events_story_name ON events(story_id, name)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_context_cache_story_entity ON context_cache(story_id, entity_type, entity_id)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_timeline_story_sequence ON timeline(story_id, sequence_no)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_character_states_story_time ON character_states(story_id, character_id, is_confirmed, valid_from, valid_to)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_character_states_alias ON character_states(story_id, alias, is_confirmed)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_global_characters_name ON global_characters(name)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_story_character_links_character ON story_character_links(character_id)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_story_objects_story_type ON story_objects(story_id, object_type, updated_at)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_story_chunks_story_sequence ON story_chunks(story_id, sequence_no)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_object_mentions_object ON object_mentions(story_id, object_id, chunk_id)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_object_relations_subject ON object_relations(story_id, subject_object_id)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_object_states_object_time ON object_states(story_id, object_id, valid_from, valid_to)')
    await ensureResourceDeletionIndexes(this.database)
    await ensureCharacterLibraryIsolation(this.database)
    } catch (error) {
      const database = this.database; this.database = undefined
      try { await database.close() } catch (_) { console.error('故事索引初始化失败后的关闭失败') }
      throw error as Error
    }
  }

  async saveExtraction(storyId: string, extraction: StoryExtraction, sourceSummary: string = '', sequenceNo: number = 0): Promise<void> {
    const database = await this.getDatabase()
    const now = Date.now()
    const characterIds: number[] = []
    const locationIds: number[] = []
    const eventIds: number[] = []
    for (let index = 0; index < extraction.characters.length; index++) {
      const name = extraction.characters[index]
      const entityId = await this.upsertEntity(database, 'characters', storyId, name, this.entityDescription(sourceSummary, name), now)
      if (entityId > 0) {
        characterIds.push(entityId)
      }
    }
    for (let index = 0; index < extraction.locations.length; index++) {
      const name = extraction.locations[index]
      const entityId = await this.upsertEntity(database, 'locations', storyId, name, this.entityDescription(sourceSummary, name), now)
      if (entityId > 0) {
        locationIds.push(entityId)
      }
    }
    for (let index = 0; index < extraction.events.length; index++) {
      const name = extraction.events[index]
      const entityId = await this.upsertEntity(database, 'events', storyId, name, this.entityDescription(sourceSummary, name), now)
      if (entityId > 0) {
        eventIds.push(entityId)
      }
    }
    await this.saveTimeline(database, storyId, characterIds, locationIds, eventIds, sequenceNo, sourceSummary, now)
  }

  /** 根据用户当前消息检索当前故事的相关人物、地点和事件。 */
  async searchRelevantMemories(storyId: string, query: string, limit: number = 8, sequenceNo: number = Number.MAX_SAFE_INTEGER): Promise<StoryMemory[]> {
    const database = await this.getDatabase()
    const candidates: StoryMemory[] = []
    await this.readCharacterMemories(database, storyId, sequenceNo, candidates)
    await this.readMemories(database, 'locations', 'location', storyId, candidates)
    await this.readMemories(database, 'events', 'event', storyId, candidates)

    const normalizedQuery = query.trim().toLowerCase()
    const keywords = this.extractKeywords(normalizedQuery)
    const matched: StoryMemory[] = []
    for (let index = 0; index < candidates.length; index++) {
      const memory = candidates[index]
      const name = memory.name.toLowerCase()
      const summary = memory.summary.toLowerCase()
      let score = 0
      if (normalizedQuery.length > 0 && normalizedQuery.indexOf(name) >= 0) {
        score += 100
      }
      for (let keywordIndex = 0; keywordIndex < keywords.length; keywordIndex++) {
        const keyword = keywords[keywordIndex]
        if (name.indexOf(keyword) >= 0) {
          score += 24
        }
        if (summary.indexOf(keyword) >= 0) {
          score += 6
        }
      }
      if (score > 0) {
        matched.push(new StoryMemory(memory.entityType, memory.name, memory.summary, score, memory.updatedAt, memory.sourceSequence, memory.validFrom, memory.validTo, memory.sourceLabel))
      }
    }

    matched.sort((left: StoryMemory, right: StoryMemory): number => {
      if (right.score !== left.score) {
        return right.score - left.score
      }
      return right.updatedAt - left.updatedAt
    })
    return matched.slice(0, Math.max(0, limit))
  }

  /** 已知身份必须传 existingCharacterId；新别名不能靠名字另建人物。提取器默认只存草稿。 */
  async recordCharacterState(storyId: string, characterName: string, stateName: string, description: string, validFrom: number, validTo: number = 0, sourceSequence: number = 0, confirmed: boolean = false, existingCharacterId: number = 0): Promise<number> {
    if (!Number.isSafeInteger(existingCharacterId) || existingCharacterId < 0 ||
      !Number.isSafeInteger(validFrom) || validFrom < 0 || !Number.isSafeInteger(validTo) ||
      (validTo !== 0 && validTo < validFrom) || !Number.isSafeInteger(sourceSequence) || sourceSequence < 0 ||
      characterName.trim().length === 0) { throw new Error('人物状态参数无效') }
    const database = await this.getDatabase()
    const now = Date.now()
    let characterId = existingCharacterId
    if (characterId > 0) {
      const owner = await database.querySql('SELECT id FROM characters WHERE id = ? AND story_id = ?', [characterId, storyId])
      try {
        if (!owner.goToFirstRow()) { throw new Error('人物不属于当前故事') }
      } finally { owner.close() }
    } else {
      characterId = await this.upsertEntity(database, 'characters', storyId, characterName, description, now)
    }
    if (characterId <= 0) {
      return 0
    }
    const stateId = await database.insert('character_states', {
      story_id: storyId,
      character_id: characterId,
      alias: characterName.trim(),
      state_name: stateName.trim(),
      description: description.trim(),
      valid_from: validFrom,
      valid_to: validTo,
      source_sequence: sourceSequence,
      is_confirmed: confirmed ? 1 : 0,
      created_at: now,
      updated_at: now
    })
    if (confirmed) {
      await this.closePreviousState(database, characterId, validFrom, stateId)
      await database.insert('timeline', {
        story_id: storyId,
        character_id: characterId,
        character_state_id: stateId,
        location_id: null,
        event_id: null,
        sequence_no: sourceSequence,
        summary: description.replace(/\s+/g, ' ').trim().substring(0, 160),
        created_at: now
      })
    }
    return stateId
  }

  async confirmCharacterState(stateId: number): Promise<void> {
    const database = await this.getDatabase()
    const resultSet = await database.querySql('SELECT character_id, valid_from FROM character_states WHERE id = ?', [stateId])
    let characterId = 0
    let validFrom = 0
    try {
      if (!resultSet.goToFirstRow()) {
        return
      }
      characterId = resultSet.getLong(0)
      validFrom = resultSet.getLong(1)
    } finally {
      resultSet.close()
    }
    await database.executeSql('UPDATE character_states SET is_confirmed = 1, updated_at = ? WHERE id = ?', [Date.now(), stateId])
    await this.closePreviousState(database, characterId, validFrom, stateId)
  }

  async listCharacterStates(storyId: string, includeDrafts: boolean = true): Promise<CharacterState[]> {
    const database = await this.getDatabase()
    const sql = includeDrafts
      ? 'SELECT id, story_id, character_id, alias, state_name, description, valid_from, valid_to, source_sequence, is_confirmed, created_at, updated_at FROM character_states WHERE story_id = ? ORDER BY valid_from ASC, id ASC'
      : 'SELECT id, story_id, character_id, alias, state_name, description, valid_from, valid_to, source_sequence, is_confirmed, created_at, updated_at FROM character_states WHERE story_id = ? AND is_confirmed = 1 ORDER BY valid_from ASC, id ASC'
    const resultSet = await database.querySql(sql, [storyId])
    const result: CharacterState[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new CharacterState(
            resultSet.getLong(0), resultSet.getString(1), resultSet.getLong(2), resultSet.getString(3),
            resultSet.getString(4), resultSet.getString(5), resultSet.getLong(6), resultSet.getLong(7),
            resultSet.getLong(8), resultSet.getLong(9) === 1, resultSet.getLong(10), resultSet.getLong(11)
          ))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async listEntities(storyId: string, type: StoryEntityType): Promise<StoryEntity[]> {
    const database = await this.getDatabase()
    const table = this.tableFor(type)
    const resultSet = await database.querySql(`SELECT id, story_id, name, description, updated_at FROM ${table} WHERE story_id = ? ORDER BY updated_at DESC, id DESC`, [storyId])
    const result: StoryEntity[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new StoryEntity(resultSet.getLong(0), resultSet.getString(1), type, resultSet.getString(2), resultSet.getString(3), resultSet.getLong(4)))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async saveEntity(storyId: string, type: StoryEntityType, name: string, description: string, id: number = 0): Promise<number> {
    const database = await this.getDatabase()
    const normalizedName = name.trim()
    if (normalizedName.length === 0) {
      throw new Error('实体名称不能为空')
    }
    const table = this.tableFor(type)
    const timestamp = Date.now()
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      let entityId = id
      if (id > 0) {
        const owner = await tx.querySql(`SELECT 1 FROM ${table} WHERE id=? AND story_id=?`, [id, storyId])
        try { if (!owner.goToFirstRow()) { throw new Error('记录已失效，请刷新列表') } } finally { owner.close() }
        await tx.execute(`UPDATE ${table} SET name=?, description=?, updated_at=? WHERE id=? AND story_id=?`,
          [normalizedName, description.trim(), timestamp, id, storyId])
      } else {
        entityId = await tx.insert(table, {
          story_id: storyId, name: normalizedName, description: description.trim(), created_at: timestamp, updated_at: timestamp
        })
      }
      const summary = description.replace(/\s+/g, ' ').trim().substring(0, 20)
      await tx.execute('INSERT OR REPLACE INTO context_cache(story_id,entity_type,entity_id,summary,updated_at) VALUES(?,?,?,?,?)',
        [storyId, type, entityId, summary, timestamp])
      await tx.commit()
      return entityId
    } catch (error) {
      await tx.rollback()
      throw new Error(error instanceof Error ? error.message : String(error))
    }
  }

  async deleteEntity(storyId: string, type: StoryEntityType, id: number): Promise<void> {
    const database = await this.getDatabase()
    const table = this.tableFor(type)
    await deleteAtomically(`${this.context.filesDir}/${this.storeName}`, database, async (tx) => {
    if (type === 'character') {
      await tx.execute('DELETE FROM timeline WHERE story_id = ? AND (character_id = ? OR character_state_id IN (SELECT id FROM character_states WHERE story_id = ? AND character_id = ?))', [storyId, id, storyId, id])
      await tx.execute('DELETE FROM character_states WHERE story_id = ? AND character_id = ?', [storyId, id])
    } else if (type === 'location') {
      await tx.execute('DELETE FROM timeline WHERE story_id = ? AND location_id = ?', [storyId, id])
    } else {
      await tx.execute('DELETE FROM timeline WHERE story_id = ? AND event_id = ?', [storyId, id])
    }
    await tx.execute('DELETE FROM context_cache WHERE story_id = ? AND entity_type = ? AND entity_id = ?', [storyId, type, id])
    await tx.execute(`DELETE FROM ${table} WHERE story_id = ? AND id = ?`, [storyId, id])
    })
  }

  /** 保存统一对象。除非传入明确 id，否则同名对象也会保留为独立记录。 */
  async saveStoryObject(storyId: string, objectType: StoryObjectType, canonicalName: string,
    aliases: string = '', summary: string = '', status: string = 'draft', isConfirmed: boolean = false,
    id: number = 0): Promise<number> {
    const database = await this.getDatabase()
    this.validateStoryObjectType(objectType)
    const normalizedStoryId = storyId.trim()
    const normalizedName = canonicalName.trim()
    if (normalizedStoryId.length === 0 || normalizedName.length === 0) {
      throw new Error('故事对象信息不能为空')
    }
    const now = Date.now()
    if (id > 0) {
      const owner = await database.querySql('SELECT id FROM story_objects WHERE id = ? AND story_id = ?', [id, normalizedStoryId])
      let exists = false
      try {
        exists = owner.goToFirstRow()
      } finally {
        owner.close()
      }
      if (!exists) {
        throw new Error('故事对象不存在或不属于当前故事')
      }
      await database.executeSql(
        'UPDATE story_objects SET object_type = ?, canonical_name = ?, aliases = ?, summary = ?, status = ?, updated_at = ?, is_confirmed = ? WHERE id = ? AND story_id = ?',
        [objectType, normalizedName, aliases.trim(), summary.trim(), status.trim(), now, isConfirmed ? 1 : 0, id, normalizedStoryId])
      return id
    }
    return await database.insert('story_objects', {
      story_id: normalizedStoryId,
      object_type: objectType,
      canonical_name: normalizedName,
      aliases: aliases.trim(),
      summary: summary.trim(),
      status: status.trim() || 'draft',
      created_at: now,
      updated_at: now,
      is_confirmed: isConfirmed ? 1 : 0
    })
  }

  async listStoryObjects(storyId: string, objectType?: StoryObjectType): Promise<StoryObject[]> {
    const database = await this.getDatabase()
    const args: Array<string> = [storyId]
    let sql = 'SELECT id, story_id, object_type, canonical_name, aliases, summary, status, created_at, updated_at, is_confirmed FROM story_objects WHERE story_id = ?'
    if (objectType !== undefined) {
      this.validateStoryObjectType(objectType)
      sql += ' AND object_type = ?'
      args.push(objectType)
    }
    sql += ' ORDER BY updated_at DESC, id DESC'
    const resultSet = await database.querySql(sql, args)
    const result: StoryObject[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new StoryObject(resultSet.getLong(0), resultSet.getString(1),
            resultSet.getString(2) as StoryObjectType, resultSet.getString(3), resultSet.getString(4),
            resultSet.getString(5), resultSet.getString(6), resultSet.getLong(7), resultSet.getLong(8),
            resultSet.getLong(9) === 1))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  /** Read original evidence for this identity only, without merging same-name records. */
  async listObjectEvidence(storyId: string, objectId: number): Promise<StoryObjectEvidence[]> {
    const rows = await (await this.getDatabase()).querySql(`SELECT m.id,c.source_id,m.start_offset,m.end_offset,m.quote,c.start_offset,c.text
      FROM object_mentions m JOIN story_objects o ON o.id=m.object_id AND o.story_id=m.story_id
      JOIN story_chunks c ON c.id=m.chunk_id AND c.story_id=m.story_id
      WHERE m.story_id=? AND m.object_id=? ORDER BY c.source_id,m.start_offset,m.id LIMIT 50`, [storyId, objectId])
    const result: StoryObjectEvidence[] = []
    try {
      if (rows.goToFirstRow()) { do {
        const item = new StoryObjectEvidence()
        item.id = rows.getLong(0); item.sourceId = rows.getString(1); item.start = rows.getLong(2); item.end = rows.getLong(3); item.quote = rows.getString(4)
        const start = rows.getLong(5); const text = rows.getString(6)
        item.matchesSource = item.start >= start && item.end <= start + text.length && item.end > item.start && text.substring(item.start - start, item.end - start) === item.quote
        result.push(item)
      } while (rows.goToNextRow()) }
    } finally { rows.close() }
    return result
  }

  async saveStoryChunk(storyId: string, sourceId: string, sequenceNo: number, startOffset: number,
    endOffset: number, text: string): Promise<number> {
    const database = await this.getDatabase()
    if (storyId.trim().length === 0 || sourceId.trim().length === 0 || !Number.isSafeInteger(sequenceNo) ||
      sequenceNo < 0 || !Number.isSafeInteger(startOffset) || !Number.isSafeInteger(endOffset) ||
      startOffset < 0 || endOffset - startOffset !== text.length) {
      throw new Error('原文分块信息无效')
    }
    const existing = await database.querySql(
      'SELECT id, text FROM story_chunks WHERE story_id = ? AND source_id = ? AND sequence_no = ? AND start_offset = ? AND end_offset = ?',
      [storyId, sourceId, sequenceNo, startOffset, endOffset])
    try {
      if (existing.goToFirstRow()) {
        if (existing.getString(1) !== text) { throw new Error('同一原文位置内容发生变化，请使用新的导入来源') }
        return existing.getLong(0)
      }
    } finally {
      existing.close()
    }
    return await database.insert('story_chunks', {
      story_id: storyId,
      source_id: sourceId,
      sequence_no: sequenceNo,
      start_offset: startOffset,
      end_offset: endOffset,
      text: text,
      created_at: Date.now()
    })
  }

  async saveObjectMention(storyId: string, objectId: number, chunkId: number, startOffset: number,
    endOffset: number, quote: string, confidence: number = 0, isConfirmed: boolean = false): Promise<number> {
    const database = await this.getDatabase()
    if (!Number.isSafeInteger(objectId) || objectId <= 0 || !Number.isSafeInteger(chunkId) || chunkId <= 0 ||
      !Number.isSafeInteger(startOffset) || !Number.isSafeInteger(endOffset) || startOffset < 0 ||
      endOffset <= startOffset || !Number.isFinite(confidence)) {
      throw new Error('对象证据信息无效')
    }
    const objectOwner = await database.querySql('SELECT id FROM story_objects WHERE id = ? AND story_id = ?', [objectId, storyId])
    let objectExists = false
    try { objectExists = objectOwner.goToFirstRow() } finally { objectOwner.close() }
    if (!objectExists) {
      throw new Error('对象证据必须属于同一个故事')
    }
    const chunkOwner = await database.querySql('SELECT start_offset, end_offset, text FROM story_chunks WHERE id = ? AND story_id = ?', [chunkId, storyId])
    try {
      if (!chunkOwner.goToFirstRow() || startOffset < chunkOwner.getLong(0) || endOffset > chunkOwner.getLong(1) ||
        chunkOwner.getString(2).substring(startOffset - chunkOwner.getLong(0), endOffset - chunkOwner.getLong(0)) !== quote) {
        throw new Error('对象证据偏移或引文与原文不一致')
      }
    } finally { chunkOwner.close() }
    return await database.insert('object_mentions', {
      story_id: storyId,
      object_id: objectId,
      chunk_id: chunkId,
      start_offset: startOffset,
      end_offset: endOffset,
      quote: quote,
      confidence: Math.max(0, Math.min(1, confidence)),
      is_confirmed: isConfirmed ? 1 : 0,
      created_at: Date.now()
    })
  }

  /** 隔离旧版首次出现定位的未确认资料；保留用户确认/编辑资料和原始证据供复查。 */
  async quarantineLegacyImportCandidates(storyId: string, sourceId: string): Promise<void> {
    const prefix = `candidate:${sourceId}:`
    await (await this.getDatabase()).executeSql(
      "UPDATE story_objects SET status = 'legacy-evidence-review' WHERE story_id = ? AND is_confirmed = 0 AND substr(status, 1, ?) = ? AND length(status) > ? AND substr(status, ?) NOT GLOB '*[^0-9]*'",
      [storyId, prefix.length, prefix, prefix.length, prefix.length + 1])
  }

  /** 导入来源不可变；先登记并核对摘要，再允许修改检索或对象记录。 */
  async verifyImportBlock(storyId: string, sourceId: string, blockIndex: number, start: number,
    end: number, digest: string, text: string, repairing: boolean = false): Promise<void> {
    if (!storyId.trim() || !sourceId.trim() || !Number.isSafeInteger(blockIndex) || blockIndex < 0 ||
      !Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start < 0 || end - start !== text.length || !/^[a-f0-9]{64}$/.test(digest)) {
      throw new Error('导入来源完整性信息无效')
    }
    const transaction = await (await this.getDatabase()).createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const overlaps = await transaction.querySql(
        'SELECT start_offset, end_offset, text FROM story_chunks WHERE story_id = ? AND source_id = ? AND start_offset < ? AND end_offset > ?',
        [storyId, sourceId, end, start])
      try {
        if (overlaps.goToFirstRow()) {
          do {
            const oldStart = overlaps.getLong(0)
            const oldEnd = overlaps.getLong(1)
            const overlapStart = Math.max(start, oldStart)
            const overlapEnd = Math.min(end, oldEnd)
            if (overlaps.getString(2).substring(overlapStart - oldStart, overlapEnd - oldStart) !==
              text.substring(overlapStart - start, overlapEnd - start)) {
              throw new Error('同一来源的重叠原文不一致，请核对文件并重新导入')
            }
          } while (overlaps.goToNextRow())
        }
      } finally { overlaps.close() }
      const block = await transaction.querySql(
        'SELECT start_offset, end_offset, digest FROM import_evidence_blocks WHERE story_id = ? AND source_id = ? AND block_index = ?',
        [storyId, sourceId, blockIndex])
      let exists = false
      try {
        exists = block.goToFirstRow()
        if (exists && (block.getLong(0) !== start || block.getLong(1) !== end || block.getString(2) !== digest)) {
          throw new Error('同一导入来源内容或偏移发生变化，请重新导入为新的来源')
        }
      } finally { block.close() }
      if (!exists) {
        const id = await transaction.insert('import_evidence_blocks', {
          story_id: storyId, source_id: sourceId, block_index: blockIndex, start_offset: start, end_offset: end,
          digest: digest, is_complete: 0
        })
        if (id <= 0) { throw new Error('导入完整性记录保存失败') }
      } else if (!repairing) {
        // 补索引时已核对偏移、正文与摘要。不要把相同的完整原文降级，触发器会清空原作档案。
        // 新块仍从未完成开始；检索是否可用由 rag_import_versions 独立控制。
        await transaction.execute(
          'UPDATE import_evidence_blocks SET is_complete = 0 WHERE story_id = ? AND source_id = ? AND block_index = ?',
          [storyId, sourceId, blockIndex])
      }
      await transaction.commit()
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      try { await transaction.rollback() } catch (rollbackError) {
        throw new Error(`${message}；事务回滚失败：${String(rollbackError)}`)
      }
      throw new Error(message)
    }
  }

  async finishImportBlock(storyId: string, sourceId: string, blockIndex: number): Promise<void> {
    await (await this.getDatabase()).executeSql(
      'UPDATE import_evidence_blocks SET is_complete = 1 WHERE story_id = ? AND source_id = ? AND block_index = ?',
      [storyId, sourceId, blockIndex])
  }

  async hasCompleteImportBlocks(storyId: string, sourceId: string): Promise<boolean> {
    return await completeImportBlocks(await this.getDatabase(), storyId, sourceId)
  }

  /** 出现位置为幂等键；对象、引文与映射在同一独立事务内提交，失败全部回滚。 */
  async saveImportCandidate(storyId: string, sourceId: string, chunkId: number,
    candidate: ObjectCandidate, offset: number = 0): Promise<number> {
    this.validateStoryObjectType(candidate.objectType)
    const start = offset + candidate.startOffset
    const end = offset + candidate.endOffset
    if (!storyId.trim() || !sourceId.trim() || !Number.isSafeInteger(chunkId) || chunkId <= 0 ||
      !Number.isSafeInteger(offset) || offset < 0 || !Number.isSafeInteger(candidate.startOffset) || candidate.startOffset < 0 ||
      !Number.isSafeInteger(candidate.endOffset) || !Number.isSafeInteger(start) || !Number.isSafeInteger(end) ||
      candidate.name.trim() !== candidate.name || !candidate.name || candidate.name.length > 40 ||
      end - start !== candidate.name.length || (candidate.basis !== 'label' && candidate.basis !== 'pattern')) {
      throw new Error('导入对象出现信息无效')
    }
    const transaction = await (await this.getDatabase()).createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const chunk = await transaction.querySql(
        'SELECT source_id, start_offset, end_offset, text FROM story_chunks WHERE id = ? AND story_id = ?', [chunkId, storyId])
      try {
        if (!chunk.goToFirstRow() || chunk.getString(0) !== sourceId || start < chunk.getLong(1) || end > chunk.getLong(2) ||
          chunk.getString(3).substring(start - chunk.getLong(1), end - chunk.getLong(1)) !== candidate.name) {
          throw new Error('候选对象必须来自当前来源的精确原文位置')
        }
      } finally { chunk.close() }
      const existing = await transaction.querySql(
        'SELECT object_id, mention_id, name, is_deleted FROM import_object_candidates WHERE story_id = ? AND source_id = ? AND object_type = ? AND start_offset = ? AND end_offset = ?',
        [storyId, sourceId, candidate.objectType, start, end])
      let objectId = 0
      let mentionId = 0
      let mapped = false
      let deleted = false
      try {
        mapped = existing.goToFirstRow()
        if (mapped) {
          if (existing.getString(2) !== candidate.name) { throw new Error('导入来源同一位置出现冲突') }
          deleted = existing.getLong(3) === 1
          if (!deleted) {
            if (existing.isColumnNull(0) || existing.isColumnNull(1)) { throw new Error('候选证据映射缺少身份或证据编号') }
            objectId = existing.getLong(0); mentionId = existing.getLong(1)
          }
        }
      } finally { existing.close() }
      if (deleted) { await transaction.commit(); return 0 }
      if (mapped) {
        const object = await transaction.querySql('SELECT id FROM story_objects WHERE id = ? AND story_id = ?', [objectId, storyId])
        try { if (!object.goToFirstRow()) { throw new Error('候选身份映射损坏，不能按名字猜测身份') } } finally { object.close() }
      } else {
        const now = Date.now()
        objectId = await transaction.insert('story_objects', {
          story_id: storyId, object_type: candidate.objectType, canonical_name: candidate.name, aliases: '', summary: '',
          status: 'import-evidence-candidate', created_at: now, updated_at: now, is_confirmed: 0
        })
        if (objectId <= 0) { throw new Error('导入对象保存失败') }
      }
      let validMention = false
      if (mentionId > 0) {
        const mention = await transaction.querySql(
          'SELECT m.story_id, m.object_id, m.start_offset, m.end_offset, m.quote, c.source_id, c.start_offset, c.end_offset, c.text FROM object_mentions m LEFT JOIN story_chunks c ON c.id = m.chunk_id AND c.story_id = m.story_id WHERE m.id = ?', [mentionId])
        try {
          if (mention.goToFirstRow()) {
            if (mention.getString(0) !== storyId || mention.getLong(1) !== objectId || mention.getLong(2) !== start ||
              mention.getLong(3) !== end || mention.getString(4) !== candidate.name || mention.isColumnNull(5) || mention.getString(5) !== sourceId ||
              start < mention.getLong(6) || end > mention.getLong(7) ||
              mention.getString(8).substring(start - mention.getLong(6), end - mention.getLong(6)) !== candidate.name) {
              throw new Error('已有对象证据损坏，需要核查原文，不能静默替换')
            }
            validMention = true
          }
        } finally { mention.close() }
      }
      if (!validMention) {
        mentionId = await transaction.insert('object_mentions', {
          story_id: storyId, object_id: objectId, chunk_id: chunkId, start_offset: start, end_offset: end,
          quote: candidate.name, confidence: 0.5, is_confirmed: 0, created_at: Date.now()
        })
        if (mentionId <= 0) { throw new Error('导入对象证据保存失败') }
      }
      if (mapped) {
        await transaction.execute(
          'UPDATE import_object_candidates SET mention_id = ? WHERE story_id = ? AND source_id = ? AND object_type = ? AND start_offset = ? AND end_offset = ?',
          [mentionId, storyId, sourceId, candidate.objectType, start, end])
      } else {
        const mappingId = await transaction.insert('import_object_candidates', {
          story_id: storyId, source_id: sourceId, object_type: candidate.objectType, start_offset: start, end_offset: end,
          name: candidate.name, basis: candidate.basis, object_id: objectId, mention_id: mentionId, is_deleted: 0
        })
        if (mappingId <= 0) { throw new Error('对象证据映射保存失败') }
      }
      await transaction.commit()
      return objectId
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      try { await transaction.rollback() } catch (rollbackError) {
        throw new Error(`${message}；事务回滚失败：${String(rollbackError)}`)
      }
      throw new Error(message)
    }
  }

  async saveObjectRelation(storyId: string, subjectObjectId: number, relationType: string,
    objectObjectId: number, evidenceMentionId: number = 0, isConfirmed: boolean = false): Promise<number> {
    const database = await this.getDatabase()
    if (storyId.trim().length === 0 || !Number.isSafeInteger(subjectObjectId) || subjectObjectId <= 0 ||
      !Number.isSafeInteger(objectObjectId) || objectObjectId <= 0 || !Number.isSafeInteger(evidenceMentionId) ||
      evidenceMentionId < 0 || relationType.trim().length === 0) {
      throw new Error('对象关系信息无效')
    }
    const owners = await database.querySql(
      'SELECT COUNT(*) FROM story_objects WHERE story_id = ? AND id IN (?, ?)', [storyId, subjectObjectId, objectObjectId])
    let ownerCount = 0
    try { if (owners.goToFirstRow()) { ownerCount = owners.getLong(0) } } finally { owners.close() }
    if (ownerCount !== 2) {
      throw new Error('对象关系两端必须属于同一个故事')
    }
    if (evidenceMentionId > 0) {
      const evidence = await database.querySql('SELECT id FROM object_mentions WHERE story_id = ? AND id = ?', [storyId, evidenceMentionId])
      try {
        if (!evidence.goToFirstRow()) { throw new Error('关系证据不存在或不属于当前故事') }
      } finally { evidence.close() }
    }
    return await database.insert('object_relations', {
      story_id: storyId,
      subject_object_id: subjectObjectId,
      relation_type: relationType.trim(),
      object_object_id: objectObjectId,
      evidence_mention_id: evidenceMentionId,
      is_confirmed: isConfirmed ? 1 : 0,
      created_at: Date.now()
    })
  }

  async saveObjectState(storyId: string, objectId: number, stateName: string, description: string,
    validFrom: number, validTo: number = 0, sourceSequence: number = 0, isConfirmed: boolean = false): Promise<number> {
    const database = await this.getDatabase()
    if (storyId.trim().length === 0 || objectId <= 0 || !Number.isSafeInteger(validFrom) || validFrom < 0 ||
      !Number.isSafeInteger(validTo) || validTo < 0 || (validTo > 0 && validTo < validFrom) ||
      !Number.isSafeInteger(sourceSequence) || sourceSequence < 0) {
      throw new Error('对象状态信息无效')
    }
    const owner = await database.querySql('SELECT id FROM story_objects WHERE id = ? AND story_id = ?', [objectId, storyId])
    let exists = false
    try { exists = owner.goToFirstRow() } finally { owner.close() }
    if (!exists) {
      throw new Error('对象状态必须属于当前故事')
    }
    return await database.insert('object_states', {
      story_id: storyId,
      object_id: objectId,
      state_name: stateName.trim(),
      description: description.trim(),
      valid_from: validFrom,
      valid_to: validTo,
      source_sequence: sourceSequence,
      is_confirmed: isConfirmed ? 1 : 0,
      created_at: Date.now(),
      updated_at: Date.now()
    })
  }

  async deleteStoryObject(storyId: string, objectId: number): Promise<void> {
    const database = await this.getDatabase()
    await deleteAtomically(`${this.context.filesDir}/${this.storeName}`, database, async (transaction) => {
    const owner = await transaction.querySql('SELECT id FROM story_objects WHERE id = ? AND story_id = ?', [objectId, storyId])
    try {
      if (!owner.goToFirstRow()) {
        return
      }
    } finally {
      owner.close()
    }
      await transaction.execute('UPDATE import_object_candidates SET object_id = NULL, mention_id = NULL, is_deleted = 1 WHERE story_id = ? AND object_id = ?', [storyId, objectId])
      await transaction.execute('DELETE FROM object_relations WHERE story_id = ? AND (subject_object_id = ? OR object_object_id = ? OR evidence_mention_id IN (SELECT id FROM object_mentions WHERE story_id = ? AND object_id = ?))', [storyId, objectId, objectId, storyId, objectId])
      await transaction.execute('DELETE FROM object_mentions WHERE story_id = ? AND object_id = ?', [storyId, objectId])
      await transaction.execute('DELETE FROM object_states WHERE story_id = ? AND object_id = ?', [storyId, objectId])
      await transaction.execute('DELETE FROM story_objects WHERE story_id = ? AND id = ?', [storyId, objectId])
    })
  }

  /** 独立人物库：资料可被多个世界观复用，不与故事内人物状态混在一起。 */
  async listGlobalCharacters(): Promise<GlobalCharacter[]> {
    const database = await this.getDatabase()
    const resultSet = await database.querySql(
      'SELECT id, name, aliases, description, personality, background, avatar_uri, created_at, updated_at, source_json FROM global_characters ORDER BY updated_at DESC, id DESC', [])
    const result: GlobalCharacter[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new GlobalCharacter(resultSet.getLong(0), resultSet.getString(1), resultSet.getString(2),
            resultSet.getString(3), resultSet.getString(4), resultSet.getString(5), resultSet.getString(6),
            resultSet.getLong(7), resultSet.getLong(8), resultSet.getString(9)))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async saveGlobalCharacter(character: GlobalCharacter): Promise<number> {
    const database = await this.getDatabase()
    const name = character.name.trim()
    if (name.length === 0) {
      throw new Error('人物名称不能为空')
    }
    const timestamp = Date.now()
    const values: relationalStore.ValuesBucket = {
      name: name,
      aliases: character.aliases.trim(),
      description: character.description.trim(),
      personality: character.personality.trim(),
      background: character.background.trim(),
      avatar_uri: character.avatarUri,
      source_json: character.sourceJson,
      updated_at: timestamp
    }
    if (character.id > 0) {
      const predicates = new relationalStore.RdbPredicates('global_characters')
      predicates.equalTo('id', character.id)
      if (!await database.update(values, predicates)) { throw new Error('人物已删除，无法保存修改') }
      return character.id
    }
    values.created_at = timestamp
    return await database.insert('global_characters', values)
  }

  async deleteGlobalCharacter(characterId: number): Promise<void> {
    const database = await this.getDatabase()
    await deleteAtomically(`${this.context.filesDir}/${this.storeName}`, database, async (tx) => {
      await tx.execute('DELETE FROM story_character_links WHERE character_id = ?', [characterId])
      await this.unlinkWorldCards(tx, characterId)
      await tx.execute('DELETE FROM global_characters WHERE id = ?', [characterId])
    })
  }

  // A character library can be opened before the world-card schema is installed.
  private async unlinkWorldCards(tx: relationalStore.Transaction, characterId: number): Promise<void> {
    const table = await tx.querySql("SELECT 1 FROM sqlite_master WHERE type='table' AND name='world_cards'")
    try { if (!table.goToFirstRow()) { return } } finally { table.close() }
    const cards = await tx.querySql('SELECT id, data_json FROM world_cards WHERE instr(data_json,?)>0', [String(characterId)])
    const changed = new Map<string, string>()
    const updated = Date.now()
    try {
      while (cards.goToNextRow()) {
        let card: WorldCard
        try { card = JSON.parse(cards.getString(1)) as WorldCard } catch (_) { continue }
        if (!card || !Array.isArray(card.characterIds) || !card.characterIds.includes(characterId)) { continue }
        card.characterIds = card.characterIds.filter((id: number) => id !== characterId)
        card.updatedAt = updated
        changed.set(cards.getString(0), JSON.stringify(card))
      }
    } finally { cards.close() }
    for (const row of changed) {
      await tx.execute('UPDATE world_cards SET data_json=?, updated_at=? WHERE id=?', [row[1], updated, row[0]])
    }
  }

  async linkCharacterToStory(storyId: string, characterId: number, roleLabel: string = ''): Promise<void> {
    const database = await this.getDatabase()
    if (storyId.trim().length === 0 || characterId <= 0) {
      throw new Error('世界观和人物不能为空')
    }
    try {
      await database.insert('story_character_links', {
        story_id: storyId,
        character_id: characterId,
        role_label: roleLabel.trim(),
        added_at: Date.now()
      })
    } catch (_) {
      await database.executeSql('UPDATE story_character_links SET role_label = ?, added_at = ? WHERE story_id = ? AND character_id = ?',
        [roleLabel.trim(), Date.now(), storyId, characterId])
    }
  }

  async unlinkCharacterFromStory(storyId: string, characterId: number): Promise<void> {
    const database = await this.getDatabase()
    await database.executeSql('DELETE FROM story_character_links WHERE story_id = ? AND character_id = ?', [storyId, characterId])
  }

  async listCharactersForStory(storyId: string): Promise<GlobalCharacter[]> {
    const database = await this.getDatabase()
    const resultSet = await database.querySql(
      'SELECT c.id, c.name, c.aliases, c.description, c.personality, c.background, c.avatar_uri, c.created_at, c.updated_at, c.source_json FROM global_characters c INNER JOIN story_character_links l ON l.character_id = c.id WHERE l.story_id = ? ORDER BY l.added_at ASC, c.id ASC',
      [storyId])
    const result: GlobalCharacter[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new GlobalCharacter(resultSet.getLong(0), resultSet.getString(1), resultSet.getString(2),
            resultSet.getString(3), resultSet.getString(4), resultSet.getString(5), resultSet.getString(6),
            resultSet.getLong(7), resultSet.getLong(8), resultSet.getString(9)))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async listVocabularyTerms(): Promise<VocabularyTerm[]> {
    const database = await this.getDatabase()
    const resultSet = await database.querySql('SELECT id, category, term, enabled FROM vocabulary_terms WHERE enabled = 1 ORDER BY category ASC, id ASC LIMIT 160', [])
    const result: VocabularyTerm[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new VocabularyTerm(resultSet.getLong(0), resultSet.getString(1), resultSet.getString(2), resultSet.getLong(3) === 1))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async addVocabularyTerm(category: string, term: string): Promise<number> {
    const database = await this.getDatabase()
    const normalizedTerm = term.trim()
    if (normalizedTerm.length === 0) {
      throw new Error('词语不能为空')
    }
    const timestamp = Date.now()
    try {
      return await database.insert('vocabulary_terms', { category: category.trim() || '通用', term: normalizedTerm, enabled: 1, created_at: timestamp, updated_at: timestamp })
    } catch (_) {
      await database.executeSql('UPDATE vocabulary_terms SET enabled = 1, updated_at = ? WHERE category = ? AND term = ?', [timestamp, category.trim() || '通用', normalizedTerm])
      return 0
    }
  }

  async deleteVocabularyTerm(id: number): Promise<void> {
    const database = await this.getDatabase()
    await database.executeSql('DELETE FROM vocabulary_terms WHERE id = ?', [id])
  }

  private tableFor(type: StoryEntityType): string {
    if (type === 'character') return 'characters'
    if (type === 'location') return 'locations'
    return 'events'
  }

  private validateStoryObjectType(objectType: StoryObjectType): void {
    const allowed: StoryObjectType[] = ['character', 'location', 'event', 'animal', 'ecology', 'item', 'organization', 'ability', 'other']
    if (allowed.indexOf(objectType) < 0) {
      throw new Error('故事对象类型无效')
    }
  }

  private async closePreviousState(database: relationalStore.RdbStore, characterId: number, validFrom: number, currentStateId: number): Promise<void> {
    if (validFrom <= 0) {
      return
    }
    await database.executeSql(
      'UPDATE character_states SET valid_to = ?, updated_at = ? WHERE character_id = ? AND is_confirmed = 1 AND id <> ? AND valid_from < ? AND (valid_to = 0 OR valid_to >= ?)',
      [validFrom - 1, Date.now(), characterId, currentStateId, validFrom, validFrom]
    )
  }

  private async upsertEntity(database: relationalStore.RdbStore, table: string, storyId: string, name: string, description: string, timestamp: number): Promise<number> {
    const normalizedName = name.trim()
    if (normalizedName.length === 0) {
      return 0
    }
    if (table === 'characters') {
      const aliasResult = await database.querySql(
        'SELECT DISTINCT entity.id FROM characters AS entity LEFT JOIN character_states AS state ON state.character_id = entity.id AND state.story_id = entity.story_id AND state.is_confirmed = 1 WHERE entity.story_id = ? AND (entity.name = ? OR state.alias = ?)',
        [storyId, normalizedName, normalizedName]
      )
      const candidates: number[] = []
      try {
        if (aliasResult.goToFirstRow()) {
          do { candidates.push(aliasResult.getLong(0)) } while (aliasResult.goToNextRow())
        }
      } finally {
        aliasResult.close()
      }
      if (candidates.length > 1) { throw new Error('人物同名或别名冲突，请先指定人物 ID') }
      if (candidates.length === 1) {
        const characterId = candidates[0]
        const characterPredicates = new relationalStore.RdbPredicates('characters')
        characterPredicates.equalTo('id', characterId).equalTo('story_id', storyId)
        await database.update({ description: description, updated_at: timestamp }, characterPredicates)
        await this.upsertContextCache(database, storyId, 'character', characterId, description, timestamp)
        return characterId
      }
    }
    const predicates = new relationalStore.RdbPredicates(table)
    predicates.equalTo('story_id', storyId)
    predicates.equalTo('name', normalizedName)
    const resultSet = await database.query(predicates, ['id'])
    let entityId: number = 0
    try {
      if (resultSet.goToFirstRow()) {
        entityId = resultSet.getLong(0)
        const values: relationalStore.ValuesBucket = {
          description: description,
          updated_at: timestamp
        }
        await database.update(values, predicates)
      }
    } finally {
      resultSet.close()
    }
    if (entityId === 0) {
      const values: relationalStore.ValuesBucket = {
        story_id: storyId,
        name: normalizedName,
        description: description,
        created_at: timestamp,
        updated_at: timestamp
      }
      if (table === 'events') {
        values.occurred_at = null
      }
      entityId = await database.insert(table, values)
    }
    await this.upsertContextCache(database, storyId, this.entityType(table), entityId, description, timestamp)
    return entityId
  }

  /** 将同一分块提取出的实体关联到时间线；重复恢复时按外键组合幂等。 */
  private async saveTimeline(
    database: relationalStore.RdbStore,
    storyId: string,
    characterIds: number[],
    locationIds: number[],
    eventIds: number[],
    sequenceNo: number,
    sourceSummary: string,
    timestamp: number
  ): Promise<void> {
    if (characterIds.length === 0 && locationIds.length === 0 && eventIds.length === 0) {
      return
    }
    const characters: Array<number | null> = characterIds.length === 0 ? [null] : characterIds
    const locations: Array<number | null> = locationIds.length === 0 ? [null] : locationIds
    const events: Array<number | null> = eventIds.length === 0 ? [null] : eventIds
    const summary = sourceSummary.replace(/\s+/g, ' ').trim().substring(0, 160)
    let inserted = 0
    for (let characterIndex = 0; characterIndex < characters.length; characterIndex++) {
      for (let locationIndex = 0; locationIndex < locations.length; locationIndex++) {
        for (let eventIndex = 0; eventIndex < events.length; eventIndex++) {
          // 防止一块文本里实体过多导致组合数量失控。
          if (inserted >= 32) {
            return
          }
          const characterId = characters[characterIndex]
          const locationId = locations[locationIndex]
          const eventId = events[eventIndex]
          const existing = await database.querySql(
            'SELECT id FROM timeline WHERE story_id = ? AND sequence_no = ? AND character_id IS ? AND location_id IS ? AND event_id IS ?',
            [storyId, sequenceNo, characterId, locationId, eventId]
          )
          let exists = false
          try {
            exists = existing.goToFirstRow()
          } finally {
            existing.close()
          }
          if (!exists) {
            await database.insert('timeline', {
              story_id: storyId,
              character_id: characterId,
              location_id: locationId,
              event_id: eventId,
              sequence_no: sequenceNo,
              summary: summary,
              created_at: timestamp
            })
            inserted++
          }
        }
      }
    }
  }

  private async upsertContextCache(
    database: relationalStore.RdbStore,
    storyId: string,
    entityType: string,
    entityId: number,
    description: string,
    timestamp: number
  ): Promise<void> {
    const summary = description.replace(/\s+/g, ' ').trim().substring(0, 20)
    const predicates = new relationalStore.RdbPredicates('context_cache')
    predicates.equalTo('story_id', storyId)
    predicates.equalTo('entity_type', entityType)
    predicates.equalTo('entity_id', entityId)
    const resultSet = await database.query(predicates, ['id'])
    try {
      if (resultSet.goToFirstRow()) {
        await database.update({ summary: summary, updated_at: timestamp }, predicates)
        return
      }
    } finally {
      resultSet.close()
    }
    await database.insert('context_cache', {
      story_id: storyId,
      entity_type: entityType,
      entity_id: entityId,
      summary: summary,
      updated_at: timestamp
    })
  }

  private entityType(table: string): string {
    if (table === 'characters') return 'character'
    if (table === 'locations') return 'location'
    return 'event'
  }

  /** 从当前分块中截取实体附近的文本，让 20 字缓存真正描述该实体。 */
  private entityDescription(source: string, name: string): string {
    const normalizedSource = source.replace(/\s+/g, ' ').trim()
    if (normalizedSource.length === 0) {
      return ''
    }
    const normalizedName = name.trim()
    const position = normalizedSource.indexOf(normalizedName)
    if (position < 0) {
      return normalizedSource.substring(0, 200)
    }
    const start = Math.max(0, position - 24)
    const end = Math.min(normalizedSource.length, position + normalizedName.length + 120)
    return normalizedSource.substring(start, end)
  }

  private async readMemories(
    database: relationalStore.RdbStore,
    table: string,
    entityType: StoryMemoryType,
    storyId: string,
    result: StoryMemory[]
  ): Promise<void> {
    const sql = `SELECT entity.name, COALESCE(cache.summary, substr(entity.description, 1, 20)), entity.updated_at FROM ${table} AS entity LEFT JOIN context_cache AS cache ON cache.story_id = entity.story_id AND cache.entity_type = ? AND cache.entity_id = entity.id WHERE entity.story_id = ? ORDER BY entity.updated_at DESC`
    const resultSet = await database.querySql(sql, [entityType, storyId])
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new StoryMemory(entityType, resultSet.getString(0), resultSet.getString(1), 0, resultSet.getLong(2), 0, 0, 0, '故事索引实体'))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
  }

  private async readCharacterMemories(database: relationalStore.RdbStore, storyId: string, sequenceNo: number, result: StoryMemory[]): Promise<void> {
    const sql = `SELECT COALESCE(state.alias, entity.name), CASE WHEN state.state_name <> '' THEN state.state_name || '：' || state.description ELSE COALESCE(NULLIF(state.description, ''), COALESCE(cache.summary, substr(entity.description, 1, 20))) END, entity.updated_at, COALESCE(state.source_sequence, 0), COALESCE(state.valid_from, 0), COALESCE(state.valid_to, 0), CASE WHEN state.id IS NULL THEN '人物基础资料' ELSE '人物状态版本' END
      FROM characters AS entity
      LEFT JOIN character_states AS state ON state.character_id = entity.id
        AND state.is_confirmed = 1 AND state.valid_from <= ?
        AND (state.valid_to = 0 OR state.valid_to >= ?)
        AND NOT EXISTS (
          SELECT 1 FROM character_states AS newer
          WHERE newer.character_id = state.character_id AND newer.is_confirmed = 1
            AND newer.valid_from <= ? AND (newer.valid_to = 0 OR newer.valid_to >= ?)
            AND newer.valid_from > state.valid_from
        )
      LEFT JOIN context_cache AS cache ON cache.story_id = entity.story_id AND cache.entity_type = 'character' AND cache.entity_id = entity.id
      WHERE entity.story_id = ? ORDER BY entity.updated_at DESC`
    const resultSet = await database.querySql(sql, [sequenceNo, sequenceNo, sequenceNo, sequenceNo, storyId])
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new StoryMemory('character', resultSet.getString(0), resultSet.getString(1), 0, resultSet.getLong(2), resultSet.getLong(3), resultSet.getLong(4), resultSet.getLong(5), resultSet.getString(6)))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
  }

  private extractKeywords(query: string): string[] {
    const result: string[] = []
    const asciiTokens = query.split(/[^a-z0-9_]+/)
    for (let index = 0; index < asciiTokens.length; index++) {
      const token = asciiTokens[index]
      if (token.length >= 2 && result.indexOf(token) < 0) {
        result.push(token)
      }
    }
    const chinese = query.replace(/[^\u4e00-\u9fff]/g, '')
    for (let index = 0; index + 1 < chinese.length; index++) {
      const token = chinese.substring(index, index + 2)
      if (result.indexOf(token) < 0) {
        result.push(token)
      }
    }
    return result
  }

  private async getDatabase(): Promise<relationalStore.RdbStore> {
    await this.init()
    if (this.database === undefined) {
      throw new Error('故事索引数据库初始化失败')
    }
    return this.database
  }

  /** 释放实例持有的连接；隔离数据库的测试和任务结束后可显式调用。 */
  async close(): Promise<void> {
    if (this.initializing !== undefined) { try { await this.initializing } catch (_) {} }
    const database = this.database
    this.database = undefined
    if (database !== undefined) { await database.close() }
  }
}
