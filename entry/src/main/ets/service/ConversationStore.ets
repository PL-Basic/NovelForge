import { StoryDataRow, databaseCatalog } from './DatabaseCatalog'
import { fileIo } from '@kit.CoreFileKit'
import { ensureNovelImportSchema } from './NovelImportStore'
import { relationalStore } from '@kit.ArkData'
import { WorldbookTurn } from '../model/WorldbookTurn'
import { ensureImportEvidenceSchema } from './ImportEvidenceSchema'
import { ensureNarrativeMemorySchema } from './NarrativeMemorySchema'
import { NarrativeSceneStore } from './NarrativeSceneStore'
import { AutomaticNarrativeMemory, ensureAutomaticMemorySchema } from './AutomaticNarrativeMemory'
import { MemoryEditorialStore } from './MemoryEditorialStore'
import { AutomaticMemorySettingsStore } from './AutomaticMemorySettingsStore'
import { NarrativeMemoryStore } from './NarrativeMemoryStore'
import { NarrativeBranchToken } from '../model/NarrativeFact'
import { NarrativeOutputReview } from '../model/NarrativeOutputReview'
import { ChatMessage } from '../model/ChatMessage'
import { Conversation, ConversationPersonaType } from '../model/Conversation'
import { AI_BUBBLE_COLORS, ConversationAiAgent } from '../model/ConversationAiAgent'
import { ConversationAiControl } from '../model/ConversationAiControl'
import { Story } from '../model/Story'
import { WorldCard, validateWorldCard, worldCardSetup } from '../model/WorldCard'
import { RagStore } from './RagStore'
import { NovelProgressStore, ensureNovelProgressSchema, bindWholeBookIn } from './NovelProgressStore'
import { ContextAssistantStore, ensureContextAssistantSchema } from './ContextAssistantStore'
import { NarrativeTimelineStore, ensureNarrativeTimelineSchema } from './NarrativeTimelineStore'
import { ConversationCastStore, ensureConversationCastSchema } from './ConversationCastStore'
import { WritingStyleStore, ensureWritingStyleSchema } from './WritingStyleStore'
import { ConversationAppearanceStore, ensureConversationAppearanceSchema } from './ConversationAppearanceStore'
import { ConversationSystemPanelStore,ensureConversationSystemPanelSchema } from './ConversationSystemPanelStore'
import { PlotPacingStore, ensurePlotPacingSchema, savePlotCheckpoint } from './PlotPacingStore'
import { PlotCheckpoint } from '../model/PlotPacing'
import { OrdinaryProseReview, OrdinaryProseTools } from '../model/OrdinaryProseReview'
import { readOrdinaryHistorySnapshot } from './OrdinaryHistoryContext'
import { OrdinaryHistorySnapshot } from '../model/OrdinaryHistory'
import { ProseMessageStore, ensureProseEditSchema } from './ProseMessageStore'
import { ProseToolsConfigStore, ensureProseToolsSchema } from './ProseToolsConfig'
import { ReplyDraft, copyReplyDrafts } from '../model/ReplyDraft'
import { ReplyDraftStore, ensureReplyDraftSchema, writeReplyDrafts } from './ReplyDraftStore'
import { deleteAtomically, ensureResourceDeletionIndexes } from './ResourceDeletion'
import { AiCallStore,ensureAiCallSchema } from './AiCallStore'
import { KnowledgeReadStore } from './KnowledgeReadStore'
import { KnowledgeLoopSettingsStore,ensureKnowledgeLoopSettingsSchema } from './KnowledgeLoopSettingsStore'

/** 本地会话数据库：书架保存 conversations，正文保存 messages。 */
export class ConversationStore {
  private readonly context: Context
  private database: relationalStore.RdbStore | undefined
  private readonly storeName: string
  private readonly rag: RagStore
  private initializing: Promise<void> | undefined

  constructor(context: Context, storeName: string = 'novelforge.db') {
    if (!/^[a-zA-Z0-9_-]+\.db$/.test(storeName)) { throw new Error('数据库名称无效') }
    this.context = context
    this.storeName = storeName
    this.rag = new RagStore(context, storeName)
  }

  async getMemoryEditor(): Promise<MemoryEditorialStore> { await this.init(); return new MemoryEditorialStore(this.database!) }

  async init(): Promise<void> {
    if (this.initializing !== undefined) { await this.initializing; return }
    if (this.database !== undefined) {
      return
    }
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
    await this.database.executeSql('CREATE TABLE IF NOT EXISTS world_cards (id TEXT PRIMARY KEY, name TEXT NOT NULL, data_json TEXT NOT NULL, updated_at INTEGER NOT NULL)')
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS stories (id TEXT PRIMARY KEY, title TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, deleted_at INTEGER NOT NULL DEFAULT 0, is_library INTEGER NOT NULL DEFAULT 0, archived_at INTEGER NOT NULL DEFAULT 0, cover_uri TEXT NOT NULL DEFAULT \'\')'
    )
    try {
      await this.database.executeSql('ALTER TABLE stories ADD COLUMN is_library INTEGER NOT NULL DEFAULT 0')
    } catch (_) {
    }
    try {
      await this.database.executeSql('ALTER TABLE stories ADD COLUMN archived_at INTEGER NOT NULL DEFAULT 0')
    } catch (_) {
    }
    try {
      await this.database.executeSql("ALTER TABLE stories ADD COLUMN cover_uri TEXT NOT NULL DEFAULT ''")
    } catch (_) {
    }
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS conversations (id TEXT PRIMARY KEY, story_id TEXT NOT NULL DEFAULT \'default\', title TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, message_count INTEGER NOT NULL DEFAULT 0, deleted_at INTEGER NOT NULL DEFAULT 0, setup TEXT NOT NULL DEFAULT \'\', perspective TEXT NOT NULL DEFAULT \'third\', opening TEXT NOT NULL DEFAULT \'\', persona_type TEXT NOT NULL DEFAULT \'god\', persona_character_id INTEGER NOT NULL DEFAULT 0, persona_name TEXT NOT NULL DEFAULT \'\')'
    )
    // 为已经创建过的第一版数据库补列，重复执行会被安全忽略。
    try {
      await this.database.executeSql("ALTER TABLE conversations ADD COLUMN story_id TEXT NOT NULL DEFAULT 'default'")
    } catch (_) {
      // 列已存在时无需迁移。
    }
    try {
      await this.database.executeSql('ALTER TABLE conversations ADD COLUMN deleted_at INTEGER NOT NULL DEFAULT 0')
    } catch (_) {
      // 列已存在时无需迁移。
    }
    try {
      await this.database.executeSql("ALTER TABLE conversations ADD COLUMN setup TEXT NOT NULL DEFAULT ''")
    } catch (_) {
      // 列已存在时无需迁移。
    }
    try {
      await this.database.executeSql("ALTER TABLE conversations ADD COLUMN perspective TEXT NOT NULL DEFAULT 'third'")
    } catch (_) {
    }
    try {
      await this.database.executeSql("ALTER TABLE conversations ADD COLUMN opening TEXT NOT NULL DEFAULT ''")
    } catch (_) {
    }
    try {
      await this.database.executeSql("ALTER TABLE conversations ADD COLUMN persona_type TEXT NOT NULL DEFAULT 'god'")
    } catch (_) {
    }
    try {
      await this.database.executeSql('ALTER TABLE conversations ADD COLUMN persona_character_id INTEGER NOT NULL DEFAULT 0')
    } catch (_) {
    }
    try {
      await this.database.executeSql("ALTER TABLE conversations ADD COLUMN persona_name TEXT NOT NULL DEFAULT ''")
    } catch (_) {
    }
    // Existing conversations retain their story mode, including blank stories.
    const fields = await this.database.querySql('PRAGMA table_info(conversations)')
    let hasDirectChat = false
    try {
      if (fields.goToFirstRow()) {
        do { if (fields.getString(1) === 'direct_chat') { hasDirectChat = true; break } } while (fields.goToNextRow())
      }
    } finally { fields.close() }
    if (!hasDirectChat) {
      await this.database.executeSql('ALTER TABLE conversations ADD COLUMN direct_chat INTEGER NOT NULL DEFAULT 0')
    }
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_conversation_kind_updated ON conversations(direct_chat, deleted_at, updated_at DESC)')
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, content TEXT NOT NULL, role TEXT NOT NULL, timestamp INTEGER NOT NULL, is_error INTEGER NOT NULL DEFAULT 0, reasoning TEXT NOT NULL DEFAULT \'\')'
    )
    try {
      await this.database.executeSql("ALTER TABLE messages ADD COLUMN reasoning TEXT NOT NULL DEFAULT ''")
    } catch (_) {
    }
    for (const column of ["agent_slot INTEGER NOT NULL DEFAULT -1", "agent_name TEXT NOT NULL DEFAULT ''", "agent_avatar TEXT NOT NULL DEFAULT ''", "agent_color TEXT NOT NULL DEFAULT ''", "agent_model TEXT NOT NULL DEFAULT ''", "collaboration_id TEXT NOT NULL DEFAULT ''", 'collaboration_round INTEGER NOT NULL DEFAULT 0']) {
      try { await this.database.executeSql(`ALTER TABLE messages ADD COLUMN ${column}`) } catch (_) {}
    }
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS conversation_ai_agents (id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL, slot_index INTEGER NOT NULL, model TEXT NOT NULL DEFAULT \'\', role_name TEXT NOT NULL DEFAULT \'\', avatar_uri TEXT NOT NULL DEFAULT \'\', bubble_color TEXT NOT NULL DEFAULT \'#2F6BEE\', enabled INTEGER NOT NULL DEFAULT 1, UNIQUE(conversation_id, slot_index))'
    )
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_conversation_ai_agents_conversation ON conversation_ai_agents(conversation_id, slot_index)')
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS conversation_ai_controls (conversation_id TEXT PRIMARY KEY, max_rounds INTEGER NOT NULL DEFAULT 6, max_replies_per_round INTEGER NOT NULL DEFAULT 1, manual_continue INTEGER NOT NULL DEFAULT 1, current_round INTEGER NOT NULL DEFAULT 0, stopped INTEGER NOT NULL DEFAULT 0, FOREIGN KEY(conversation_id) REFERENCES conversations(id))'
    )
    try { await this.database.executeSql('ALTER TABLE conversation_ai_controls ADD COLUMN current_round INTEGER NOT NULL DEFAULT 0') } catch (_) {}
    try { await this.database.executeSql('ALTER TABLE conversation_ai_controls ADD COLUMN stopped INTEGER NOT NULL DEFAULT 0') } catch (_) {}
    try { await this.database.executeSql("ALTER TABLE conversation_ai_controls ADD COLUMN run_id TEXT NOT NULL DEFAULT ''") } catch (_) {}
    try { await this.database.executeSql('ALTER TABLE conversation_ai_controls ADD COLUMN next_reply INTEGER NOT NULL DEFAULT 0') } catch (_) {}
    try { await this.database.executeSql('ALTER TABLE conversation_ai_controls ADD COLUMN input_message_id INTEGER NOT NULL DEFAULT 0') } catch (_) {}
    try { await this.database.executeSql('ALTER TABLE conversation_ai_controls ADD COLUMN input_timestamp INTEGER NOT NULL DEFAULT 0') } catch (_) {}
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
    // 跨世界观复用的人物资料与世界关联。由 StoryIndexStore 提供 CRUD，这里也保证会话先初始化数据库时表已存在。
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
      'CREATE TABLE IF NOT EXISTS object_mentions (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, object_id INTEGER NOT NULL, chunk_id INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, quote TEXT NOT NULL, confidence REAL NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)'
    )
    await ensureImportEvidenceSchema(this.database)
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS object_relations (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, subject_object_id INTEGER NOT NULL, relation_type TEXT NOT NULL, object_object_id INTEGER NOT NULL, evidence_mention_id INTEGER NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)'
    )
    await this.database.executeSql(
      'CREATE TABLE IF NOT EXISTS object_states (id INTEGER PRIMARY KEY AUTOINCREMENT, story_id TEXT NOT NULL, object_id INTEGER NOT NULL, state_name TEXT NOT NULL DEFAULT \'\', description TEXT NOT NULL DEFAULT \'\', valid_from INTEGER NOT NULL DEFAULT 0, valid_to INTEGER NOT NULL DEFAULT 0, source_sequence INTEGER NOT NULL DEFAULT 0, is_confirmed INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
    )
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_conversations_story_updated ON conversations(story_id, deleted_at, updated_at)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_messages_conversation_id ON messages(conversation_id, id)')
    await this.database.executeSql('CREATE INDEX IF NOT EXISTS idx_context_cache_story_entity ON context_cache(story_id, entity_type, entity_id)')
    await ensureResourceDeletionIndexes(this.database)
    await ensureNarrativeMemorySchema(this.database)
    await ensureNovelImportSchema(this.database)
    await this.rag.init()
    await ensureNovelProgressSchema(this.database)
    await ensureNarrativeTimelineSchema(this.database)
    await ensureAutomaticMemorySchema(this.database)
    await ensureContextAssistantSchema(this.database)
    await ensureConversationCastSchema(this.database)
    await ensureWritingStyleSchema(this.database)
    await ensureAiCallSchema(this.database)
    await ensureKnowledgeLoopSettingsSchema(this.database)
    await ensureConversationAppearanceSchema(this.database)
    await ensureConversationSystemPanelSchema(this.database)
    await ensurePlotPacingSchema(this.database)
    await ensureProseEditSchema(this.database)
    await ensureProseToolsSchema(this.database)
    await ensureReplyDraftSchema(this.database)
    } catch (error) {
      const database = this.database
      this.database = undefined
      try { await database.close() } catch (_) { console.error('初始化失败后的数据库关闭失败') }
      throw new Error(error instanceof Error ? error.message : String(error))
    }
  }

  async getNarrativeMemory(): Promise<NarrativeMemoryStore> {
    return new NarrativeMemoryStore(await this.getDatabase())
  }

  async getNarrativeScene(): Promise<NarrativeSceneStore> {
    return new NarrativeSceneStore(await this.getDatabase())
  }

  async getContextAssistant(): Promise<ContextAssistantStore> {
    return new ContextAssistantStore(await this.getDatabase())
  }

  async listStoryData(storyId: string = ''): Promise<StoryDataRow[]> {
    return await databaseCatalog(await this.getDatabase(), storyId)
  }

  async getNovelProgress(): Promise<NovelProgressStore> {
    return new NovelProgressStore(await this.getDatabase())
  }

  async getAutomaticMemory(): Promise<AutomaticNarrativeMemory> {
    return new AutomaticNarrativeMemory(await this.getDatabase())
  }

  async getAutomaticMemorySettings(): Promise<AutomaticMemorySettingsStore> {
    return new AutomaticMemorySettingsStore(await this.getDatabase())
  }

  async getCast(): Promise<ConversationCastStore> { return new ConversationCastStore(await this.getDatabase()) }

  async getWritingStyle(): Promise<WritingStyleStore> { return new WritingStyleStore(await this.getDatabase()) }
  async getWritingStyleLibrary(): Promise<WritingStyleStore> { return new WritingStyleStore(await this.getDatabase(),true) }
  async getAiCalls():Promise<AiCallStore>{return new AiCallStore(await this.getDatabase())}
  async getKnowledge():Promise<KnowledgeReadStore>{return new KnowledgeReadStore(await this.getDatabase())}
  async getKnowledgeSettings():Promise<KnowledgeLoopSettingsStore>{return new KnowledgeLoopSettingsStore(await this.getDatabase())}
  async getAppearance(): Promise<ConversationAppearanceStore> { return new ConversationAppearanceStore(await this.getDatabase()) }
  async getPlotPacing(): Promise<PlotPacingStore> { return new PlotPacingStore(await this.getDatabase()) }

  async getSystemPanel(): Promise<ConversationSystemPanelStore> { return new ConversationSystemPanelStore(await this.getDatabase()) }
  async getProseEdits(): Promise<ProseMessageStore> { return new ProseMessageStore(await this.getDatabase()) }
  async getProseToolsConfig(): Promise<ProseToolsConfigStore> { return new ProseToolsConfigStore(await this.getDatabase()) }
  async getReplyDrafts(): Promise<ReplyDraftStore> { return new ReplyDraftStore(await this.getDatabase()) }

  async getNarrativeTimeline(): Promise<NarrativeTimelineStore> {
    return new NarrativeTimelineStore(await this.getDatabase())
  }

  async listConversations(storyId?: string, limit: number = 0, kind: 'all' | 'story' | 'direct' = 'all'): Promise<Conversation[]> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('conversations')
    predicates.equalTo('deleted_at', 0)
    if (kind !== 'all') { predicates.equalTo('direct_chat', kind === 'direct' ? 1 : 0) }
    if (storyId !== undefined) {
      predicates.equalTo('story_id', storyId)
    }
    predicates.orderByDesc('updated_at')
    if (limit > 0) { predicates.limitAs(limit) }
    const resultSet = await database.query(predicates, ['id', 'story_id', 'title', 'created_at', 'updated_at', 'message_count', 'deleted_at', 'setup', 'perspective', 'opening', 'persona_type', 'persona_character_id', 'persona_name', 'direct_chat'])
    const result: Conversation[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new Conversation(
            resultSet.getString(0),
            resultSet.getString(1),
            resultSet.getString(2),
            resultSet.getLong(3),
            resultSet.getLong(4),
            resultSet.getLong(5),
            resultSet.getLong(6),
            resultSet.getString(7),
            this.normalizePerspective(resultSet.getString(8)),
            resultSet.getString(9),
            this.normalizePersonaType(resultSet.getString(10)),
            resultSet.getLong(11),
            resultSet.getString(12),
            resultSet.getLong(13) === 1
          ))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async getConversation(conversationId: string): Promise<Conversation | undefined> {
    const database = await this.getDatabase()
    return this.findConversation(database, conversationId)
  }

  async listStories(includeArchived: boolean = false): Promise<Story[]> {
    const database = await this.getDatabase()
    const storyPredicates = new relationalStore.RdbPredicates('stories')
    storyPredicates.equalTo('deleted_at', 0)
    storyPredicates.equalTo('is_library', 1)
    if (!includeArchived) {
      storyPredicates.equalTo('archived_at', 0)
    }
    storyPredicates.orderByDesc('updated_at')
    const storyResult = await database.query(storyPredicates, ['id', 'title', 'created_at', 'updated_at', 'deleted_at', 'is_library', 'archived_at', 'cover_uri'])
    const result: Story[] = []
    try {
      if (storyResult.goToFirstRow()) {
        do {
          const storyId = storyResult.getString(0)
          const conversationPredicates = new relationalStore.RdbPredicates('conversations')
          conversationPredicates.equalTo('story_id', storyId)
          conversationPredicates.equalTo('deleted_at', 0)
          const conversationResult = await database.query(conversationPredicates, ['id'])
          let conversationCount = 0
          try {
            if (conversationResult.goToFirstRow()) {
              do {
                conversationCount++
              } while (conversationResult.goToNextRow())
            }
          } finally {
            conversationResult.close()
          }
            result.push(new Story(
            storyId,
            storyResult.getString(1),
            storyResult.getLong(2),
            storyResult.getLong(3),
            conversationCount,
            storyResult.getLong(4),
            storyResult.getLong(5) === 1,
            storyResult.getLong(6),
            storyResult.getString(7)
          ))
        } while (storyResult.goToNextRow())
      }
    } finally {
      storyResult.close()
    }
    return result
  }

  async createDirectChat(title: string): Promise<Conversation> {
    return this.createConversation(title, undefined, '', 'third', '', 'god', 0, '', [], '', true)
  }

  async startDirectChat(content: string): Promise<Conversation> {
    const input = content.trim()
    if (!input) { throw new Error('请输入消息') }
    const letters = Array.from(input.replace(/\s+/g, ' '))
    const title = letters.slice(0, 14).join('') + (letters.length > 14 ? '…' : '')
    return this.createConversation(title, undefined, '', 'third', '', 'god', 0, '', [], '', true, false, input)
  }

  async createConversation(title: string, storyId?: string, setup: string = '', perspective: 'first' | 'second' | 'third' = 'third', opening: string = '', personaType: ConversationPersonaType = 'god', personaCharacterId: number = 0, personaName: string = '', characterIds: number[] = [], novelSourceId: string = '', directChat: boolean = false, addToLibrary: boolean = false, firstInput: string = ''): Promise<Conversation> {
    if (firstInput && (!directChat || !firstInput.trim())) { throw new Error('首条直聊消息无效') }
    if (directChat && (addToLibrary || storyId !== undefined || setup || opening || personaType !== 'god' || personaName || personaCharacterId || characterIds.length || novelSourceId)) {
      throw new Error('直聊不能绑定故事、角色或开场白')
    }
    if (characterIds.length > 24 || characterIds.some((id: number) => !Number.isSafeInteger(id) || id <= 0)) { throw new Error('请选择有效人物') }
    const database = await this.getDatabase()
    const now = Date.now()
    const id = `${now}-${Math.floor(Math.random() * 1000000)}`
    const resolvedStoryId = storyId ?? `story-${id}`
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
    await this.ensureStory(tx, resolvedStoryId, title, now, addToLibrary)
    const normalizedOpening = opening.trim()
    const initialCount = normalizedOpening || firstInput ? 1 : 0
    const values: relationalStore.ValuesBucket = {
      id: id,
      story_id: resolvedStoryId,
      title: title,
      created_at: now,
      updated_at: now,
      message_count: initialCount,
      deleted_at: 0,
      setup: setup,
      perspective: perspective,
      opening: normalizedOpening,
      persona_type: personaType,
      persona_character_id: personaCharacterId,
      persona_name: personaName.trim(),
      direct_chat: directChat ? 1 : 0
    }
    await tx.insert('conversations', values)
    if (novelSourceId) { await bindWholeBookIn(tx, id, resolvedStoryId, novelSourceId) }
    if (characterIds.length > 24) { throw new Error('最多可关联 24 位人物') }
    for (const characterId of characterIds) {
      const character = await tx.querySql('SELECT id FROM global_characters WHERE id=?', [characterId])
      try { if (!character.goToFirstRow()) { throw new Error('关联人物已删除，请重新选择') } } finally { character.close() }
      await tx.execute('INSERT OR IGNORE INTO conversation_character_links(conversation_id,character_id,added_at) VALUES(?,?,?)', [id, characterId, now])
    }
    if (firstInput) {
      await tx.insert('messages', this.messageValues(id, new ChatMessage(firstInput, 'user', now)))
    } else if (normalizedOpening.length > 0) {
      await tx.insert('messages', {
        conversation_id: id,
        content: normalizedOpening,
        role: 'assistant',
        timestamp: now,
        is_error: 0,
        reasoning: ''
      })
    }
    await tx.commit()
    return new Conversation(id, resolvedStoryId, title, now, now, initialCount, 0, setup, perspective, normalizedOpening, personaType, personaCharacterId, personaName.trim(), directChat)
    } catch (error) { await this.rollbackMutation(tx, error); throw new Error('会话创建失败') }
  }

  async createStory(title: string): Promise<string> {
    const database = await this.getDatabase()
    const now = Date.now()
    const storyId = `story-${now}-${Math.floor(Math.random() * 1000000)}`
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await this.ensureStory(tx, storyId, title, now, true)
      await tx.commit()
    } catch (error) { await this.rollbackMutation(tx, error) }
    return storyId
  }

  async listWorldCards(offset: number = 0, search: string = ''): Promise<WorldCard[]> {
    const db = await this.getDatabase()
    const rs = await db.querySql('SELECT data_json FROM world_cards WHERE instr(lower(name),lower(?)) > 0 ORDER BY updated_at DESC, id DESC LIMIT 30 OFFSET ?', [search.trim(), offset])
    const cards: WorldCard[] = []
    try { if (rs.goToFirstRow()) { do { cards.push(validateWorldCard(JSON.parse(rs.getString(0)) as WorldCard)) } while (rs.goToNextRow()) } }
    finally { rs.close() }
    return cards
  }

  async saveWorldCard(value: WorldCard): Promise<WorldCard> {
    const card = validateWorldCard(value); card.updatedAt = Date.now()
    const db = await this.getDatabase()
    if (card.novelSourceId) {
      const owner = await db.querySql('SELECT id FROM stories WHERE id=? AND deleted_at=0', [card.novelStoryId])
      try { if (!owner.goToFirstRow()) { throw new Error('小说已删除，请重新选择世界书') } } finally { owner.close() }
      const sources = await new NovelProgressStore(db).listSources(card.novelStoryId)
      if (!sources.some((source) => source.id === card.novelSourceId)) { throw new Error('小说尚未导入完成或已删除，请重新选择世界书') }
    }
    if (card.id) {
      const predicates = new relationalStore.RdbPredicates('world_cards'); predicates.equalTo('id', card.id)
      const changed = await db.update({ name: card.name, data_json: JSON.stringify(card), updated_at: card.updatedAt }, predicates)
      if (!changed) { throw new Error('世界卡已删除，请重新新建') }
    } else {
      card.id = `world-${Date.now()}-${Math.random().toString(36).slice(2)}`
      await db.insert('world_cards', { id: card.id, name: card.name, data_json: JSON.stringify(card), updated_at: card.updatedAt })
    }
    return card
  }

  async deleteWorldCard(id: string): Promise<void> {
    const db = await this.getDatabase()
    await deleteAtomically(`${this.context.filesDir}/${this.storeName}`, db, async (tx) => {
      await tx.execute('DELETE FROM world_cards WHERE id=?', [id])
    })
  }

  async createWorldConversation(value: WorldCard): Promise<Conversation> {
    const card = validateWorldCard(value)
    return await this.createConversation(`${card.name} · 新会话`, card.novelStoryId || undefined, worldCardSetup(card), 'third',
      card.opening, 'god', 0, '', card.characterIds, card.novelSourceId)
  }

  async updateStoryCover(storyId: string, coverUri: string): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('stories')
    predicates.equalTo('id', storyId)
    predicates.equalTo('deleted_at', 0)
    const changed = await database.update({ cover_uri: coverUri, updated_at: Date.now() }, predicates)
    if (changed !== 1) { throw new Error('故事已删除或不存在，未修改封面') }
  }

  async moveConversationToStory(conversationId: string, storyId: string, storyTitle: string = '故事'): Promise<void> {
    const database = await this.getDatabase()
    const now = Date.now()
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const current = await tx.querySql('SELECT story_id FROM conversations WHERE id = ? AND deleted_at = 0', [conversationId])
      let oldStoryId = ''
      try {
        if (!current.goToFirstRow()) { throw new Error('会话不存在或已删除') }
        oldStoryId = current.getString(0)
      } finally { current.close() }
      await this.ensureStory(tx, storyId, storyTitle, now, true)
      await tx.execute('UPDATE conversations SET story_id = ?, updated_at = ? WHERE id = ?', [storyId, now, conversationId])
      if (oldStoryId !== storyId) {
        await tx.execute('DELETE FROM conversation_source_progress WHERE conversation_id = ?', [conversationId])
        await tx.execute('DELETE FROM ordinary_context_runs WHERE conversation_id = ?', [conversationId])
        await tx.execute('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE conversation_id = ?)', [conversationId])
        await tx.execute('DELETE FROM rag_passages WHERE conversation_id = ?', [conversationId])
      }
      await tx.commit()
    } catch (error) { await this.rollbackMutation(tx, error) }
  }

  async softDeleteStory(storyId: string): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('stories')
    predicates.equalTo('id', storyId)
    await database.update({ deleted_at: Date.now() }, predicates)
  }

  async archiveStory(storyId: string, archived: boolean = true): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('stories')
    predicates.equalTo('id', storyId)
    await database.update({ archived_at: archived ? Date.now() : 0 }, predicates)
  }

  async promoteConversationToStory(conversationId: string, title: string = '故事'): Promise<void> {
    const conversation = await this.getConversation(conversationId)
    if (conversation === undefined) {
      throw new Error('会话不存在，无法加入故事库')
    }
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('stories')
    predicates.equalTo('id', conversation.storyId)
    await database.update({ title: title, is_library: 1, archived_at: 0, updated_at: Date.now() }, predicates)
  }

  async deleteConversationData(conversationId: string): Promise<void> {
    const database = await this.getDatabase()
    await deleteAtomically(`${this.context.filesDir}/${this.storeName}`, database, async (tx) => {
      await this.deleteConversationRows(tx, conversationId)
    })
  }

  async deleteStoryData(storyId: string): Promise<void> {
    const files = new Set<string>()
    const database = await this.getDatabase()
    await deleteAtomically(`${this.context.filesDir}/${this.storeName}`, database, async (tx) => {
    const tasks = await tx.querySql(`SELECT status,source_uri FROM novel_import_tasks WHERE story_id=?`, [storyId])
    try {
      if (tasks.goToFirstRow()) {
        do {
          if (['queued','processing','paused'].includes(tasks.getString(0))) { throw new Error('请先结束该故事的导入任务') }
          const uri = tasks.getString(1)
          const dir = this.context.filesDir + '/novel-imports/'
          if (uri.startsWith(dir) && /^\d+-[^/\\]+$/.test(uri.substring(dir.length))) { files.add(uri) }
        } while (tasks.goToNextRow())
      }
    } finally { tasks.close() }
    await tx.execute('DELETE FROM novel_import_tasks WHERE story_id=?', [storyId])
    const conversationResult = await tx.querySql('SELECT id FROM conversations WHERE story_id = ?', [storyId])
    const conversationIds: string[] = []
    try {
      if (conversationResult.goToFirstRow()) {
        do {
          conversationIds.push(conversationResult.getString(0))
        } while (conversationResult.goToNextRow())
      }
    } finally {
      conversationResult.close()
    }
    for (let index = 0; index < conversationIds.length; index++) {
      await this.deleteConversationRows(tx, conversationIds[index])
    }
    // Remove canon before objects/chunks so their triggers do not invalidate facts destined for deletion.
    await tx.execute('DELETE FROM narrative_fact_dependencies WHERE fact_id IN (SELECT id FROM narrative_facts WHERE story_id = ?)', [storyId])
    await tx.execute('DELETE FROM narrative_facts WHERE story_id = ?', [storyId])
    await tx.execute('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE story_id = ?)', [storyId])
    for (const table of ['conversation_source_progress', 'ordinary_context_runs', 'pending_worldbook_replies', 'rag_passages', 'rag_import_versions', 'timeline', 'character_states', 'context_cache',
      'story_character_links', 'object_relations', 'import_object_candidates', 'import_evidence_blocks',
      'object_mentions', 'object_states', 'story_chunks', 'story_objects', 'characters', 'locations', 'events']) {
      await tx.execute(`DELETE FROM ${table} WHERE story_id = ?`, [storyId])
    }
    await tx.execute('DELETE FROM stories WHERE id = ?', [storyId])
    })
    for (const uri of Array.from(files)) {
      try {
        const other = await database.querySql('SELECT 1 FROM novel_import_tasks WHERE source_uri=? LIMIT 1', [uri])
        try { if (other.goToFirstRow()) { continue } } finally { other.close() }
        await fileIo.unlink(uri)
      } catch (_) { console.warn('故事已删除，私有副本未清理或已不存在') }
    }
  }

  private async deleteConversationRows(tx: relationalStore.Transaction, id: string): Promise<void> {
    await tx.execute('DELETE FROM rag_terms WHERE passage_id IN (SELECT id FROM rag_passages WHERE conversation_id = ?)', [id])
    for (const table of ['conversation_source_progress', 'ordinary_context_runs', 'pending_worldbook_replies', 'rag_passages', 'conversation_ai_agents', 'conversation_ai_controls']) {
      await tx.execute(`DELETE FROM ${table} WHERE conversation_id = ?`, [id])
    }
    await tx.execute('DELETE FROM conversations WHERE id = ?', [id])
    // Conversation triggers clear derived state first. All writes still commit or roll back together.
    await tx.execute('DELETE FROM messages WHERE conversation_id = ?', [id])
  }

  async getMessages(conversationId: string): Promise<ChatMessage[]> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('messages')
    predicates.equalTo('conversation_id', conversationId)
    predicates.orderByAsc('id')
    const resultSet = await database.query(predicates, ['id', 'content', 'role', 'timestamp', 'is_error', 'reasoning', 'agent_slot', 'agent_name', 'agent_avatar', 'agent_color', 'agent_model', 'collaboration_id', 'collaboration_round'])
    const result: ChatMessage[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          const role = resultSet.getString(2) === 'user' ? 'user' : 'assistant'
          const message = new ChatMessage(
            resultSet.getString(1),
            role,
            resultSet.getLong(3),
            resultSet.getLong(0),
            resultSet.getLong(4) === 1,
            resultSet.getString(5)
          )
          message.agentSlot = resultSet.getLong(6)
          message.agentName = resultSet.getString(7)
          message.agentAvatar = resultSet.getString(8)
          message.agentColor = resultSet.getString(9)
          message.agentModel = resultSet.getString(10)
          message.collaborationId = resultSet.getString(11)
          message.collaborationRound = resultSet.getLong(12)
          result.push(message)
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    const pending = await database.querySql(`SELECT id,content,reasoning,agent_slot,agent_name,agent_avatar,agent_color,agent_model,reason,created_at
      FROM pending_worldbook_replies WHERE conversation_id=? ORDER BY id`, [conversationId])
    try {
      if (pending.goToFirstRow()) {
        do {
          const message = new ChatMessage(pending.getString(1), 'assistant', pending.getLong(9), -pending.getLong(0), false, pending.getString(2))
          message.agentSlot = pending.getLong(3); message.agentName = pending.getString(4); message.agentAvatar = pending.getString(5)
          message.agentColor = pending.getString(6); message.agentModel = pending.getString(7)
          message.legacyGenerated = true; message.pendingId = pending.getLong(0)
          result.push(message)
        } while (pending.goToNextRow())
      }
    } finally { pending.close() }
    return result
  }

  async appendMessage(conversationId: string, message: ChatMessage, indexRag: boolean = true): Promise<void> {
    const database = await this.getDatabase()
    const current = await this.findConversation(database, conversationId)
    if (current === undefined) { throw new Error('会话不存在，消息未保存') }
    message.id = await database.insert('messages', this.messageValues(conversationId, message))
    // 权威 messages 触发器同步维护计数与分支版本，避免并发读改写丢失计数。
    if (indexRag) {
      try { await this.rag.indexMessage(current.storyId, conversationId, message) }
      catch (_) { console.error('消息已保存，检索索引将在下一次读取时重建') }
    }
    await this.checkpointAssistantMessage(conversationId, message)
  }

  private messageValues(conversationId: string, message: ChatMessage): relationalStore.ValuesBucket {
    const values: relationalStore.ValuesBucket = {
      conversation_id: conversationId,
      content: message.content,
      role: message.role,
      timestamp: message.timestamp,
      is_error: message.isError ? 1 : 0,
      reasoning: message.reasoning,
      agent_slot: message.agentSlot,
      agent_name: message.agentName,
      agent_avatar: message.agentAvatar,
      agent_color: message.agentColor,
      agent_model: message.agentModel,
      collaboration_id: message.collaborationId,
      collaboration_round: message.collaborationRound
    }
    return values
  }

  /** 生成期间场景/授权/消息发生变化时，在同一事务内拒绝陈旧回复。 */
  async appendMessageIfCurrent(token: NarrativeBranchToken, message: ChatMessage, ordinaryRunId: number = 0, replyDrafts?: ReplyDraft[], plot?: PlotCheckpoint): Promise<void> {
    // Draft archiving is auxiliary. A malformed, duplicated, or otherwise
    // unusable draft must never block the visible reply or consume the turn.
    let drafts: ReplyDraft[] | undefined = undefined
    if (replyDrafts !== undefined && replyDrafts.length > 0) {
      try {
        const copied = copyReplyDrafts(replyDrafts)
        drafts = copied
      } catch (_) { drafts = undefined }
    }
    const db = await this.getDatabase()
    const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await new NarrativeMemoryStore(db).checkToken(tx, token)
      if (ordinaryRunId > 0) { await this.checkOrdinaryHistory(tx, token.conversationId, ordinaryRunId, message.content) }
      const id = await tx.insert('messages', this.messageValues(token.conversationId, message))
      if (ordinaryRunId > 0) { await this.attachOrdinaryRun(tx, token, ordinaryRunId, id) }
      if (plot !== undefined) {
        try { await savePlotCheckpoint(tx, token.conversationId, id, plot) }
        catch (_) { /* 剧情节奏可稍后继续，已收到的正文仍应保存。 */ }
      }
      if (drafts !== undefined) {
        try { await writeReplyDrafts(tx, token.conversationId, id, message.content, drafts, drafts.map((draft)=>draft.content)) }
        catch (_) { /* 归档失败不影响正文保存 */ }
      }
      await tx.commit(); message.id = id
    } catch (error) {
      await this.rollbackMutation(tx, error)
    }
    await this.checkpointAssistantMessage(token.conversationId, message)
  }

  async approvePendingWorldbookReply(pendingId: number): Promise<void> {
    await this.commitPendingWorldbookReply(pendingId,false)
  }

  /** Re-evaluate a saved candidate using current rules without a model request. */
  async recheckPendingWorldbookReply(pendingId:number):Promise<void>{
    await this.commitPendingWorldbookReply(pendingId,true)
  }

  private async commitPendingWorldbookReply(pendingId:number,recheck:boolean):Promise<void>{
    if (!Number.isSafeInteger(pendingId) || pendingId <= 0) { throw new Error('\u5f85\u786e\u8ba4\u56de\u590d ID \u65e0\u6548') }
    const database = await this.getDatabase()
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    let conversationId = ''
    let message: ChatMessage | undefined
    try {
      const row = await tx.querySql(`SELECT conversation_id,run_id,story_id,branch_id,branch_version,head_message_id,evidence_version,content,reasoning,agent_slot,agent_name,agent_avatar,agent_color,agent_model,created_at
        FROM pending_worldbook_replies WHERE id=?`, [pendingId])
      try {
        if (!row.goToFirstRow()) { throw new Error('\u5f85\u786e\u8ba4\u56de\u590d\u5df2\u4e0d\u5b58\u5728') }
        conversationId = row.getString(0)
        const token = new NarrativeBranchToken()
        token.conversationId = conversationId; token.storyId = row.getString(2); token.branchId = row.getString(3)
        token.version = row.getLong(4); token.headMessageId = row.getLong(5); token.evidenceVersion = row.getLong(6)
        await new NarrativeMemoryStore(database).checkToken(tx, token)
        message = new ChatMessage(row.getString(7), 'assistant', row.getLong(14), undefined, false, row.getString(8))
        message.agentSlot = row.getLong(9); message.agentName = row.getString(10); message.agentAvatar = row.getString(11)
        message.agentColor = row.getString(12); message.agentModel = row.getString(13)
        if(recheck){await this.checkOrdinaryHistory(tx,conversationId,row.getLong(1),message.content)}
        const id = await tx.insert('messages', this.messageValues(conversationId, message))
        await this.attachOrdinaryRun(tx, token, row.getLong(1), id)
        await tx.execute('DELETE FROM pending_worldbook_replies WHERE id=?', [pendingId])
        await tx.commit(); message.id = id
      } finally { row.close() }
    } catch (error) { await this.rollbackMutation(tx, error) }
    if (message !== undefined) {
      await this.checkpointAssistantMessage(conversationId, message)
      await this.refreshRag(conversationId)
    }
  }

  async discardPendingWorldbookReply(pendingId: number, expectedConversationId?: string): Promise<void> {
    if (!Number.isSafeInteger(pendingId) || pendingId <= 0) { throw new Error('\u5f85\u786e\u8ba4\u56de\u590d ID \u65e0\u6548') }
    const database = await this.getDatabase()
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const row = await tx.querySql('SELECT conversation_id,run_id FROM pending_worldbook_replies WHERE id=?', [pendingId])
      try {
        if (!row.goToFirstRow()) { throw new Error('\u5f85\u786e\u8ba4\u56de\u590d\u5df2\u4e0d\u5b58\u5728') }
        const conversationId = row.getString(0); const runId = row.getLong(1)
        if (expectedConversationId !== undefined && expectedConversationId !== conversationId) { throw new Error('这条历史回复不属于当前会话') }
        await tx.execute('DELETE FROM pending_worldbook_replies WHERE id=?', [pendingId])
        await tx.execute('DELETE FROM ordinary_context_runs WHERE id=? AND conversation_id=? AND reply_message_id=0', [runId, conversationId])
      } finally { row.close() }
      await tx.commit()
    } catch (error) { await this.rollbackMutation(tx, error) }
  }

  private async checkOrdinaryHistory(tx: relationalStore.Transaction, conversationId: string, runId: number, content?: string): Promise<OrdinaryHistorySnapshot> {
    const history = await readOrdinaryHistorySnapshot(tx, conversationId)
    const row = await tx.querySql(`SELECT r.history_json,r.turn_plan_json,r.director_cast,c.setup,c.persona_name,m.content
      FROM ordinary_context_runs r JOIN conversations c ON c.id=r.conversation_id
      JOIN messages m ON m.id=r.input_message_id AND m.conversation_id=r.conversation_id
      WHERE r.id=? AND r.conversation_id=? AND r.reply_message_id=0
      AND (r.turn_plan_json='' OR r.director_epoch=c.director_epoch)`, [runId, conversationId])
    try {
      if (!row.goToFirstRow() || row.getString(0) !== JSON.stringify(history)) { throw new Error('正式近期正文或版本资格与实际请求快照不一致，请重新生成') }
    } finally { row.close() }
    return history
  }

  private async attachOrdinaryRun(tx: relationalStore.Transaction, token: NarrativeBranchToken, runId: number, messageId: number): Promise<void> {
    const rs = await tx.querySql(`SELECT id FROM ordinary_context_runs WHERE id = ? AND conversation_id = ? AND story_id = ?
      AND branch_version = ? AND head_message_id = ? AND evidence_version = ? AND input_message_id > 0 AND input_revision > 0 AND reply_message_id = 0`,
      [runId, token.conversationId, token.storyId, token.version, token.headMessageId, token.evidenceVersion ?? -1])
    try { if (!rs.goToFirstRow()) { throw new Error('原文递送轨迹与当前请求不一致') } } finally { rs.close() }
    await tx.execute('UPDATE ordinary_context_runs SET reply_message_id = ? WHERE id = ?', [messageId, runId])
  }

  /** 普通正文及候选轨迹一起提交，不进入故事事实表；旧run/旧输入/伪造状态均拒绝。 */
  async appendOrdinaryMessageWithReview(token: NarrativeBranchToken, message: ChatMessage, review: OrdinaryProseReview,
    replyDrafts?: ReplyDraft[]): Promise<void> {
    const drafts = replyDrafts === undefined ? undefined : copyReplyDrafts(replyDrafts)
    const db = await this.getDatabase()
    const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      await new NarrativeMemoryStore(db).checkToken(tx, token)
      if (review.version !== 'ordinary-prose-v25' || message.role !== 'assistant' || message.isError || review.conversationId !== token.conversationId || review.branchVersion !== token.version) {
        throw new Error('普通正文记录与生成任务不一致')
      }
      const rs = await tx.querySql(`SELECT r.input_message_id, r.input_revision, m.content, c.persona_type, c.persona_name, c.perspective, c.opening, c.setup, r.context
        FROM ordinary_context_runs r JOIN conversations c ON c.id = r.conversation_id
        JOIN messages m ON m.id = r.input_message_id AND m.conversation_id = r.conversation_id
        JOIN narrative_message_versions v ON v.message_id = m.id AND v.conversation_id = m.conversation_id AND v.revision = r.input_revision AND v.is_current = 1
        WHERE r.id = ? AND r.conversation_id = ? AND r.story_id = ? AND r.branch_version = ? AND r.head_message_id = ?
        AND r.evidence_version = ? AND r.reply_message_id = 0 AND m.role = 'user' AND m.is_error = 0 AND c.deleted_at = 0`,
        [review.runId, token.conversationId, token.storyId, token.version, token.headMessageId, token.evidenceVersion ?? -1])
      try {
        if (!rs.goToFirstRow() || review.inputMessageId !== rs.getLong(0) || review.inputRevision !== rs.getLong(1) || review.input !== rs.getString(2) ||
          review.personaType !== rs.getString(3) || review.personaName !== rs.getString(4) || review.perspective !== rs.getString(5) ||
          review.baseline === undefined || review.baseline.opening !== rs.getString(6) || review.baseline.setup !== rs.getString(7) || review.baseline.context !== rs.getString(8)) {
          throw new Error('普通正文核验的输入版本、归属或身份已变化')
        }
      } finally { rs.close() }
      const history = await this.checkOrdinaryHistory(tx, token.conversationId, review.runId)
      if (JSON.stringify(review.requestHistory) !== JSON.stringify(history) ||
        JSON.stringify(review.baseline?.history) !== JSON.stringify(OrdinaryProseTools.history(history.messages))) {
        throw new Error('正文核验历史来源与实际请求快照不一致')
      }
      OrdinaryProseTools.validate(review, message.content)
      const generatedText = message.content
      const reviewedBodies = review.attempts.slice(0, 2).map((a) => a.content)
      const id = await tx.insert('messages', this.messageValues(token.conversationId, message))
      await this.attachOrdinaryRun(tx, token, review.runId, id)
      await tx.execute('UPDATE ordinary_context_runs SET output_review_json = ? WHERE id = ?', [JSON.stringify(review), review.runId])
      if (drafts !== undefined) {
        // Third attempt, when present, is local patch verification, not another model generation.
        await writeReplyDrafts(tx, token.conversationId, id, generatedText, drafts, reviewedBodies)
      }
      await tx.commit(); message.id = id
    } catch (error) { await this.rollbackMutation(tx, error) }
  }

  /** 只读取仍对应当前输入和正文的轨迹；编辑后的正文不能沿用旧核验。 */
  async getOrdinaryProseReview(conversationId: string, messageId: number): Promise<OrdinaryProseReview | undefined> {
    const db = await this.getDatabase()
    const rs = await db.querySql(`SELECT r.output_review_json, m.content FROM ordinary_context_runs r
      JOIN messages m ON m.id = r.reply_message_id AND m.conversation_id = r.conversation_id
      JOIN narrative_message_versions rendered ON rendered.message_id=m.id AND rendered.conversation_id=m.conversation_id
        AND rendered.revision=1 AND rendered.is_current=1
      JOIN narrative_message_versions v ON v.message_id = r.input_message_id AND v.conversation_id = r.conversation_id
        AND v.revision = r.input_revision AND v.is_current = 1
      WHERE r.conversation_id = ? AND r.reply_message_id = ? AND r.output_review_json != ''`, [conversationId, messageId])
    try {
      if (!rs.goToFirstRow()) { return undefined }
      const review = JSON.parse(rs.getString(0)) as OrdinaryProseReview
      if (review.attempts[review.attempts.length - 1]?.content !== rs.getString(1)) { return undefined }
      OrdinaryProseTools.validate(review, rs.getString(1)); return review
    } finally { rs.close() }
  }

  /** 生成回复、版本快照与核验记录在同一事务提交；任一项失败都不留下半条结果。 */
  async appendNarrativeMessageWithReview(token: NarrativeBranchToken, message: ChatMessage, review: NarrativeOutputReview,
    replyDrafts?: ReplyDraft[]): Promise<void> {
    const drafts = replyDrafts === undefined ? undefined : copyReplyDrafts(replyDrafts)
    const db = await this.getDatabase()
    const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    let savedId = 0
    try {
      if (review.conversationId !== token.conversationId) { throw new Error('核验记录不属于当前会话') }
      if (review.messageId !== 0 || message.role !== 'assistant' || message.isError || review.branchVersion !== token.version) {
        throw new Error('核验记录与生成任务不一致')
      }
      const memory = new NarrativeMemoryStore(db)
      await memory.checkToken(tx, token)
      const generatedText = message.content
      const reviewedBodies = review.attempts.map((a) => a.content)
      const id = await tx.insert('messages', this.messageValues(token.conversationId, message))
      const revision = 1
      await memory.saveOutputReviewInTransaction(tx, review, id, revision)
      if (drafts !== undefined) { await writeReplyDrafts(tx, token.conversationId, id, generatedText, drafts, reviewedBodies) }
      await tx.commit()
      savedId = id
    } catch (error) { await this.rollbackMutation(tx, error) }
    message.id = savedId; review.messageId = savedId; review.messageRevision = 1
    await this.checkpointAssistantMessage(token.conversationId, message)
    try { const conversation = await this.getConversation(token.conversationId); if (conversation !== undefined) { await this.rag.indexMessage(conversation.storyId, token.conversationId, message) } } catch (_) { console.error('叙事回复已保存，RAG 索引将在下次读取时重建') }
  }

  async listConversationAiAgents(conversationId: string): Promise<ConversationAiAgent[]> {
    const database = await this.getDatabase()
    const resultSet = await database.querySql(
      'SELECT id, conversation_id, slot_index, model, role_name, avatar_uri, bubble_color, enabled FROM conversation_ai_agents WHERE conversation_id = ? ORDER BY slot_index ASC',
      [conversationId]
    )
    const result: ConversationAiAgent[] = []
    try {
      if (resultSet.goToFirstRow()) {
        do {
          result.push(new ConversationAiAgent(
            resultSet.getLong(0),
            resultSet.getString(1),
            resultSet.getLong(2),
            resultSet.getString(3),
            resultSet.getString(4),
            resultSet.getString(5),
            this.normalizeAiColor(resultSet.getString(6)),
            resultSet.getLong(7) === 1
          ))
        } while (resultSet.goToNextRow())
      }
    } finally {
      resultSet.close()
    }
    return result
  }

  async replaceConversationAiAgents(conversationId: string, agents: ConversationAiAgent[], control?: ConversationAiControl): Promise<void> {
    if (agents.length < 1 || agents.length > 3) {
      throw new Error('一个会话必须配置 1 到 3 个 AI')
    }
    if (!agents.some((agent: ConversationAiAgent): boolean => agent.enabled)) { throw new Error('至少启用一个 AI') }
    if (control !== undefined && control.conversationId !== conversationId) { throw new Error('协作设置不属于当前会话') }
    const database = await this.getDatabase()
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
    await new NarrativeMemoryStore(database).readToken(tx, conversationId)
    await tx.execute('DELETE FROM conversation_ai_agents WHERE conversation_id = ?', [conversationId])
    for (let index = 0; index < agents.length; index++) {
      const agent = agents[index]
      const slotIndex = index
      await tx.insert('conversation_ai_agents', {
        conversation_id: conversationId,
        slot_index: slotIndex,
        model: agent.model.trim(),
        role_name: agent.roleName.trim(),
        avatar_uri: agent.avatarUri.trim(),
        bubble_color: this.normalizeAiColor(agent.bubbleColor),
        enabled: agent.enabled ? 1 : 0
      })
    }
    // 配置变化使旧run失效；模型与边界在同一事务保存，不留下半套配置。
    if (control !== undefined) {
      const reset = new ConversationAiControl(conversationId, control.maxRounds, control.maxRepliesPerRound, control.manualContinue)
      await tx.execute(this.controlInsertSql(), this.controlArguments(reset))
    } else {
      await tx.execute("UPDATE conversation_ai_controls SET run_id='',current_round=0,next_reply=0,input_message_id=0,input_timestamp=0,stopped=0 WHERE conversation_id=?", [conversationId])
    }
    await tx.commit()
    } catch (error) { await this.rollbackMutation(tx, error) }
  }

  async getConversationAiControl(conversationId: string): Promise<ConversationAiControl> {
    const database = await this.getDatabase()
    const resultSet = await database.querySql(
      'SELECT max_rounds, max_replies_per_round, manual_continue, current_round, stopped, run_id, next_reply, input_message_id, input_timestamp FROM conversation_ai_controls WHERE conversation_id = ?',
      [conversationId]
    )
    try {
      if (resultSet.goToFirstRow()) {
        const control = new ConversationAiControl(
          conversationId,
          this.normalizeAiMaxRounds(resultSet.getLong(0)),
          this.normalizeAiRepliesPerRound(resultSet.getLong(1)),
          resultSet.getLong(2) === 1,
          this.normalizeAiCurrentRound(resultSet.getLong(3), resultSet.getLong(0)),
          resultSet.getLong(4) === 1
        )
        control.runId = resultSet.getString(5)
        control.nextReply = Math.max(0, Math.min(2, resultSet.getLong(6)))
        control.inputMessageId = resultSet.getLong(7)
        control.inputTimestamp = resultSet.getLong(8)
        return control
      }
    } finally {
      resultSet.close()
    }
    return new ConversationAiControl(conversationId)
  }

  async saveConversationAiControl(control: ConversationAiControl): Promise<void> {
    const database = await this.getDatabase()
    await database.executeSql(
      this.controlInsertSql(),
      this.controlArguments(control)
    )
  }

  private controlInsertSql(): string {
    return 'INSERT OR REPLACE INTO conversation_ai_controls (conversation_id, max_rounds, max_replies_per_round, manual_continue, current_round, stopped, run_id, next_reply, input_message_id, input_timestamp) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'
  }

  /** 仅结束仍是本run的任务；不得把外部新配置或新任务覆盖回旧检查点。 */
  async finishCollaboration(control: ConversationAiControl): Promise<void> {
    await (await this.getDatabase()).executeSql('UPDATE conversation_ai_controls SET stopped=? WHERE conversation_id=? AND run_id=? AND input_message_id=? AND input_timestamp=?',
      [control.stopped ? 1 : 0, control.conversationId, control.runId, control.inputMessageId, control.inputTimestamp])
  }

  private controlArguments(control: ConversationAiControl): Array<relationalStore.ValueType> {
    return [control.conversationId, this.normalizeAiMaxRounds(control.maxRounds),
      this.normalizeAiRepliesPerRound(control.maxRepliesPerRound), control.manualContinue ? 1 : 0,
      this.normalizeAiCurrentRound(control.currentRound, control.maxRounds), control.stopped ? 1 : 0,
      control.runId, Math.max(0, Math.min(2, Math.floor(control.nextReply))), control.inputMessageId, control.inputTimestamp]
  }

  /** 消息和下一发言检查点一起提交，网络失败重试不会重复已经保存的发言。 */
  async appendCollaborationMessage(conversationId: string, message: ChatMessage, control: ConversationAiControl, expectedToken?: NarrativeBranchToken, ordinaryRunId: number = 0,replyDrafts?:ReplyDraft[], plot?: PlotCheckpoint): Promise<void> {
    const database = await this.getDatabase()
    if (control.conversationId !== conversationId) { throw new Error('协作检查点不属于当前会话') }
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      if (control.inputMessageId > 0) {
        const bound = await tx.querySql(`SELECT c.run_id,m.id,m.timestamp FROM conversation_ai_controls c
          JOIN messages m ON m.conversation_id=c.conversation_id AND m.id=c.input_message_id
          WHERE c.conversation_id=? AND m.role='user' AND m.is_error=0 AND m.id=(SELECT MAX(id) FROM messages WHERE conversation_id=? AND role='user' AND is_error=0)`, [conversationId, conversationId])
        try {
          if (!bound.goToFirstRow() || bound.getString(0) !== control.runId || bound.getLong(1) !== control.inputMessageId || bound.getLong(2) !== control.inputTimestamp) {
            throw new Error('协作发言已改变，请发送新消息开始协作')
          }
        } finally { bound.close() }
      }
      if (expectedToken !== undefined) {
        if (expectedToken.conversationId !== conversationId) { throw new Error('生成分支不属于当前会话') }
        await new NarrativeMemoryStore(database).checkToken(tx, expectedToken)
      }
      if (ordinaryRunId > 0) { await this.checkOrdinaryHistory(tx, conversationId, ordinaryRunId, message.content) }
      const id = await tx.insert('messages', this.messageValues(conversationId, message))
      if (ordinaryRunId > 0) {
        if (expectedToken === undefined) { throw new Error('原文递送缺少请求版本') }
        await this.attachOrdinaryRun(tx, expectedToken, ordinaryRunId, id)
      }
      await tx.execute(this.controlInsertSql(), this.controlArguments(control))
      if (plot !== undefined) {
        try { await savePlotCheckpoint(tx, conversationId, id, plot) }
        catch (_) { /* 剧情节奏可稍后继续，已收到的正文仍应保存。 */ }
      }
      if(replyDrafts?.length){try{await writeReplyDrafts(tx,conversationId,id,message.content,replyDrafts,replyDrafts.map((draft)=>draft.content))}catch(_){/* 正文保存优先，归档异常不丢回复。 */}}
      await tx.commit()
      message.id = id
    } catch (error) {
      await this.rollbackMutation(tx, error)
    }
    await this.checkpointAssistantMessage(conversationId, message)
    await this.refreshRag(conversationId)
  }

  async updateMessageContent(conversationId: string, messageId: number, content: string, expectedContent?: string): Promise<void> {
    await this.editMessage(conversationId, messageId, content, false, expectedContent)
  }

  /** 编辑分支点、撤回后文、版本变化及事实失效全部一起提交。 */
  async editMessageAndWithdraw(conversationId: string, messageId: number, content: string, expectedContent?: string, expectedHead?: number): Promise<void> {
    await this.editMessage(conversationId, messageId, content, true, expectedContent, expectedHead)
  }

  private async editMessage(conversationId: string, messageId: number, content: string, withdraw: boolean, expectedContent?: string, expectedHead?: number): Promise<void> {
    const database = await this.getDatabase()
    const value = content.trim()
    if (value.length === 0 || !Number.isSafeInteger(messageId) || messageId <= 0) { throw new Error('消息内容或 ID 无效') }
    const timestamp = Date.now()
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
    if (expectedHead !== undefined) {
      const head = await tx.querySql('SELECT MAX(id) FROM messages WHERE conversation_id=?', [conversationId])
      try {
        if (!head.goToFirstRow() || head.getLong(0) !== expectedHead) { throw new Error('会话已有其他改动，请重新打开会话') }
      } finally { head.close() }
    }
    if(expectedContent!==undefined){
      const current=await tx.querySql('SELECT content FROM messages WHERE id=? AND conversation_id=?',[messageId,conversationId])
      try{if(!current.goToFirstRow()||current.getString(0)!==expectedContent){throw new Error('正文已变化，请重新打开后再操作')}}finally{current.close()}
    }
    await tx.execute('UPDATE messages SET content = ?, timestamp = MAX(timestamp + 1, ?) WHERE id = ? AND conversation_id = ?', [value, timestamp, messageId, conversationId])

    // Verify the write immediately. RDB can otherwise leave a failed/mismatched
    // update looking like a successful save to the UI.
    const resultSet = await tx.querySql('SELECT content FROM messages WHERE id = ? AND conversation_id = ?', [messageId, conversationId])
    try {
      if (!resultSet.goToFirstRow()) {
        throw new Error('消息不存在，保存失败')
      }
      const savedContent = resultSet.getString(0)
      if (savedContent !== value) {
        throw new Error('消息内容未写入数据库')
      }
    } finally {
      resultSet.close()
    }
    if (withdraw) { await tx.execute('DELETE FROM messages WHERE conversation_id = ? AND id > ?', [conversationId, messageId]) }
    await tx.execute('UPDATE conversations SET updated_at = ? WHERE id = ?', [timestamp, conversationId])
    await tx.commit()
    } catch (error) { await this.rollbackMutation(tx, error) }
    await this.refreshRag(conversationId)
  }

  async deleteMessage(conversationId: string, messageId: number): Promise<void> {
    await this.withdrawMessages(conversationId, messageId, '=')
  }

  async deleteMessagesFrom(conversationId: string, messageId: number): Promise<void> {
    await this.withdrawMessages(conversationId, messageId, '>=')
  }

  async deleteMessagesAfter(conversationId: string, messageId: number): Promise<void> {
    await this.withdrawMessages(conversationId, messageId, '>')
  }

  private async withdrawMessages(conversationId: string, messageId: number, operator: '=' | '>=' | '>'): Promise<void> {
    const database = await this.getDatabase()
    if (!Number.isSafeInteger(messageId) || messageId <= 0) { throw new Error('消息 ID 无效') }
    const tx = await database.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const rs = await tx.querySql('SELECT id FROM messages WHERE conversation_id = ? AND id = ?', [conversationId, messageId])
      try { if (!rs.goToFirstRow()) { throw new Error('回退消息不存在或不属于此会话') } } finally { rs.close() }
      await tx.execute(`DELETE FROM messages WHERE conversation_id = ? AND id ${operator} ?`, [conversationId, messageId])
      await tx.execute('UPDATE conversations SET updated_at = ? WHERE id = ?', [Date.now(), conversationId])
      await tx.commit()
    } catch (error) { await this.rollbackMutation(tx, error) }
    await this.refreshRag(conversationId)
  }

  private async rollbackMutation(tx: relationalStore.Transaction, error: Object): Promise<void> {
    const message = error instanceof Error ? error.message : String(error)
    try { await tx.rollback() } catch (rollbackError) { throw new Error(`${message}；事务回滚失败：${String(rollbackError)}`) }
    throw new Error(message)
  }

  async renameConversation(conversationId: string, title: string): Promise<void> {
    const database = await this.getDatabase()
    const current = await this.findConversation(database, conversationId)
    const predicates = new relationalStore.RdbPredicates('conversations')
    predicates.equalTo('id', conversationId)
    const values: relationalStore.ValuesBucket = { title: title }
    await database.update(values, predicates)
    if (current !== undefined && !current.directChat && current.title === '新故事') {
      const storyPredicates = new relationalStore.RdbPredicates('stories')
      storyPredicates.equalTo('id', current.storyId)
      await database.update({ title: title, updated_at: Date.now() }, storyPredicates)
    }
  }

  async updatePerspective(conversationId: string, perspective: 'first' | 'second' | 'third'): Promise<void> {
    const database = await this.getDatabase()
    await database.executeSql('UPDATE conversations SET perspective = ?, updated_at = ? WHERE id = ?', [perspective, Date.now(), conversationId])
  }

  /** 软删除：书架隐藏会话，消息和故事数据仍保留，后续可做回收站恢复。 */
  async softDeleteConversation(conversationId: string): Promise<void> {
    const database = await this.getDatabase()
    const predicates = new relationalStore.RdbPredicates('conversations')
    predicates.equalTo('id', conversationId)
    const values: relationalStore.ValuesBucket = { deleted_at: Date.now() }
    await database.update(values, predicates)
  }

  private async ensureStory(tx: relationalStore.Transaction, storyId: string, title: string, timestamp: number, isLibrary: boolean = false): Promise<void> {
    if (storyId.trim().length === 0) { throw new Error('故事 ID 无效') }
    await tx.execute('INSERT OR IGNORE INTO stories(id, title, created_at, updated_at, deleted_at, is_library, archived_at, cover_uri) VALUES(?, ?, ?, ?, 0, ?, 0, ?)',
      [storyId, title, timestamp, timestamp, isLibrary ? 1 : 0, ''])
    const story = await tx.querySql('SELECT deleted_at FROM stories WHERE id = ?', [storyId])
    try { if (!story.goToFirstRow() || story.getLong(0) !== 0) { throw new Error('故事不存在或已删除') } } finally { story.close() }
    if (isLibrary) { await tx.execute('UPDATE stories SET is_library = 1, archived_at = 0 WHERE id = ?', [storyId]) }
  }

  private async findConversation(database: relationalStore.RdbStore, conversationId: string): Promise<Conversation | undefined> {
    const predicates = new relationalStore.RdbPredicates('conversations')
    predicates.equalTo('id', conversationId)
    const resultSet = await database.query(predicates, ['id', 'story_id', 'title', 'created_at', 'updated_at', 'message_count', 'deleted_at', 'setup', 'perspective', 'opening', 'persona_type', 'persona_character_id', 'persona_name', 'direct_chat'])
    try {
      if (!resultSet.goToFirstRow()) {
        return undefined
      }
      return new Conversation(
        resultSet.getString(0),
        resultSet.getString(1),
        resultSet.getString(2),
        resultSet.getLong(3),
        resultSet.getLong(4),
        resultSet.getLong(5),
        resultSet.getLong(6),
        resultSet.getString(7),
        this.normalizePerspective(resultSet.getString(8)),
        resultSet.getString(9),
        this.normalizePersonaType(resultSet.getString(10)),
        resultSet.getLong(11),
        resultSet.getString(12),
        resultSet.getLong(13) === 1
      )
    } finally {
      resultSet.close()
    }
  }

  private normalizePerspective(value: string): 'first' | 'second' | 'third' {
    if (value === 'first' || value === 'second') {
      return value
    }
    return 'third'
  }

  private normalizePersonaType(value: string): ConversationPersonaType {
    if (value === 'character' || value === 'custom') {
      return value
    }
    return 'god'
  }

  private normalizeAiColor(value: string): string {
    return AI_BUBBLE_COLORS.indexOf(value) >= 0 ? value : AI_BUBBLE_COLORS[0]
  }

  private normalizeAiMaxRounds(value: number): number {
    if (!Number.isFinite(value)) { return 6 }
    return Math.min(20, Math.max(1, Math.floor(value)))
  }

  private normalizeAiRepliesPerRound(value: number): number {
    if (!Number.isFinite(value)) { return 1 }
    return Math.min(3, Math.max(1, Math.floor(value)))
  }

  private normalizeAiCurrentRound(value: number, maxRounds: number): number {
    if (!Number.isFinite(value)) { return 0 }
    return Math.min(this.normalizeAiMaxRounds(maxRounds), Math.max(0, Math.floor(value)))
  }

  private async getDatabase(): Promise<relationalStore.RdbStore> {
    await this.init()
    if (this.database === undefined) {
      throw new Error('本地数据库初始化失败')
    }
    return this.database
  }

  async close(): Promise<void> {
    if (this.initializing !== undefined) {
      try { await this.initializing } catch (_) { /* 初始化调用者已收到错误。 */ }
    }
    await this.rag.close()
    const database = this.database
    this.database = undefined
    if (database !== undefined) { await database.close() }
  }

  /** Derived persistence only: a failed marker must never hide a committed reply. */
  private async checkpointAssistantMessage(conversationId: string, message: ChatMessage): Promise<void> {
    if (message.role !== 'assistant' || message.isError || message.id <= 0) { return }
    try { await (await this.getNarrativeMemory()).savePlayCheckpoint(conversationId, message.id) }
    catch (_) { console.error('游玩线检查点保存失败；已保存的消息和分支事实仍然保留') }
  }

  private async refreshRag(conversationId: string): Promise<void> {
    // Everything here is derived maintenance after a committed mutation. A read
    // failure must not report that the authoritative message write rolled back.
    try {
      const conversation = await this.getConversation(conversationId)
      if (conversation === undefined) { return }
      await this.rag.synchronizeMessages(conversation.storyId, conversationId)
    }
    catch (_) { console.error('消息索引需要在下一次检索前重建') }
  }
}
