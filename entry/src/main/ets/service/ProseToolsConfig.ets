import { relationalStore } from '@kit.ArkData'
import { ProseRule, ProseRuleSet, ProseRuleSession } from '../model/ProseRuleSession'
import { PROSE_EDITOR_VERSION, ProseProtectedSpan, proseTextHash } from '../model/ProseEditCore'

export interface ProseToolsConfig { revision: number; ruleSet: ProseRuleSet }
export interface ProseToolsBinding { configRevision: number; styleHash: string; protectionHash: string }
export interface ProseToolsContext { config: ProseToolsConfig; binding: ProseToolsBinding; spans: ProseProtectedSpan[] }

export async function ensureProseToolsSchema(db: relationalStore.RdbStore): Promise<void> {
  const tx = await db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
  try {
    await tx.execute(`CREATE TABLE IF NOT EXISTS prose_rule_versions (
      conversation_id TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>0),
      rules_json TEXT NOT NULL, rules_hash TEXT NOT NULL, created_at INTEGER NOT NULL,
      PRIMARY KEY(conversation_id,revision))`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS prose_rules_immutable BEFORE UPDATE ON prose_rule_versions
      BEGIN SELECT RAISE(ABORT,'prose rules immutable'); END`)
    await tx.execute(`CREATE TRIGGER IF NOT EXISTS prose_rules_remove AFTER DELETE ON conversations
      BEGIN DELETE FROM prose_rule_versions WHERE conversation_id=OLD.id; END`)
    await tx.commit()
  } catch (error) { await tx.rollback(); throw new Error(String(error)) }
}

export function defaultProseRules(): ProseRuleSet {
  return { version: 'tools-r0', rules: [{ id: 'tail-space', version: '1', kind: 'sentence-tail-space', before: '', after: '',
    sourceRef: 'builtin:sentence-tail-space-v1', reason: '清理中文句末单个空格，保留Markdown双空格换行' }] }
}

async function validateRules(rules: ProseRuleSet): Promise<void> {
  await new ProseRuleSession({ text: '', ruleSet: rules, protectedSpans: [], binding: {
    conversationId: 'config-validation', branchVersion: 0, draftId: 'config', sourceHash: await proseTextHash(''),
    contextSnapshotId: 'config', styleVersion: 'config', ruleSetVersion: rules.version, editorVersion: PROSE_EDITOR_VERSION
  } }).preview()
}

export async function readProseToolsConfig(tx: relationalStore.Transaction, id: string): Promise<ProseToolsConfig> {
  const owner = await tx.querySql('SELECT id FROM conversations WHERE id=? AND deleted_at=0', [id])
  try { if (!owner.goToFirstRow()) { throw new Error('会话不存在或已删除') } } finally { owner.close() }
  const rs = await tx.querySql('SELECT revision,rules_json,rules_hash FROM prose_rule_versions WHERE conversation_id=? ORDER BY revision DESC LIMIT 1', [id])
  try {
    if (!rs.goToFirstRow()) { return { revision: 0, ruleSet: defaultProseRules() } }
    const revision = rs.getLong(0); const json = rs.getString(1)
    if (await proseTextHash(json) !== rs.getString(2)) { throw new Error('规则档案校验失败') }
    const ruleSet = JSON.parse(json) as ProseRuleSet
    if (ruleSet.version !== `tools-r${revision}`) { throw new Error('规则版本不一致') }
    await validateRules(ruleSet)
    return { revision, ruleSet }
  } finally { rs.close() }
}

export class ProseToolsConfigStore {
  private readonly db: relationalStore.RdbStore
  constructor(db: relationalStore.RdbStore) { this.db = db }
  async get(id: string): Promise<ProseToolsConfig> {
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try { const config = await readProseToolsConfig(tx, id); await tx.commit(); return config }
    catch (error) { await tx.rollback(); throw new Error(String(error)) }
  }
  async save(id: string, expectedRevision: number, rules: ProseRule[]): Promise<ProseToolsConfig> {
    const copy = JSON.parse(JSON.stringify(rules)) as ProseRule[]
    if (!Number.isSafeInteger(expectedRevision) || expectedRevision < 0) { throw new Error('规则版本无效') }
    const revision = expectedRevision + 1
    const ruleSet: ProseRuleSet = { version: `tools-r${revision}`, rules: copy }
    for (const rule of copy) { rule.version = '1'; rule.sourceRef = `user:${id}:rules:${revision}` }
    await validateRules(ruleSet)
    const json = JSON.stringify(ruleSet); const hash = await proseTextHash(json)
    const tx = await this.db.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      if ((await readProseToolsConfig(tx, id)).revision !== expectedRevision) { throw new Error('规则已在别处更新，请重新打开；草稿未覆盖') }
      await tx.insert('prose_rule_versions', { conversation_id: id, revision, rules_json: json, rules_hash: hash, created_at: Date.now() })
      const saved = await readProseToolsConfig(tx, id)
      if (JSON.stringify(saved.ruleSet) !== json) { throw new Error('规则回读不一致') }
      await tx.commit(); return saved
    } catch (error) { await tx.rollback(); throw new Error(String(error)) }
  }
}

/** Conservative literal protection. This does not classify every possible fact in prose. */
export async function readProseToolsContext(tx: relationalStore.Transaction, id: string, storyId: string,
  messageId: number, text: string): Promise<ProseToolsContext> {
  const config = await readProseToolsConfig(tx, id)
  const style = await tx.querySql('SELECT enabled,name,plan,sample,components_json FROM conversation_writing_styles WHERE conversation_id=?', [id])
  let styleJson = '[]'
  try { if (style.goToFirstRow()) { styleJson = JSON.stringify([style.getLong(0),style.getString(1),style.getString(2),style.getString(3),style.getString(4)]) } }
  finally { style.close() }
  const spans: ProseProtectedSpan[] = []; const terms: string[] = []
  const addTerm = (term: string): void => {
    if (term && terms.indexOf(term) < 0) {
      if (terms.length >= 4096) { throw new Error('保护名称过多，未生成部分预览') }
      terms.push(term)
    }
  }
  const rows = await tx.querySql(`SELECT name AS term,'' AS aliases FROM characters WHERE story_id=?
    UNION ALL SELECT name,'' FROM locations WHERE story_id=? UNION ALL SELECT name,'' FROM events WHERE story_id=?
    UNION ALL SELECT canonical_name,aliases FROM story_objects WHERE story_id=?
    UNION ALL SELECT alias,'' FROM character_states WHERE story_id=?
    UNION ALL SELECT g.name,g.aliases FROM global_characters g WHERE
      EXISTS(SELECT 1 FROM conversation_character_links l WHERE l.conversation_id=? AND l.character_id=g.id)
      OR EXISTS(SELECT 1 FROM story_character_links s WHERE s.story_id=? AND s.character_id=g.id)
    UNION ALL SELECT json_extract(data_json,'$.name'),json_extract(data_json,'$.aliases') FROM conversation_local_cast WHERE conversation_id=?
    UNION ALL SELECT persona_name,'' FROM conversations WHERE id=?
    UNION ALL SELECT quote,'' FROM narrative_facts WHERE story_id=? AND status='active' AND
      (conversation_id='' OR conversation_id=?) AND evidence_message_id=? LIMIT 4097`,
    [storyId,storyId,storyId,storyId,storyId,id,storyId,id,id,storyId,id,messageId])
  try {
    let count = 0
    if (rows.goToFirstRow()) { do {
      if (++count > 4096) { throw new Error('保护资料过多，未生成部分预览') }
      addTerm(rows.getString(0))
      for (const alias of rows.getString(1).split(/[,，、;；|\n]/)) { addTerm(alias.trim()) }
    } while (rows.goToNextRow()) }
  } finally { rows.close() }
  for (const term of terms.sort()) {
    let start = text.indexOf(term)
    while (start >= 0) {
      spans.push({ start, end: start + term.length, reason: '已登记名称或来源引用' })
      if (spans.length > 2048) { throw new Error('保护区过多，未生成部分预览') }
      start = text.indexOf(term, start + 1)
    }
  }
  return { config, spans, binding: { configRevision: config.revision, styleHash: await proseTextHash(styleJson),
    protectionHash: await proseTextHash(JSON.stringify(spans)) } }
}
